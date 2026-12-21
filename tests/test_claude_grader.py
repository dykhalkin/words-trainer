from __future__ import annotations

import asyncio
import json
import unittest
from decimal import Decimal
from types import SimpleNamespace
from typing import Any
from unittest.mock import patch

import httpx2
from anthropic import AsyncAnthropic, DefaultAsyncHttpxClient
from pydantic import SecretStr

from bot.grader import TutorGraderService
from tests.support import temporary_database
from tests.test_claude_tutor import message, settings, usage_row
from vocab import scheduler, words
from vocab.grading import AnswerGrade
from vocab.models import Word

CONTEXT = {"language": "de", "prompt": "Скажи по-немецки: «скромный»", "word": "bescheiden",
           "exercise_type": "flashcard_ru_de"}


def verdict(decision: str, stop_reason: str = "end_turn") -> dict[str, Any]:
    grade = AnswerGrade(decision=decision, feedback_ru="Пояснение.")
    return message([{"type": "text", "text": grade.model_dump_json()}], stop_reason)


def claude(respond: Any) -> AsyncAnthropic:
    return AsyncAnthropic(api_key="test-key", max_retries=0, http_client=DefaultAsyncHttpxClient(
        transport=httpx2.MockTransport(respond)))


def grader_settings(**overrides: Any) -> Any:
    return settings(**{"GRADER_PROVIDER": "anthropic", "OPENAI_BASE_URL": None,
                       "OPENAI_API_KEY": SecretStr("test-key"), "GRADER_INPUT_USD_PER_MILLION": 1.0,
                       "GRADER_OUTPUT_USD_PER_MILLION": 2.0, **overrides})


async def openai_runner(*_: Any, **__: Any) -> Any:
    return SimpleNamespace(
        context_wrapper=SimpleNamespace(usage=SimpleNamespace(input_tokens=100, output_tokens=20)),
        final_output_as=lambda *_, **__: AnswerGrade(decision="accepted", feedback_ru="Да."),
    )


async def forbidden_runner(*_: Any, **__: Any) -> Any:
    raise AssertionError("OpenAI must not be called")


class ClaudeGraderTests(unittest.IsolatedAsyncioTestCase):
    async def test_both_checks_run_at_once_and_only_grader_sees_the_target(self) -> None:
        requests: list[dict[str, Any]] = []
        both_started = asyncio.Event()

        async def respond(request: httpx2.Request) -> httpx2.Response:
            requests.append(json.loads(request.content))
            if len(requests) == 2:
                both_started.set()
            await asyncio.wait_for(both_started.wait(), 2)  # Fails if the calls are sequential.
            return httpx2.Response(200, json=verdict("accepted"))

        async with temporary_database() as database:
            learner = await words.bootstrap_user(database, name="owner", chat_id=101)
            service = TutorGraderService(grader_settings(), forbidden_runner, claude(respond))
            grade = await service.grade(database, learner, context=CONTEXT, answer="genügsam")
            row = await usage_row(database)
        self.assertEqual((grade.decision, grade.graded_by), ("accepted", "claude-sonnet-5-6"))
        seen = ["bescheiden" in request["messages"][0]["content"] for request in requests]
        self.assertEqual(sorted(seen), [False, True])
        self.assertEqual(requests[0]["output_config"]["effort"], "low")
        self.assertEqual(row["status"], "reconciled")
        self.assertEqual(Decimal(row["actual_usd"]), Decimal("0.006"))

    async def test_disagreement_is_not_graded(self) -> None:
        answers = iter(("accepted", "rejected"))
        service_claude = claude(lambda _: httpx2.Response(200, json=verdict(next(answers))))
        async with temporary_database() as database:
            learner = await words.bootstrap_user(database, name="owner", chat_id=101)
            service = TutorGraderService(grader_settings(), forbidden_runner, service_claude)
            grade = await service.grade(database, learner, context=CONTEXT, answer="genügsam")
        self.assertFalse(grade.task_valid)

    async def test_openai_takes_over_when_claude_fails(self) -> None:
        async def slow(_: httpx2.Request) -> httpx2.Response:
            await asyncio.sleep(5)
            raise AssertionError("not reached")

        cases = {
            "http error": lambda _: httpx2.Response(529, json={"type": "error", "error": {}}),
            "refusal": lambda _: httpx2.Response(200, json=verdict("accepted", "refusal")),
            "timeout": slow,
        }
        for name, respond in cases.items():
            with self.subTest(name), patch("bot.grader.CLAUDE_TIMEOUT_SECONDS", 0.2):
                async with temporary_database() as database:
                    learner = await words.bootstrap_user(database, name="owner", chat_id=101)
                    service = TutorGraderService(grader_settings(), openai_runner, claude(respond))
                    grade = await service.grade(database, learner, context=CONTEXT, answer="x")
                    row = await usage_row(database)
                self.assertEqual(grade.graded_by, service._openai_model)
                self.assertEqual(row["status"], "reconciled")
                if name == "http error":  # Only the OpenAI pair was billed.
                    self.assertEqual(Decimal(row["actual_usd"]), Decimal("0.00028"))
                else:
                    self.assertGreater(Decimal(row["actual_usd"]), Decimal("0.00028"))

    async def test_total_failure_does_not_hold_the_budget(self) -> None:
        failing = claude(lambda _: httpx2.Response(500, json={"type": "error", "error": {}}))
        async with temporary_database() as database:
            learner = await words.bootstrap_user(database, name="owner", chat_id=101)
            service = TutorGraderService(grader_settings(OPENAI_API_KEY=None), forbidden_runner, failing)
            with self.assertRaises(RuntimeError):
                await service.grade(database, learner, context=CONTEXT, answer="x")
            row = await usage_row(database)
        self.assertEqual((row["status"], Decimal(row["actual_usd"])), ("reconciled", Decimal(0)))


class InstantSlipTests(unittest.IsolatedAsyncioTestCase):
    async def test_typo_is_reviewed_without_a_pending_evaluation(self) -> None:
        async with temporary_database() as database:
            learner = await words.bootstrap_user(database, name="owner", chat_id=101)
            deck = await words.create_deck(database, learner["id"], "de", "A2")
            word, _ = await words.add_word(
                database, user_id=learner["id"], language="de", deck_id=deck["id"],
                word=Word(lemma="grundsätzlich", kind="other", translation="в принципе",
                          example="Grundsätzlich ja.", pronunciation="test"))
            task = await scheduler.create_task(
                database, learner["id"], word_id=word["id"], task_type="flashcard_ru_de",
                session_id=None)
            result = await scheduler.begin_answer_submission(
                database, learner["id"], task["task_id"], "gründsätzlich")
        self.assertNotIn("pending", result)
        self.assertEqual((result["decision"], result["quality"]), ("partial", 3))
        self.assertEqual(result["grading_source"], "deterministic")
        self.assertIn("без умлаута", result["note"])


if __name__ == "__main__":
    unittest.main()
