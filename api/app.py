"""Starlette HTTP JSON API over the existing vocab domain and PostgreSQL database."""

from __future__ import annotations

import hmac
import logging
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Any, Literal

from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field, ValidationError, model_validator
from starlette.applications import Starlette
from starlette.middleware import Middleware
from starlette.requests import Request
from starlette.responses import JSONResponse
from starlette.routing import Route

from bot.agent import TutorService, explain_prompt
from bot.grader import TutorGraderService
from bot.talk import CallRunning, TalkService
from vocab import access, choices, db, grading, issues, llm, quick_check, scheduler, srs, statistics, talk, tutor_review, words

from .config import ApiSettings, load_api_settings
from .limits import RequestLimits
from .serializers import (
    grading_prompt,
    serialize_card,
    serialize_deck,
    serialize_proposal,
    serialize_report,
    serialize_talk,
)

logger = logging.getLogger(__name__)


# MARK: - Request Models


class GradeSemanticRequest(BaseModel):
    word_id: int
    exercise_type: str
    prompt: str
    answer_language: str
    options: list[str] = Field(default_factory=list)
    hint: str | None = None
    visible_constraints: dict[str, Any] = Field(default_factory=dict)
    response_mode: Literal["choice", "free_text"] = "free_text"
    objective: str = "recall"
    answer: str = Field(min_length=1, max_length=500)
    # Used only by the instant slip check; never sent to a model.
    expected_answer: str | None = Field(default=None, max_length=500)


class TutorMessageRequest(BaseModel):
    """Either a learner message or an answered exercise to explain."""

    text: str | None = Field(default=None, max_length=4000)
    explain_task_id: str | None = Field(default=None, min_length=4, max_length=120)
    language: Literal["de", "en", "es"] = "de"

    @model_validator(mode="after")
    def exactly_one_input(self) -> TutorMessageRequest:
        self.text = (self.text or "").strip() or None
        if (self.text is None) == (self.explain_task_id is None):
            raise ValueError("send either text or explain_task_id")
        return self


class PairRequest(BaseModel):
    code: str = Field(min_length=1, max_length=40)
    device_name: str = Field(default="iPhone", max_length=200)


class ResolveProposalRequest(BaseModel):
    accept: bool


class PrivacyRequest(BaseModel):
    tutor_review: bool


class SyncReviewEvent(BaseModel):
    client_event_id: str = Field(min_length=4, max_length=120)
    word_id: int
    deck_id: int | None = None
    exercise_type: str
    response_mode: Literal["choice", "free_text"] = "free_text"
    answer_language: str | None = None
    prompt: str = ""
    expected_answer: str = ""
    answer: str = ""
    status: Literal["correct", "fits", "almost_correct", "not_quite", "skipped", "ungraded"]
    quality: int = Field(ge=0, le=5)
    affects_schedule: bool = True
    grading_source: Literal["deterministic", "tutor"] = "deterministic"
    grader_feedback: str | None = None
    answered_at: datetime | None = None


class SyncArchiveEvent(BaseModel):
    client_event_id: str = Field(min_length=4, max_length=120)
    word_id: int


class SyncReportEvent(BaseModel):
    client_event_id: str = Field(min_length=4, max_length=120)
    task_id: str | None = None
    word_id: int
    category: Literal["card", "exercise", "grading"]
    comment: str | None = None


class SyncBatchRequest(BaseModel):
    reviews: list[SyncReviewEvent] = Field(default_factory=list)
    archives: list[SyncArchiveEvent] = Field(default_factory=list)
    reports: list[SyncReportEvent] = Field(default_factory=list)


# MARK: - Auth Helper


async def _authenticate(
    request: Request,
    database: db.Database,
    settings: ApiSettings,
) -> dict[str, Any] | None:
    learner = await _learner_for_request(request, database, settings)
    return None if learner is None or learner["blocked_at"] else learner


async def _learner_for_request(
    request: Request,
    database: db.Database,
    settings: ApiSettings,
) -> dict[str, Any] | None:
    header = request.headers.get("authorization", "")
    if not header.lower().startswith("bearer "):
        return None
    presented = header[7:].strip()
    if not presented:
        return None

    # Tokens issued to a device through the learner's own Telegram chat.
    learner = await access.learner_for_token(database, presented)
    if learner:
        return learner

    # 1. Named tokens map: API_TOKENS="misha:tok1,swetlana:tok2"
    for configured_token, learner_name in settings.parsed_named_tokens().items():
        if hmac.compare_digest(presented, configured_token):
            async with database.connection() as conn:
                return await db.fetch_one(
                    conn,
                    "SELECT * FROM users WHERE lower(name) = lower(%s)",
                    (learner_name,),
                )

    # 2. Single-owner shortcut: OWNER_API_TOKEN -> OWNER_CHAT_ID (or first user)
    if settings.owner_api_token:
        expected = settings.owner_api_token.get_secret_value().strip()
        if expected and hmac.compare_digest(presented, expected):
            async with database.connection() as conn:
                if settings.owner_chat_id is not None:
                    user = await db.fetch_one(
                        conn,
                        "SELECT * FROM users WHERE chat_id = %s",
                        (settings.owner_chat_id,),
                    )
                    if user:
                        return user
                return await db.fetch_one(conn, "SELECT * FROM users ORDER BY id LIMIT 1")

    return None


def _unauthorized() -> JSONResponse:
    return JSONResponse({"error": "unauthorized"}, status_code=401)


# MARK: - App Factory


def create_app(
    *,
    settings: ApiSettings | None = None,
    database: db.Database | None = None,
    grader: TutorGraderService | None = None,
    tutor: TutorService | None = None,
    voice: TalkService | None = None,
) -> Starlette:
    cfg = settings or load_api_settings()
    owns_db = database is None
    database_instance = database or db.Database(cfg.database_url)
    grader_instance = grader or TutorGraderService(cfg)  # type: ignore[arg-type]
    tutor_instance = tutor or TutorService(cfg)  # type: ignore[arg-type]
    voice_instance = voice or TalkService(cfg)

    @asynccontextmanager
    async def lifespan(_app: Starlette):
        if owns_db:
            await database_instance.open(migrate=True)
        try:
            yield
        finally:
            if owns_db:
                await database_instance.close()

    async def health(_request: Request) -> JSONResponse:
        return JSONResponse(
            {
                "status": "ok",
                "ai_grading_available": grader_instance.available,
                "server_time": datetime.now(timezone.utc).isoformat(),
            }
        )

    async def pair(request: Request) -> JSONResponse:
        """Swap a one-time code from the bot for this device's own token."""
        try:
            payload = PairRequest.model_validate(await request.json())
        except (ValidationError, ValueError):
            return JSONResponse({"error": "invalid_request"}, status_code=400)
        paired = await access.redeem_code(database_instance, payload.code, payload.device_name)
        if not paired:
            return JSONResponse({"error": "invalid_code"}, status_code=401)
        token, learner = paired
        return JSONResponse(
            {"token": token, "learner_id": int(learner["id"]), "learner_name": learner["name"]}
        )

    async def bootstrap(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()

        quiz = request.headers.get("x-ailang-quiz")
        if quiz in {"on", "off"}:
            token = request.headers["authorization"][7:].strip()
            await access.set_quiz(database_instance, token, quiz == "on")

        now = datetime.now(timezone.utc)
        user_id = int(learner["id"])

        async with database_instance.connection() as conn:
            deck_rows = await db.fetch_all(
                conn,
                """SELECT d.*,
                          count(w.id) FILTER (WHERE w.card_status = 'active')::int AS active_count,
                          count(w.id) FILTER (
                              WHERE w.card_status = 'active'
                                AND NOT d.is_archive
                                AND p.due_at <= %s
                          )::int AS due_count,
                          count(w.id) FILTER (
                              WHERE w.card_status = 'active'
                                AND NOT d.is_archive
                                AND p.word_id IS NULL
                          )::int AS new_count
                   FROM decks d
                   LEFT JOIN words w ON w.deck_id = d.id AND w.user_id = d.user_id
                   LEFT JOIN progress p ON p.word_id = w.id
                   WHERE d.user_id = %s
                   GROUP BY d.id
                   ORDER BY d.is_archive ASC, d.language ASC, d.name ASC""",
                (now, user_id),
            )
            card_rows = await db.fetch_all(
                conn,
                """SELECT w.*,
                          d.is_archive AS deck_is_archive,
                          p.word_id AS p_word_id,
                          p.reps, p.lapses, p.ease, p.interval_days, p.due_at
                   FROM words w
                   JOIN decks d ON d.id = w.deck_id
                   LEFT JOIN progress p ON p.word_id = w.id
                   WHERE w.user_id = %s
                   ORDER BY w.deck_id, w.id""",
                (user_id,),
            )
            prepared = await choices.load(
                conn,
                [choices.card_key(str(row["language"]), db.word_from_row(row)) for row in card_rows],
            )

        overall_stats = await statistics.stats(database_instance, user_id, days=7, now=now)
        per_deck_stats = await statistics.deck_stats(database_instance, user_id, days=7, now=now)
        open_reports = await issues.list_open(database_instance, user_id, limit=50)

        return JSONResponse(
            {
                "server_time": now.isoformat(),
                "learner": {
                    "id": user_id,
                    "name": str(learner["name"]),
                    "timezone": str(learner["timezone"]),
                    "ai_grading_available": grader_instance.available,
                    "tutor_available": tutor_instance.available,
                    "tutor_review": learner["tutor_review_since"] is not None,
                    "talk_available": voice_instance.available
                    and learner["talk_minutes_per_day"] > 0,
                },
                "decks": [serialize_deck(row) for row in deck_rows],
                "cards": [
                    serialize_card(row, now=now, prepared=prepared) for row in card_rows
                ],
                "stats": {
                    "overall": overall_stats,
                    "by_deck": {
                        str(item["deck"]["id"]): item
                        for item in per_deck_stats
                        if item.get("deck")
                    },
                },
                "reports": [serialize_report(row) for row in open_reports],
            }
        )

    async def grade_semantic(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()

        try:
            payload = GradeSemanticRequest.model_validate(await request.json())
        except (ValidationError, ValueError) as exc:
            return JSONResponse({"error": "invalid_request", "detail": str(exc)}, status_code=422)

        user_id = int(learner["id"])
        async with database_instance.connection() as conn:
            word_row = await db.fetch_one(
                conn,
                "SELECT * FROM words WHERE id = %s AND user_id = %s",
                (payload.word_id, user_id),
            )
        if not word_row:
            return JSONResponse({"error": "word_not_found"}, status_code=404)

        word = db.word_from_row(word_row)
        context: dict[str, Any] = {
            "language": str(word_row["language"]),
            "answer_language": payload.answer_language,
            "exercise_type": payload.exercise_type,
            "prompt": grading_prompt(
                word,
                str(word_row["language"]),
                payload.exercise_type,
                payload.prompt,
                payload.visible_constraints,
                payload.expected_answer,
            ),
            "objective": payload.objective,
            "visible_constraints": payload.visible_constraints,
            "word": word.recall_form or word.lemma,
        }
        if payload.options:
            context["options"] = payload.options
        if payload.hint:
            context["hint"] = payload.hint

        slip = None
        if payload.response_mode == "free_text" and payload.expected_answer:
            async with database_instance.connection() as conn:
                known = await quick_check.known_words(conn, user_id)
            slip = quick_check.check(
                {
                    **context,
                    "expected": {"answer": payload.expected_answer},
                    "card": word_row["card"],
                },
                payload.answer,
                known_words=known,
                english=True,
            )
        try:
            grade = slip or await grader_instance.grade(
                database_instance,
                learner,
                context=context,
                answer=payload.answer,
                english=True,
            )
        except llm.BudgetExceeded as exc:
            return JSONResponse(
                {"error": "budget_exceeded", "detail": str(exc)},
                status_code=503,
            )
        except Exception as exc:
            return JSONResponse(
                {"error": "ai_unavailable", "detail": str(exc)},
                status_code=503,
            )

        out = grading.outcome(
            grade.decision,
            response_mode=payload.response_mode,
            objective=payload.objective,
            target_reproduced=grade.target_reproduced,
            task_valid=grade.task_valid,
        )

        if not grade.task_valid:
            status = "ungraded"
        elif out.neutral_reason == "alternative":
            status = "fits"
        elif grade.decision == "accepted":
            status = "correct"
        elif grade.decision == "partial":
            status = "almost_correct"
        else:
            status = "not_quite"

        letter_note = (
            grading.spelling_correction_note(
                payload.answer, grade.corrected_answer, english=True
            )
            if status == "almost_correct"
            else None
        )
        feedback = grade.feedback_ru
        if letter_note and letter_note.lower() not in feedback.lower():
            feedback = f"{letter_note} {feedback}".strip()

        return JSONResponse(
            {
                "status": status,
                "decision": grade.decision,
                "task_valid": grade.task_valid,
                "target_reproduced": grade.target_reproduced,
                "quality": out.quality,
                "counted_as_assessed": out.assessed,
                "counted_as_correct": out.correct,
                "neutral_reason": out.neutral_reason,
                "feedback": feedback,
                "corrected_answer": grade.corrected_answer,
                "comparison_expression": grade.comparison_expression,
                "grading_source": "deterministic" if slip else "tutor",
            }
        )

    async def tutor_message(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        try:
            payload = TutorMessageRequest.model_validate(await request.json())
        except (ValidationError, ValueError) as exc:
            return JSONResponse({"error": "invalid_request", "detail": str(exc)}, status_code=422)

        user_id = int(learner["id"])
        if payload.explain_task_id:
            task = await scheduler.task_context(
                database_instance, user_id, payload.explain_task_id
            )
            if not task or task["status"] != "answered":
                return JSONResponse({"error": "task_not_found"}, status_code=404)
            prompt = explain_prompt(payload.explain_task_id, english=True)
        else:
            prompt = payload.text or ""

        if not tutor_instance.available:
            return JSONResponse({"error": "ai_unavailable"}, status_code=503)
        try:
            reply = await tutor_instance.reply(
                database_instance, learner, prompt, language=payload.language, english=True
            )
        except llm.BudgetExceeded:
            return JSONResponse({"error": "budget_exceeded"}, status_code=503)
        except Exception:
            logger.exception("tutor call failed")
            return JSONResponse({"error": "ai_unavailable"}, status_code=503)

        proposals = []
        for staged in reply.proposals:
            row = await words.get_pending(database_instance, user_id, staged["pending_id"])
            if row:
                proposals.append(serialize_proposal(row))
        return JSONResponse({"text": reply.text, "proposals": proposals})

    async def resolve_proposal(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        try:
            payload = ResolveProposalRequest.model_validate(await request.json())
        except (ValidationError, ValueError) as exc:
            return JSONResponse({"error": "invalid_request", "detail": str(exc)}, status_code=422)

        user_id = int(learner["id"])
        pending_id = request.path_params["pending_id"]
        if not payload.accept:
            if not await words.reject_pending(database_instance, user_id, pending_id):
                return JSONResponse({"error": "proposal_not_found"}, status_code=404)
            return JSONResponse({"status": "rejected", "added": 0, "already_existed": 0})
        try:
            result = await words.commit_pending(database_instance, user_id, pending_id)
        except LookupError:
            return JSONResponse({"error": "proposal_not_found"}, status_code=404)
        except ValueError as exc:
            return JSONResponse({"error": "proposal_invalid", "detail": str(exc)}, status_code=409)
        return JSONResponse(
            {
                "status": "added",
                "added": result["inserted"],
                "already_existed": result["collisions"],
            }
        )

    async def talk_lesson(request: Request) -> JSONResponse:
        """Today's voice lesson and the live minutes left."""
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        if not voice_instance.available:
            return JSONResponse({"error": "talk_unavailable"}, status_code=503)
        user_id = int(learner["id"])
        await voice_instance.settle(database_instance, user_id)
        lesson = await talk.prepare(database_instance, user_id)
        return JSONResponse(
            {
                "seconds_left": await talk.seconds_left(database_instance, user_id),
                "minutes_per_day": learner["talk_minutes_per_day"],
                "waiting_for_result": await talk.without_result(database_instance, user_id),
                # Its minutes stay reserved until the voice service says how long it was.
                "call_open": bool(await talk.running(database_instance, user_id)),
                "lesson": serialize_talk(lesson) if lesson else None,
            }
        )

    async def talk_start(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        if not voice_instance.available:
            return JSONResponse({"error": "talk_unavailable"}, status_code=503)
        try:
            call = await voice_instance.start(
                database_instance, int(learner["id"]), request.path_params["lesson_id"]
            )
        except talk.LimitReached:
            return JSONResponse({"error": "daily_limit"}, status_code=409)
        except Exception:
            logger.exception("voice call could not be opened")
            return JSONResponse({"error": "talk_unavailable"}, status_code=503)
        if call is None:
            return JSONResponse({"error": "lesson_not_found"}, status_code=404)
        return JSONResponse(call)

    async def talk_finish(request: Request) -> JSONResponse:
        """Poll until the result is ready; the call needs a moment to be processed."""
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        if not voice_instance.available:
            return JSONResponse({"error": "talk_unavailable"}, status_code=503)
        try:
            lesson = await voice_instance.finish(
                database_instance, learner, request.path_params["lesson_id"]
            )
        except CallRunning:
            return JSONResponse({"status": "processing"}, status_code=202)
        except llm.BudgetExceeded:
            return JSONResponse({"error": "budget_exceeded"}, status_code=503)
        except Exception:
            logger.exception("voice lesson could not be reviewed")
            return JSONResponse({"error": "review_unavailable"}, status_code=503)
        if lesson is None:
            return JSONResponse({"error": "lesson_not_found"}, status_code=404)
        return JSONResponse(serialize_talk(lesson))

    async def talk_skip(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        if not await talk.skip_result(
            database_instance, int(learner["id"]), request.path_params["lesson_id"]
        ):
            return JSONResponse({"error": "lesson_not_found"}, status_code=404)
        return JSONResponse({"status": "finished"})

    async def privacy(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()
        try:
            payload = PrivacyRequest.model_validate(await request.json())
        except (ValidationError, ValueError) as exc:
            return JSONResponse({"error": "invalid_request", "detail": str(exc)}, status_code=422)
        since = await tutor_review.set_permission(
            database_instance, int(learner["id"]), payload.tutor_review
        )
        return JSONResponse({"tutor_review": since is not None})

    async def sync_reviews(request: Request) -> JSONResponse:
        learner = await _authenticate(request, database_instance, cfg)
        if not learner:
            return _unauthorized()

        try:
            batch = SyncBatchRequest.model_validate(await request.json())
        except (ValidationError, ValueError) as exc:
            return JSONResponse({"error": "invalid_request", "detail": str(exc)}, status_code=422)

        user_id = int(learner["id"])
        synced_ids: list[str] = []
        skipped_ids: list[str] = []

        # 1. Process offline/online reviews idempotently via tasks.id = client_event_id
        for ev in batch.reviews:
            event_time = ev.answered_at or datetime.now(timezone.utc)
            if event_time.tzinfo is None:
                event_time = event_time.replace(tzinfo=timezone.utc)

            async with database_instance.connection() as conn:
                async with conn.transaction():
                    existing = await db.fetch_one(
                        conn,
                        "SELECT id FROM tasks WHERE id = %s",
                        (ev.client_event_id,),
                    )
                    if existing:
                        skipped_ids.append(ev.client_event_id)
                        continue

                    word_row = await db.fetch_one(
                        conn,
                        "SELECT * FROM words WHERE id = %s AND user_id = %s FOR UPDATE",
                        (ev.word_id, user_id),
                    )
                    if not word_row:
                        skipped_ids.append(ev.client_event_id)
                        continue

                    ans_lang = (
                        None
                        if ev.response_mode == "choice"
                        else (ev.answer_language or str(word_row["language"]))
                    )
                    grading_policy = (
                        "deterministic"
                        if ev.response_mode == "choice"
                        else "tutor_on_mismatch"
                    )
                    is_correct = ev.status in {"correct", "fits", "almost_correct"}
                    verdict_json = {
                        "status": ev.status,
                        "quality": ev.quality,
                        "grading_source": ev.grading_source,
                        "feedback": ev.grader_feedback,
                        "client": "ios",
                    }
                    await conn.execute(
                        """INSERT INTO tasks(
                               id, user_id, word_id, session_id, type, payload, expected,
                               status, created_at, answered_at, answer, correct, verdict,
                               response_mode, answer_language, grading_policy
                           )
                           VALUES (%s, %s, %s, NULL, %s, %s, %s,
                                   'answered', %s, %s, %s, %s, %s,
                                   %s, %s, %s)""",
                        (
                            ev.client_event_id,
                            user_id,
                            ev.word_id,
                            ev.exercise_type,
                            Jsonb({"prompt": ev.prompt}),
                            Jsonb({"answer": ev.expected_answer}),
                            event_time,
                            event_time,
                            ev.answer,
                            is_correct,
                            Jsonb(verdict_json),
                            ev.response_mode,
                            ans_lang,
                            grading_policy,
                        ),
                    )

                    if ev.affects_schedule and ev.quality in {1, 3, 4, 5}:
                        prog = await db.fetch_one(
                            conn,
                            "SELECT * FROM progress WHERE word_id = %s FOR UPDATE",
                            (ev.word_id,),
                        )
                        sched = srs.review(
                            reps=int(prog["reps"]) if prog else 0,
                            lapses=int(prog["lapses"]) if prog else 0,
                            ease=float(prog["ease"]) if prog else 2.5,
                            interval_days=float(prog["interval_days"]) if prog else 0.0,
                            quality=ev.quality,
                            now=event_time,
                        )
                        await conn.execute(
                            """INSERT INTO progress(word_id, reps, lapses, ease, interval_days, due_at, updated_at)
                               VALUES (%s, %s, %s, %s, %s, %s, now())
                               ON CONFLICT (word_id) DO UPDATE SET
                                   reps = EXCLUDED.reps,
                                   lapses = EXCLUDED.lapses,
                                   ease = EXCLUDED.ease,
                                   interval_days = EXCLUDED.interval_days,
                                   due_at = EXCLUDED.due_at,
                                   updated_at = now()""",
                            (
                                ev.word_id,
                                sched.reps,
                                sched.lapses,
                                sched.ease,
                                sched.interval_days,
                                sched.due_at,
                            ),
                        )
                        await conn.execute(
                            """INSERT INTO reviews(
                                   user_id, word_id, deck_id, task_id, task_type, answer,
                                   correct, quality, created_at, grading_source, grader_feedback
                               )
                               VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)""",
                            (
                                user_id,
                                ev.word_id,
                                ev.deck_id or int(word_row["deck_id"]),
                                ev.client_event_id,
                                ev.exercise_type,
                                ev.answer,
                                is_correct,
                                ev.quality,
                                event_time,
                                ev.grading_source,
                                ev.grader_feedback,
                            ),
                        )

                    synced_ids.append(ev.client_event_id)

        # 2. Process archive actions
        for arch in batch.archives:
            try:
                await words.archive_word(database_instance, user_id, arch.word_id)
                synced_ids.append(arch.client_event_id)
            except LookupError:
                skipped_ids.append(arch.client_event_id)

        # 3. Process problem reports
        for rep in batch.reports:
            task_id = rep.task_id or rep.client_event_id
            async with database_instance.connection() as conn:
                existing_task = await db.fetch_one(
                    conn,
                    "SELECT id FROM tasks WHERE id = %s AND user_id = %s",
                    (task_id, user_id),
                )
                if not existing_task:
                    word_row = await db.fetch_one(
                        conn,
                        "SELECT * FROM words WHERE id = %s AND user_id = %s",
                        (rep.word_id, user_id),
                    )
                    if not word_row:
                        skipped_ids.append(rep.client_event_id)
                        continue
                    now_ts = datetime.now(timezone.utc)
                    await conn.execute(
                        """INSERT INTO tasks(
                               id, user_id, word_id, session_id, type, payload, expected,
                               status, created_at, answered_at, answer, correct, verdict,
                               response_mode, answer_language, grading_policy
                           )
                           VALUES (%s, %s, %s, NULL, 'ios_report', %s, %s,
                                   'answered', %s, %s, '', false, %s,
                                   'choice', NULL, 'deterministic')
                           ON CONFLICT (id) DO NOTHING""",
                        (
                            task_id,
                            user_id,
                            rep.word_id,
                            Jsonb({"source": "ios_report"}),
                            Jsonb({}),
                            now_ts,
                            now_ts,
                            Jsonb({"client": "ios"}),
                        ),
                    )
            issue = await issues.report(database_instance, user_id, task_id, rep.category)
            if issue and rep.comment and len(rep.comment.strip()) >= 3:
                await issues.add_note(database_instance, user_id, int(issue["id"]), rep.comment.strip())
            synced_ids.append(rep.client_event_id)

        return JSONResponse(
            {
                "synced_event_ids": synced_ids,
                "skipped_event_ids": skipped_ids,
                "server_time": datetime.now(timezone.utc).isoformat(),
            }
        )

    routes = [
        Route("/api/v1/health", health, methods=["GET"]),
        Route("/api/v1/pair", pair, methods=["POST"]),
        Route("/api/v1/bootstrap", bootstrap, methods=["GET"]),
        Route("/api/v1/grade-semantic", grade_semantic, methods=["POST"]),
        Route("/api/v1/tutor/messages", tutor_message, methods=["POST"]),
        Route("/api/v1/tutor/proposals/{pending_id}", resolve_proposal, methods=["POST"]),
        Route("/api/v1/talk", talk_lesson, methods=["GET"]),
        Route("/api/v1/talk/{lesson_id}/start", talk_start, methods=["POST"]),
        Route("/api/v1/talk/{lesson_id}/finish", talk_finish, methods=["POST"]),
        Route("/api/v1/talk/{lesson_id}/skip", talk_skip, methods=["POST"]),
        Route("/api/v1/privacy", privacy, methods=["POST"]),
        Route("/api/v1/sync/reviews", sync_reviews, methods=["POST"]),
    ]
    return Starlette(
        routes=routes, lifespan=lifespan, middleware=[Middleware(RequestLimits)]
    )
