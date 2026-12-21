from __future__ import annotations

import unittest
from datetime import timedelta
from unittest.mock import AsyncMock, Mock, patch

import httpx
from aiogram.types import CallbackQuery, Chat, Message, Update, User
from pydantic import SecretStr

import cli
from api import limits
from api.app import create_app
from api.config import ApiSettings
from bot.access import (
    app_access_action,
    app_access_text,
    handle_stranger,
    learner_access_action,
)
from bot.curator import run_plan_cycle
from bot.keyboards import AppAccessCallback, LearnerAccessCallback, app_access_keyboard
from bot.middleware import LearnerMiddleware
from bot.push import run_push_cycle
from vocab import access, quick_check, words

from .support import temporary_database


class AppAccessTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.context = temporary_database()
        self.database = await self.context.__aenter__()
        self.anna = await words.bootstrap_user(self.database, name="anna", chat_id=101)
        self.boris = await words.bootstrap_user(self.database, name="boris", chat_id=102)
        settings = ApiSettings(
            DATABASE_URL=self.database.dsn,
            OWNER_CHAT_ID=101,
            OWNER_API_TOKEN=SecretStr("owner-token"),
            API_TOKENS="",
        )
        app = create_app(
            settings=settings, database=self.database, grader=Mock(available=False), tutor=Mock(available=False)
        )
        self.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app, client=("127.0.0.1", 1)), base_url="http://test"
        )

    async def asyncTearDown(self) -> None:
        await self.client.aclose()
        await self.context.__aexit__(None, None, None)

    async def pair(self, code: str, client: str = "9.9.9.9") -> httpx.Response:
        return await self.client.post(
            "/api/v1/pair",
            json={"code": code, "device_name": "iPhone"},
            headers={"X-Forwarded-For": client},
        )

    async def status(self, token: str) -> int:
        response = await self.client.get(
            "/api/v1/bootstrap", headers={"Authorization": f"Bearer {token}"}
        )
        return response.status_code

    async def test_code_gives_its_own_learner_one_device_token(self) -> None:
        code = await access.create_code(self.database, self.boris["id"])
        first = await self.pair(code.lower().replace("-", " "))
        self.assertEqual(first.status_code, 200)
        self.assertEqual(first.json()["learner_id"], self.boris["id"])
        token = first.json()["token"]
        me = await self.client.get("/api/v1/bootstrap", headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(me.json()["learner"]["id"], self.boris["id"])
        self.assertEqual((await self.pair(code)).status_code, 401)  # works once

        async with self.database.connection() as conn:
            stored = await (await conn.execute("SELECT * FROM app_devices")).fetchone()
        self.assertNotIn(token, str(stored))

    async def test_new_code_replaces_the_old_and_codes_expire(self) -> None:
        old = await access.create_code(self.database, self.anna["id"])
        new = await access.create_code(self.database, self.anna["id"])
        self.assertEqual((await self.pair(old)).status_code, 401)
        self.assertEqual((await self.pair(new)).status_code, 200)
        with patch.object(access, "CODE_LIFETIME", timedelta(seconds=-1)):
            expired = await access.create_code(self.database, self.anna["id"])
        self.assertEqual((await self.pair(expired)).status_code, 401)

    async def test_revoking_a_device_is_limited_to_its_owner(self) -> None:
        token, _ = await access.redeem_code(
            self.database, await access.create_code(self.database, self.anna["id"]), "iPhone"
        )
        device = (await access.list_devices(self.database, self.anna["id"]))[0]
        self.assertFalse(await access.revoke_device(self.database, self.boris["id"], device["id"]))
        self.assertEqual(await self.status(token), 200)
        self.assertTrue(await access.revoke_device(self.database, self.anna["id"], device["id"]))
        self.assertEqual(await self.status(token), 401)

    async def test_blocking_ends_every_way_in_and_unblocking_revives_no_token(self) -> None:
        token, _ = await access.redeem_code(
            self.database, await access.create_code(self.database, self.anna["id"]), "iPhone"
        )
        code = await access.create_code(self.database, self.anna["id"])
        self.assertEqual(await self.status("owner-token"), 200)
        await access.set_blocked(self.database, self.anna["id"], True)
        self.assertEqual(await self.status(token), 401)
        self.assertEqual(await self.status("owner-token"), 401)
        self.assertEqual((await self.pair(code)).status_code, 401)
        await access.set_blocked(self.database, self.anna["id"], False)
        self.assertEqual(await self.status(token), 401)
        self.assertEqual(await self.status("owner-token"), 200)

    async def test_guessing_codes_is_stopped_per_client(self) -> None:
        for _ in range(limits.FAILED_CODES):
            self.assertEqual((await self.pair("WRONG")).status_code, 401)
        self.assertEqual((await self.pair("WRONG")).status_code, 429)
        code = await access.create_code(self.database, self.anna["id"])
        self.assertEqual((await self.pair(code)).status_code, 429)
        self.assertEqual((await self.pair(code, client="8.8.8.8")).status_code, 200)
        self.assertEqual(await self.status("owner-token"), 200)  # other requests still work

    async def test_oversized_and_too_frequent_requests_are_refused(self) -> None:
        with patch.object(limits, "MAX_BODY_BYTES", 10):
            self.assertEqual((await self.pair("A" * 30)).status_code, 413)
        with patch.object(limits.RateCounter, "full", return_value=True):
            self.assertEqual((await self.client.get("/api/v1/health")).status_code, 429)

    async def test_bot_issues_a_working_code_and_disconnects_a_device(self) -> None:
        message = Mock(spec=Message, answer=AsyncMock(), edit_text=AsyncMock())
        callback = Mock(spec=CallbackQuery, message=message, answer=AsyncMock())
        await app_access_action(callback, AppAccessCallback(action="code"), self.database, self.anna)
        button = message.answer.await_args.kwargs["reply_markup"].inline_keyboard[0][0]
        self.assertIn(button.copy_text.text, message.answer.await_args.args[0])
        self.assertEqual((await self.pair(button.copy_text.text)).status_code, 200)

        devices = await access.list_devices(self.database, self.anna["id"])
        self.assertIn("• iPhone", app_access_text(devices, "Europe/Berlin"))
        off = AppAccessCallback.unpack(
            app_access_keyboard(devices).inline_keyboard[1][0].callback_data
        )
        await app_access_action(callback, off, self.database, self.anna)
        self.assertEqual(await access.list_devices(self.database, self.anna["id"]), [])
        self.assertNotIn("Connected devices", message.edit_text.await_args.args[0])

    async def test_quiz_pauses_chat_reminders_only_while_the_device_is_in_use(self) -> None:
        token, _ = await access.redeem_code(
            self.database, await access.create_code(self.database, self.anna["id"]), "iPhone"
        )

        async def sync(quiz: str | None) -> bool:
            headers = {"Authorization": f"Bearer {token}"} | ({"X-AiLang-Quiz": quiz} if quiz else {})
            response = await self.client.get("/api/v1/bootstrap", headers=headers)
            self.assertEqual(response.status_code, 200)
            return await access.quiz_replaces_reminders(self.database, self.anna["id"])

        self.assertFalse(await sync(None))
        self.assertTrue(await sync("on"))
        self.assertTrue(await sync(None))
        self.assertFalse(await access.quiz_replaces_reminders(self.database, self.boris["id"]))
        with patch("bot.push.scheduler.claim_push", AsyncMock(return_value=None)) as claim:
            await run_push_cycle(AsyncMock(), self.database)
        self.assertEqual([call.args[1] for call in claim.await_args_list], [self.boris["id"]])
        with patch("bot.curator.reminders.ensure_refresh", AsyncMock()) as plan:
            await run_plan_cycle(AsyncMock(), self.database)
        self.assertEqual([call.args[1] for call in plan.await_args_list], [self.boris["id"]])
        async with self.database.connection() as conn:
            await conn.execute("UPDATE app_devices SET last_used_at = now() - interval '4 days'")
        self.assertFalse(await access.quiz_replaces_reminders(self.database, self.anna["id"]))
        self.assertFalse(await sync("off"))

    async def test_app_gets_english_explanations(self) -> None:
        for expected, answer, note in (
            ("der Vertrag", "Vertrag", "needs its article"),
            ("abgeschafft", "abgechafft", "is missing"),
            ("abgeschafft", "abgeschbfft", "Correction"),
        ):
            kind = "recall" if " " in expected else "cloze"
            context = {
                "language": "de", "exercise_type": kind, "expected": {"answer": expected},
                "card": {"kind": "noun"},
            }
            grade = quick_check.check(context, answer, english=True)
            self.assertIn(note, grade.feedback_ru)
            self.assertNotRegex(grade.feedback_ru, "[А-Яа-я]")

    async def start(self, chat_id: int, text: str = "/start") -> tuple[AsyncMock, AsyncMock]:
        bot, handler = AsyncMock(), AsyncMock()
        update = Update(
            update_id=1,
            message=Message(
                message_id=1, date=0, chat=Chat(id=chat_id, type="private"), text=text,
                from_user=User(id=chat_id, is_bot=False, first_name="Anna", username="anna_t"),
            ),
        )
        await LearnerMiddleware(self.database, 101)(handler, update, {"bot": bot})
        return bot, handler

    async def press(self, learner: dict, action: str, chat_id: int) -> AsyncMock:
        bot = AsyncMock()
        message = Mock(spec=Message, edit_text=AsyncMock())
        callback = Mock(spec=CallbackQuery, message=message, answer=AsyncMock())
        await learner_access_action(
            callback, LearnerAccessCallback(action=action, chat_id=chat_id),
            self.database, learner, bot, owner_chat_id=101,
        )
        return bot

    async def test_stranger_gets_service_only_after_the_owner_approves(self) -> None:
        bot, handler = await self.start(555, "hello")
        bot.send_message.assert_not_awaited()
        bot, handler = await self.start(555)
        self.assertEqual([c.args[0] for c in bot.send_message.await_args_list], [101, 555])
        self.assertIn("@anna_t", bot.send_message.await_args_list[0].args[1])
        bot, handler = await self.start(555)  # the owner is asked once
        self.assertEqual([c.args[0] for c in bot.send_message.await_args_list], [555])
        handler.assert_not_awaited()
        self.assertEqual(len(await words.list_users(self.database)), 2)

        await self.press(self.boris, "approve", 555)  # only the owner may approve
        self.assertIsNone(await access.learner_for_chat(self.database, 555))

        bot = await self.press(self.anna, "approve", 555)
        self.assertEqual(bot.send_message.await_args.args[0], 555)
        learner = await access.learner_for_chat(self.database, 555)
        self.assertEqual(learner["name"], "Anna 2")  # "anna" is another learner
        decks = await words.list_decks(self.database, learner["id"])
        self.assertEqual([deck["name"] for deck in decks], ["My words"])
        _, handler = await self.start(555)
        handler.assert_awaited_once()
        bot = await self.press(self.anna, "approve", 555)
        bot.send_message.assert_not_awaited()

        await self.press(self.anna, "block", 555)
        bot, handler = await self.start(555)
        bot.send_message.assert_not_awaited()
        handler.assert_not_awaited()
        await self.press(self.anna, "unblock", 555)
        self.assertIsNotNone(await access.learner_for_chat(self.database, 555))

    async def test_declined_people_stay_out_until_approved(self) -> None:
        await self.start(555)
        await self.press(self.anna, "decline", 555)
        bot, _ = await self.start(555)
        bot.send_message.assert_not_awaited()
        await self.press(self.anna, "approve", 555)
        self.assertIsNotNone(await access.learner_for_chat(self.database, 555))

    async def test_requests_are_limited_and_retried_when_the_owner_was_not_told(self) -> None:
        bot = AsyncMock()
        bot.send_message.side_effect = RuntimeError("Telegram is down")
        with self.assertRaises(RuntimeError):
            await handle_stranger(bot, self.database, 101, 555, None)
        with patch.object(access, "MAX_REQUESTS_PER_DAY", 1):
            self.assertEqual(await access.request_access(self.database, 555, "A", None), "new")
            self.assertEqual(await access.request_access(self.database, 556, "B", None), "closed")

    async def test_administrator_adds_and_blocks_a_learner(self) -> None:
        async def run(*arguments: str) -> dict:
            args = cli.build_parser().parse_args(["--database-url", self.database.dsn, *arguments])
            return await cli.command_user(self.database, args)

        added = await run("user", "add", "clara", "--chat-id", "103")
        self.assertEqual(added["chat_id"], 103)
        with self.assertRaises(ValueError):
            await run("user", "add", "Clara", "--chat-id", "104")
        with self.assertRaises(ValueError):
            await run("user", "add", "dora", "--chat-id", "103")
        self.assertIsNotNone((await run("user", "block", "clara"))["blocked_at"])
        self.assertIsNone(await access.learner_for_chat(self.database, 103))
        self.assertIsNone((await run("user", "unblock", "clara"))["blocked_at"])


if __name__ == "__main__":
    unittest.main()
