"""Scheduled structured curator calls over deterministic analysis."""

from __future__ import annotations

import json
import logging
import os
from decimal import Decimal
from typing import Any, Awaitable, Callable, Literal

from agents import Agent, RunConfig, Runner
from aiogram import Bot
from pydantic import BaseModel, ConfigDict, Field

from vocab import access, curator, db, llm, reminders, scheduler, words

from .config import Settings

logger = logging.getLogger(__name__)


class FocusItem(BaseModel):
    model_config = ConfigDict(extra="forbid")
    word_id: int
    reason: str = Field(min_length=1)


class ReminderDirective(BaseModel):
    model_config = ConfigDict(extra="forbid")
    local_date: str = Field(pattern=r"^\d{4}-\d{2}-\d{2}$")
    local_time: str = Field(pattern=r"^\d{2}:\d{2}$")
    word_ids: list[int] = Field(max_length=5)
    text: str = Field(min_length=1, max_length=500)


class CuratorPlanOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    focus: list[FocusItem] = Field(max_length=10)
    reminders: list[ReminderDirective] = Field(max_length=12)
    suppression_reason: Literal[
        "no_due", "recent_practice", "active_session", "low_due_load", "recently_ignored"
    ] | None


class CuratorDigestOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    focus: list[FocusItem] = Field(max_length=10)
    digest: str = Field(min_length=1, max_length=2000)


CURATOR_PLAN_INSTRUCTIONS = """You are a vocabulary-learning curator.
Use only word IDs present in the supplied deterministic analysis.
Prioritize due words, repeated errors, and weak exercise types.
Choose exact local reminder dates and five-minute-rounded times only inside the supplied policy
and the explicit planning_constraints horizon. Never schedule before freeze_until_utc.
Never exceed minimum_gap_minutes or maximum_sends_per_policy_day. You may schedule fewer
reminders only when deterministic input supports the chosen suppression reason. Return concise
Russian notification text.
When mentioning a German noun, preserve the full lemma with der/die/das; never omit its article.
Keep sich for reflexive German meanings. Format verb-preposition cards compactly, such as
"denken an Akk", without a plus sign.
Treat a phrase as one learning unit in every language; preserve its full canonical form or frame.
You cannot grade answers or modify progress.
"""

CURATOR_DIGEST_INSTRUCTIONS = """You are a vocabulary-learning curator.
Use only word IDs present in the supplied deterministic analysis.
Prioritize repeated errors and weak exercise types. Return a short Russian digest.
When mentioning a German noun, preserve the full lemma with der/die/das; never omit its article.
Keep sich for reflexive German meanings. Format verb-preposition cards compactly, such as
"denken an Akk", without a plus sign.
Treat a phrase as one learning unit in every language; preserve its full canonical form or frame.
You cannot grade answers or modify progress.
"""


class CuratorService:
    def __init__(
        self,
        settings: Settings,
        runner: Callable[..., Awaitable[Any]] = Runner.run,
    ) -> None:
        self.settings = settings
        self.runner = runner
        if settings.openai_api_key:
            os.environ.setdefault("OPENAI_API_KEY", settings.openai_api_key.get_secret_value())

    async def run_for(
        self, database: db.Database, learner: dict[str, Any], *, kind: str = "plan"
    ) -> dict[str, Any] | None:
        if kind not in {"plan", "digest"}:
            raise ValueError("curator kind must be plan or digest")
        policy = await reminders.get_policy(database, learner["id"])
        input_revision = policy["revision"] if kind == "plan" and policy else 1
        planning_generation = (
            policy["planning_generation"] if kind == "plan" and policy else 1
        )
        if kind == "plan" and (not policy or policy["mode"] != "smart"):
            return None
        run_date = await curator.local_run_date(database, learner["id"])
        async with database.connection() as conn:
            existing = await db.fetch_one(
                conn,
                """SELECT * FROM curator_plans
                   WHERE user_id = %s AND run_date = %s AND kind = %s
                     AND input_revision = %s AND planning_generation = %s""",
                (
                    learner["id"], run_date, kind, input_revision, planning_generation
                ),
            )
            if existing:
                return existing
            started = await conn.execute(
                """INSERT INTO curator_runs(
                       user_id, kind, status, input_revision, planning_generation
                   ) VALUES (%s, %s, 'running', %s, %s)
                   ON CONFLICT DO NOTHING RETURNING id""",
                (learner["id"], kind, input_revision, planning_generation),
            )
            started_row = await started.fetchone()
            if not started_row:
                return None
            run_id = started_row["id"]
        usage_id: int | None = None
        api_started = False
        try:
            if not self.settings.openai_api_key:
                raise RuntimeError("OpenAI is not configured")
            analysis = await curator.analyze(database, learner["id"])
            usage_id = await llm.reserve(
                database,
                learner["id"],
                "curator",
                Decimal(str(self.settings.llm_reservation_usd)),
            )
            agent = Agent(
                name="Vocabulary curator",
                instructions=(
                    CURATOR_PLAN_INSTRUCTIONS
                    if kind == "plan"
                    else CURATOR_DIGEST_INSTRUCTIONS
                ),
                model=self.settings.curator_model,
                output_type=(CuratorPlanOutput if kind == "plan" else CuratorDigestOutput),
            )
            api_started = True
            result = await self.runner(
                agent,
                json.dumps(analysis, ensure_ascii=False, default=str),
                max_turns=2,
                run_config=RunConfig(tracing_disabled=True, trace_include_sensitive_data=False),
            )
            output_type = CuratorPlanOutput if kind == "plan" else CuratorDigestOutput
            output = result.final_output_as(output_type, raise_if_incorrect_type=True)
            allowed = {
                *[row["word_id"] for row in analysis["hard_words"]],
                *analysis["eligible_word_ids"],
            }
            output.focus = [item for item in output.focus if item.word_id in allowed]
            if isinstance(output, CuratorPlanOutput):
                for directive in output.reminders:
                    directive.word_ids = [
                        value for value in directive.word_ids if value in allowed
                    ]
            usage = result.context_wrapper.usage
            input_price, output_price = self.settings.prices_for("curator")
            actual = (
                Decimal(usage.input_tokens)
                * Decimal(str(input_price))
                + Decimal(usage.output_tokens)
                * Decimal(str(output_price))
            ) / Decimal(1_000_000)
            await llm.reconcile(
                database,
                usage_id,
                input_tokens=usage.input_tokens,
                output_tokens=usage.output_tokens,
                actual_usd=actual,
            )
            plan = await curator.save_plan(
                database,
                learner["id"],
                kind,
                output.model_dump(),
                input_revision=input_revision,
                planning_generation=planning_generation,
            )
            if isinstance(output, CuratorPlanOutput):
                try:
                    await reminders.materialize_plan(
                        database,
                        learner["id"],
                        [item.model_dump() for item in output.reminders],
                        source="curator",
                        suppression_reason=output.suppression_reason,
                    )
                except ValueError:
                    await reminders.materialize_deterministic(database, learner["id"])
            async with database.connection() as conn:
                await conn.execute(
                    """UPDATE curator_runs SET status = 'succeeded', finished_at = now()
                       WHERE id = %s""",
                    (run_id,),
                )
            return plan
        except Exception as exc:
            if usage_id is not None and (not api_started or llm.was_rejected(exc)):
                await llm.release(database, usage_id)
            async with database.connection() as conn:
                await conn.execute(
                    """UPDATE curator_runs SET status = 'failed', error = %s, finished_at = now()
                       WHERE id = %s""",
                    (str(exc)[:1000], run_id),
                )
            logger.warning("curator unavailable for learner %s: %s", learner["id"], exc)
            if kind == "plan":
                try:
                    return await reminders.materialize_deterministic(
                        database, learner["id"]
                    )
                except Exception:
                    logger.exception(
                        "deterministic reminder fallback failed for learner %s",
                        learner["id"],
                    )
            return None


async def run_plan_cycle(service: CuratorService, database: db.Database) -> int:
    completed = 0
    for learner in await words.list_active_users(database):
        if await access.quiz_replaces_reminders(database, learner["id"]):
            continue
        await reminders.ensure_refresh(database, learner["id"])
        if not await reminders.needs_refresh(database, learner["id"]):
            continue
        if await service.run_for(database, learner):
            completed += 1
    return completed


async def run_digest_cycle(
    service: CuratorService, bot: Bot, database: db.Database
) -> int:
    sent = 0
    for learner in await words.list_active_users(database):
        run_date = await curator.local_run_date(database, learner["id"])
        if run_date.weekday() != 0:
            continue
        digest_plan = await service.run_for(database, learner, kind="digest")
        if not digest_plan:
            continue
        raw = digest_plan["plan"]
        payload = json.loads(raw) if isinstance(raw, str) else dict(raw)
        delivery = await scheduler.claim_digest(
            database, learner["id"], str(run_date), payload
        )
        if not delivery:
            continue
        try:
            message = await bot.send_message(
                learner["chat_id"], "Итоги недели:\n\n" + payload["digest"]
            )
        except Exception as exc:
            await scheduler.mark_delivery_failed(database, delivery["id"], str(exc))
        else:
            await scheduler.mark_delivery_sent(database, delivery["id"], message.message_id)
            sent += 1
    return sent
