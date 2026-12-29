from __future__ import annotations

import unittest
import unittest.mock
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, Mock

import httpx
from aiogram.types import CallbackQuery, Message

import cli
from api.app import create_app
from bot.jobs import clean_up
from bot.privacy import TutorReviewCallback, change_privacy, privacy_text
from bot.voice_import import import_conversations
from tests.support import temporary_database
from tests.test_api_tutor import OWNER, SPOUSE, api_settings
from vocab import llm, tutor_review, words

NOW = datetime.now(timezone.utc)


def turns(*texts: str) -> list[dict[str, str]]:
    return [{"role": ("tutor", "learner")[i % 2], "text": text} for i, text in enumerate(texts)]


class TutorReviewTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.context = temporary_database()
        self.database = await self.context.__aenter__()
        self.anna = await words.bootstrap_user(self.database, name="anna", chat_id=1001)
        self.boris = await words.bootstrap_user(self.database, name="spouse", chat_id=2002)

    async def asyncTearDown(self) -> None:
        await self.context.__aexit__(None, None, None)

    async def save(self, user: dict, external_id: str, started: datetime = NOW, *text: str) -> bool:
        return await tutor_review.save_conversation(
            self.database, user["id"], provider="test", external_id=external_id, version="v1",
            started_at=started, duration_seconds=60, transcript=turns(*(text or ("Hallo?", "Ja"))),
        )

    async def test_only_conversations_after_permission_are_exported(self) -> None:
        await self.save(self.boris, "no-permission")
        await llm.append_chat(self.database, self.boris["id"], "user", "private")
        await llm.append_chat(self.database, self.anna["id"], "user", "before permission")
        self.assertEqual(await tutor_review.export(self.database), [])

        since = await tutor_review.set_permission(self.database, self.anna["id"], True)
        again = await tutor_review.set_permission(self.database, self.anna["id"], True)
        self.assertEqual(since, again)
        await self.save(self.anna, "old", NOW - timedelta(days=1))
        await self.save(self.anna, "new", since)
        self.assertFalse(await self.save(self.anna, "new"))
        await llm.append_chat(self.database, self.anna["id"], "user", "Was heißt das?")
        await llm.append_chat(self.database, self.anna["id"], "assistant", "Gern.",
                              prompt_version="abc")
        found = await tutor_review.export(self.database)
        self.assertEqual([row["channel"] for row in found], ["voice", "chat"])
        self.assertEqual(found[1]["tutor_versions"], ["abc"])
        self.assertEqual([t["role"] for t in found[1]["transcript"]], ["learner", "tutor"])
        self.assertNotIn("private", str(found))
        self.assertNotIn("before permission", str(found))

        await tutor_review.set_permission(self.database, self.anna["id"], False)
        self.assertEqual(await tutor_review.export(self.database), [])
        await tutor_review.set_permission(self.database, self.anna["id"], True)
        self.assertEqual(await tutor_review.export(self.database), [])

    def test_private_details_and_signals(self) -> None:
        text = ("Anna, a.b@example.com, +49 170 1234567, DE89 3704 0044 0532 0130 00, "
                "https://x.de/1 www.foo.de/profil foo.de/profil foo.de am 26.12. um 10:30, z.B. morgen")
        self.assertEqual(
            tutor_review.hide_private_details(text, "anna"),
            "[name], [email], [number], [account], [link] [link] [link] [link] am 26.12. um 10:30, z.B. morgen",
        )
        signals = tutor_review.measure(turns(
            "Wie heißt das? Und warum?", "Ich habe nicht verstanden", "wort " * 46, "Ja, gut."
        ))
        self.assertEqual(signals["turns_with_several_questions"], 1)
        self.assertEqual(signals["long_tutor_turns"], 1)
        self.assertEqual(signals["learner_did_not_understand"], 1)

    async def test_findings_reopen_and_old_conversations_are_deleted(self) -> None:
        async def record(version: str) -> dict:
            return await tutor_review.record_finding(
                self.database, pattern="two-questions", description="Asks twice", version=version)

        await record("v1")
        await tutor_review.mark_fixed(self.database, pattern="two-questions", version="v2")
        row = await record("v3")
        self.assertEqual((row["seen_count"], row["first_version"], row["last_version"],
                          row["fixed_in"]), (2, "v1", "v3", None))
        with self.assertRaises(LookupError):
            await tutor_review.mark_fixed(self.database, pattern="other", version="v2")
        await self.save(self.anna, "ancient", NOW - timedelta(days=tutor_review.KEEP_DAYS + 1))
        await self.save(self.anna, "recent")
        self.assertEqual((await clean_up(self.database))["tutor_conversations"], 1)

    async def test_learner_decides_in_the_app_and_the_bot(self) -> None:
        app = create_app(settings=api_settings(self.database.dsn), database=self.database)
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            async def allowed(headers: dict[str, str]) -> bool:
                data = (await client.get("/api/v1/bootstrap", headers=headers)).json()
                return data["learner"]["tutor_review"]

            url = "/api/v1/privacy"
            self.assertEqual((await client.post(url, json={"tutor_review": True})).status_code, 401)
            self.assertEqual((await client.post(url, headers=SPOUSE, json={})).status_code, 422)
            reply = await client.post(url, headers=SPOUSE, json={"tutor_review": True})
            self.assertEqual(reply.json(), {"tutor_review": True})
            self.assertTrue(await allowed(SPOUSE))
            self.assertFalse(await allowed(OWNER))

        message = Mock(spec=Message, edit_text=AsyncMock())
        callback = Mock(spec=CallbackQuery, message=message, answer=AsyncMock())
        await change_privacy(callback, TutorReviewCallback(allow=False), self.database, self.boris)
        self.assertEqual(message.edit_text.await_args.args[0], privacy_text(False))
        user = await words.get_user(self.database, "spouse")
        self.assertIsNone(user["tutor_review_since"])

    async def test_voice_import_needs_permission_and_skips_known_calls(self) -> None:
        def answer(request: httpx.Request) -> httpx.Response:
            self.assertEqual(request.headers["xi-api-key"], "key")
            if request.url.path.endswith("/conversations"):
                item = {"start_time_unix_secs": int(NOW.timestamp()), "status": "done"}
                return httpx.Response(200, json={"has_more": False, "conversations": [
                    {**item, "conversation_id": "c1", "call_duration_secs": 300},
                    {**item, "conversation_id": "c2", "call_duration_secs": 9},
                ]})
            return httpx.Response(200, json={"version_id": "v7", "transcript": [
                {"role": "agent", "message": "Hallo?", "time_in_call_secs": 0},
                {"role": "agent", "message": None, "time_in_call_secs": 1},
                {"role": "user", "message": "Hi", "time_in_call_secs": 2},
            ]})

        async def load(agent: str = "a") -> dict[str, int]:
            user = await words.get_user(self.database, "anna")
            return await import_conversations(self.database, user, api_key="key", agent_id=agent,
                                              talk_agent_id="shared",
                                              transport=httpx.MockTransport(answer))

        with self.assertRaises(PermissionError):
            await load()
        await tutor_review.set_permission(
            self.database, self.anna["id"], True, since=NOW - timedelta(hours=1))
        with self.assertRaises(PermissionError):
            await load("shared")
        self.assertEqual(await load(), {"saved": 1, "already_saved": 0, "skipped": 1})
        self.assertEqual(await load(), {"saved": 0, "already_saved": 1, "skipped": 1})
        found = await tutor_review.export(self.database)
        self.assertEqual(found[0]["tutor_versions"], ["v7"])
        self.assertEqual(len(found[0]["transcript"]), 2)

    async def test_owner_can_allow_only_their_own_conversations(self) -> None:
        for name, code in (("spouse", 1), ("anna", 0)):
            args = cli.build_parser().parse_args(
                ["--database-url", self.database.dsn, "--user", name,
                 "tutor", "allow-own", "--since", "2026-12-26"])
            with unittest.mock.patch.dict("os.environ", {"OWNER_CHAT_ID": "1001"}):
                self.assertEqual(await cli.run(args), code)


if __name__ == "__main__":
    unittest.main()
