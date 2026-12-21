from __future__ import annotations

import json
import unittest
from typing import Any

import httpx
from pydantic import SecretStr

from api.app import create_app
from api.config import ApiSettings
from bot.agent import TutorService
from tests.support import temporary_database
from tests.test_claude_tutor import fake_claude, message, phrase_card
from vocab import scheduler, words
from vocab.models import Word

OWNER = {"Authorization": "Bearer owner-token"}
SPOUSE = {"Authorization": "Bearer spouse-token"}
MESSAGES = "/api/v1/tutor/messages"


def api_settings(dsn: str, **overrides: Any) -> ApiSettings:
    return ApiSettings(**{
        "DATABASE_URL": dsn, "OWNER_CHAT_ID": 1001, "OWNER_API_TOKEN": SecretStr("owner-token"),
        "API_TOKENS": "spouse:spouse-token", "TUTOR_PROVIDER": "anthropic",
        "ANTHROPIC_API_KEY": SecretStr("test-key"), **overrides,
    })


def http(app: Any) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")


class ApiTutorTests(unittest.IsolatedAsyncioTestCase):
    async def test_chat_proposal_confirmation_and_learner_isolation(self) -> None:
        async with temporary_database() as database:
            owner = await words.bootstrap_user(database, name="misha", chat_id=1001)
            await words.bootstrap_user(database, name="spouse", chat_id=2002)
            deck = await words.create_deck(database, owner["id"], "de", "B1.1")
            propose = {"type": "tool_use", "id": "t1", "name": "propose_words",
                       "input": {"deck_id": deck["id"], "cards": [phrase_card()]}}
            done = message([{"type": "text", "text": "Готово."}], "end_turn")
            requests: list[dict[str, Any]] = []
            config = api_settings(database.dsn)
            claude = fake_claude(
                [message([propose], "tool_use"), done, message([propose], "tool_use"), done],
                requests,
            )
            app = create_app(settings=config, database=database,
                             tutor=TutorService(config, claude=claude))  # type: ignore[arg-type]
            async with http(app) as client:
                self.assertEqual((await client.post(MESSAGES, json={"text": "x"})).status_code, 401)
                for bad in ({}, {"text": "  "}, {"text": "a", "explain_task_id": "task-1"}):
                    response = await client.post(MESSAGES, headers=OWNER, json=bad)
                    self.assertEqual(response.status_code, 422)

                reply = (await client.post(MESSAGES, headers=OWNER, json={"text": "Добавь"})).json()
                self.assertEqual(reply["text"], "Готово.")
                proposal = reply["proposals"][0]
                self.assertEqual(proposal["deck_name"], "B1.1")
                self.assertEqual(proposal["cards"][0]["dictionary_form"], "auf jeden Fall")
                boot = (await client.get("/api/v1/bootstrap", headers=OWNER)).json()
                self.assertTrue(boot["learner"]["tutor_available"])
                self.assertEqual(boot["cards"], [])

                url = f"/api/v1/tutor/proposals/{proposal['id']}"
                foreign = await client.post(url, headers=SPOUSE, json={"accept": True})
                self.assertEqual(foreign.status_code, 404)
                added = await client.post(url, headers=OWNER, json={"accept": True})
                self.assertEqual(added.json(), {"status": "added", "added": 1, "already_existed": 0})
                self.assertEqual(
                    (await client.post(url, headers=OWNER, json={"accept": True})).status_code, 404
                )
                boot = (await client.get("/api/v1/bootstrap", headers=OWNER)).json()
                self.assertEqual(len(boot["cards"]), 1)

                reply = (await client.post(
                    MESSAGES, headers=OWNER, json={"text": "Ещё", "language": "en"}
                )).json()
                self.assertIn("studying English", json.dumps(requests[2]["system"]))
                url = f"/api/v1/tutor/proposals/{reply['proposals'][0]['id']}"
                rejected = await client.post(url, headers=OWNER, json={"accept": False})
                self.assertEqual(rejected.json()["status"], "rejected")

    async def test_explain_uses_only_answered_own_tasks_and_errors_are_generic(self) -> None:
        async with temporary_database() as database:
            owner = await words.bootstrap_user(database, name="misha", chat_id=1001)
            await words.bootstrap_user(database, name="spouse", chat_id=2002)
            deck = await words.create_deck(database, owner["id"], "de", "B1.1")
            word, _ = await words.add_word(
                database, user_id=owner["id"], language="de", deck_id=deck["id"],
                word=Word(lemma="morgen", kind="other", translation="завтра",
                          example="Bis morgen.", pronunciation="", source_file="test"),
            )
            task = await scheduler.create_task(
                database, owner["id"], word_id=word["id"], task_type="flashcard_ru_de"
            )
            assert task is not None
            body = {"explain_task_id": task["task_id"]}
            requests: list[dict[str, Any]] = []
            config = api_settings(database.dsn)
            claude = fake_claude([
                message([{"type": "text", "text": "Потому что."}], "end_turn"),
                message([], "refusal"),
            ], requests)
            app = create_app(settings=config, database=database,
                             tutor=TutorService(config, claude=claude))  # type: ignore[arg-type]
            async with http(app) as client:
                self.assertEqual((await client.post(MESSAGES, headers=OWNER, json=body)).status_code, 404)
                await scheduler.submit_answer(database, owner["id"], task["task_id"], "morgen")
                self.assertEqual((await client.post(MESSAGES, headers=SPOUSE, json=body)).status_code, 404)
                self.assertEqual(requests, [])
                explained = await client.post(MESSAGES, headers=OWNER, json=body)
                self.assertEqual(explained.json()["text"], "Потому что.")
                self.assertIn(task["task_id"], json.dumps(requests[0]["messages"]))

                failed = await client.post(MESSAGES, headers=OWNER, json={"text": "x"})
                self.assertEqual((failed.status_code, failed.json()), (503, {"error": "ai_unavailable"}))
                async with database.connection() as conn:
                    await conn.execute("UPDATE users SET llm_monthly_cap_usd = 0")
                capped = await client.post(MESSAGES, headers=OWNER, json={"text": "x"})
                self.assertEqual((capped.status_code, capped.json()), (503, {"error": "budget_exceeded"}))


if __name__ == "__main__":
    unittest.main()
