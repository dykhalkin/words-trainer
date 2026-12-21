from __future__ import annotations

import json
import unittest
from decimal import Decimal
from typing import Any

import httpx2
from anthropic import AsyncAnthropic, DefaultAsyncHttpxClient
from pydantic import SecretStr, ValidationError

from bot.agent import TutorService
from bot.config import Settings
from tests.support import temporary_database
from vocab import db, llm, words


def settings(**overrides: Any) -> Settings:
    return Settings(**{
        "TELEGRAM_BOT_TOKEN": "test", "DATABASE_URL": "unused", "OWNER_CHAT_ID": 1,
        "TUTOR_PROVIDER": "anthropic", "ANTHROPIC_API_KEY": SecretStr("test-key"),
        "OPENAI_BASE_URL": "http://localhost:11434/v1", **overrides,
    })


def message(content: list[dict[str, Any]], stop_reason: str, **usage: Any) -> dict[str, Any]:
    return {
        "id": "msg_1", "type": "message", "role": "assistant", "model": "claude-sonnet-5-6",
        "content": content, "stop_reason": stop_reason, "stop_sequence": None,
        "usage": {"input_tokens": 1000, "output_tokens": 100, **usage},
    }


def fake_claude(responses: list[dict[str, Any]], requests: list[dict[str, Any]]) -> AsyncAnthropic:
    """Real SDK and tool runner over a scripted transport; no network."""

    def handle(request: httpx2.Request) -> httpx2.Response:
        requests.append(json.loads(request.content))
        return httpx2.Response(200, json=responses[len(requests) - 1])

    return AsyncAnthropic(
        api_key="test-key",
        max_retries=0,
        http_client=DefaultAsyncHttpxClient(transport=httpx2.MockTransport(handle)),
    )


def phrase_card(**overrides: Any) -> dict[str, Any]:
    return {
        "lemma": "auf jeden Fall", "kind": "phrase", "translation": "в любом случае",
        "example": "Ich komme auf jeden Fall.", "pronunciation": "ауф йеден фаль",
        "recall_form": "", "sense": "в любом случае", "usage_context": "Твёрдое обещание прийти",
        "government": "", "recall_number": "singular", "article": None, "singular": None,
        "plural_full": None, "conjugation": None, "verb": None, "preposition": None,
        "case": None, "phrase_type": "fixed", **overrides,
    }


async def usage_row(database: db.Database) -> dict[str, Any]:
    async with database.connection() as conn:
        row = await db.fetch_one(conn, "SELECT * FROM llm_usage", ())
    assert row is not None
    return row


class ClaudeTutorTests(unittest.IsolatedAsyncioTestCase):
    async def test_tool_loop_stages_cards_and_records_real_cost(self) -> None:
        async with temporary_database() as database:
            learner = await words.bootstrap_user(database, name="owner", chat_id=101)
            deck = await words.create_deck(database, learner["id"], "de", "A2")
            await llm.append_chat(database, learner["id"], "assistant", "orphan")
            requests: list[dict[str, Any]] = []

            def propose(call_id: str, card: dict[str, Any]) -> dict[str, Any]:
                return {"type": "tool_use", "id": call_id, "name": "propose_words",
                        "input": {"deck_id": deck["id"], "cards": [card]}}

            service = TutorService(settings(), claude=fake_claude([
                message([propose("bad", phrase_card(phrase_type=None))], "tool_use"),
                message([propose("good", phrase_card())], "tool_use",
                        cache_creation_input_tokens=2000),
                message([{"type": "text", "text": "Готово."}], "end_turn",
                        cache_read_input_tokens=3000),
            ], requests))
            reply = await service.reply(database, learner, "Добавь фразу")

            self.assertEqual(reply.text, "Готово.")
            self.assertEqual(len(reply.proposals), 1)
            pending = await words.get_pending(
                database, learner["id"], reply.proposals[0]["pending_id"]
            )
            self.assertIsNotNone(pending)
            rejected = json.dumps(requests[1]["messages"][-1], ensure_ascii=False)
            self.assertIn("phrase_type is required", rejected)

            self.assertEqual(requests[0]["model"], "claude-sonnet-5-6")
            self.assertEqual(requests[0]["messages"][0]["role"], "user")
            self.assertEqual(len(requests[0]["tools"]), 8)
            row = await usage_row(database)
            self.assertEqual(row["status"], "reconciled")
            self.assertEqual((row["input_tokens"], row["output_tokens"]), (8000, 300))
            # 3000*$2 + 2000*$2.50 + 3000*$0.10 + 300*$10 per million, despite the local OpenAI URL
            self.assertEqual(Decimal(row["actual_usd"]), Decimal("0.0143"))
            history = await llm.chat_history(database, learner["id"])
            self.assertEqual(history[-1]["content"], "Готово.")

    async def test_incomplete_reply_is_billed_but_not_saved(self) -> None:
        async with temporary_database() as database:
            learner = await words.bootstrap_user(database, name="owner", chat_id=101)
            service = TutorService(settings(), claude=fake_claude(
                [message([{"type": "text", "text": "Обрыв"}], "max_tokens")], []
            ))
            with self.assertRaisesRegex(RuntimeError, "max_tokens"):
                await service.reply(database, learner, "Привет")
            self.assertEqual((await usage_row(database))["status"], "reconciled")
            self.assertEqual(await llm.chat_history(database, learner["id"]), [])


class ClaudeSettingsTests(unittest.TestCase):
    def test_provider_controls_availability(self) -> None:
        self.assertTrue(TutorService(settings()).available)
        self.assertFalse(TutorService(settings(ANTHROPIC_API_KEY=None)).available)
        self.assertFalse(TutorService(settings(TUTOR_PROVIDER="openai", OPENAI_API_KEY=None)).available)

    def test_model_without_known_price_is_rejected(self) -> None:
        with self.assertRaises(ValidationError):
            settings(CLAUDE_TUTOR_MODEL="claude-unknown")


if __name__ == "__main__":
    unittest.main()
