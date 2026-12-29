from __future__ import annotations

import json
import unittest
from typing import Any

import httpx
from pydantic import SecretStr

from api.app import create_app
from bot.talk import TalkService, agent_config, lesson_prompt
from tests.support import temporary_database
from tests.test_api_tutor import OWNER, SPOUSE, api_settings, http
from tests.test_claude_tutor import fake_claude, message
from vocab import db, talk, tutor_review, words
from vocab.models import Word

TALK = "/api/v1/talk"


def review(ids: list[int], **changes: Any) -> dict[str, Any]:
    result = {
        "words": [
            {"word_id": ids[0], "status": "alone", "sentence": "Ich nehme an, das geht."},
            {"word_id": ids[1], "status": "helped", "sentence": ""},
            {"word_id": 999_999, "status": "alone", "sentence": "x"},
        ],
        "corrections": [
            {"said": "ich warte auf dem Bus", "correct": "Ich warte auf den Bus.", "why": "a"},
            {"said": "Das habe ich nie gesagt", "correct": "Nein.", "why": "invented"},
            {"said": "Ich nehme an, das geht.", "correct": "Ich nehme an das geht", "why": "same"},
        ],
        "new_words": [{"text": "die Haltestelle", "reason": "You asked for it."}],
        "went_well": "You kept talking.", "next_focus": "Cases after auf.",
        "next_mission": "You call a taxi.", **changes,
    }
    return message([{"type": "text", "text": json.dumps(result)}], "end_turn")


class ElevenLabs:
    """A scripted ElevenLabs; no network."""

    def __init__(self) -> None:
        self.calls = 0
        self.fail = False
        self.known = True
        self.status = "done"
        self.seconds = 240
        self.turns = ["Ja.", "Ich warte auf dem Bus.", "Ich nehme an, das geht."]

    def __call__(self, request: httpx.Request) -> httpx.Response:
        assert request.headers["xi-api-key"] == "voice-key"
        if request.url.path.endswith("get-signed-url"):
            if self.fail:
                return httpx.Response(500)
            assert request.url.params["agent_id"] == "agent-1"
            self.calls += 1
            return httpx.Response(200, json={
                "signed_url": f"wss://voice.test/?conversation_id=c{self.calls}",
            })
        if not self.known:
            return httpx.Response(404)
        transcript = [{"role": "agent", "message": "Bereit?", "time_in_call_secs": 0}] + [
            {"role": "user", "message": text, "time_in_call_secs": 5} for text in self.turns
        ]
        return httpx.Response(200, json={
            "status": self.status, "metadata": {"call_duration_secs": self.seconds},
            "transcript": transcript,
        })


class TalkTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.context = temporary_database()
        self.database = await self.context.__aenter__()
        self.owner = await words.bootstrap_user(self.database, name="misha", chat_id=1001)
        await words.bootstrap_user(self.database, name="spouse", chat_id=2002)
        deck = await words.create_deck(self.database, self.owner["id"], "de", "B1.1")
        self.ids = []
        for lemma in ("annehmen", "gelingen", "vorhanden", "mager"):
            word, _ = await words.add_word(
                self.database, user_id=self.owner["id"], language="de", deck_id=deck["id"],
                word=Word(lemma=lemma, kind="other", translation="перевод", example="Beispiel.",
                          pronunciation="", source_file="test"),
            )
            self.ids.append(word["id"])
        self.voice = ElevenLabs()
        self.requests: list[dict[str, Any]] = []

    async def asyncTearDown(self) -> None:
        await self.context.__aexit__(None, None, None)

    def app(self, *responses: dict[str, Any], **settings: Any) -> Any:
        config = api_settings(self.database.dsn, **{
            "ELEVENLABS_API_KEY": SecretStr("voice-key"), "ELEVENLABS_AGENT_ID": "agent-1",
            **settings,
        })
        service = TalkService(
            config, claude=fake_claude(list(responses), self.requests),
            transport=httpx.MockTransport(self.voice),
        )
        return create_app(settings=config, database=self.database, voice=service)

    async def sql(self, query: str, *values: Any) -> None:
        async with self.database.connection() as conn:
            await conn.execute(query, values)

    async def test_lesson_result_shapes_the_next_lesson(self) -> None:
        async with http(self.app(review(self.ids))) as client:
            self.assertEqual((await client.get(TALK)).status_code, 401)
            today = (await client.get(TALK, headers=OWNER)).json()
            self.assertEqual((today["seconds_left"], today["minutes_per_day"]), (600, 10))
            lesson = today["lesson"]
            self.assertEqual([w["word_id"] for w in lesson["plan"]["words"]], self.ids[:3])
            self.assertIsNone(lesson["plan"]["recap"])
            again = (await client.get(TALK, headers=OWNER)).json()
            self.assertEqual(again["lesson"]["id"], lesson["id"])

            url = f"{TALK}/{lesson['id']}"
            for action in ("start", "finish"):
                foreign = await client.post(f"{url}/{action}", headers=SPOUSE)
                self.assertIn(foreign.status_code, {404})
            call = (await client.post(f"{url}/start", headers=OWNER)).json()
            self.assertEqual((call["url"], call["max_seconds"]), ("wss://voice.test/?conversation_id=c1", 600))
            override = json.loads(call["opening"])["conversation_config_override"]
            self.assertIn("annehmen", override["agent"]["prompt"]["prompt"])
            self.assertEqual(override["conversation"]["max_duration_seconds"], 600)

            self.voice.status = "processing"
            waiting = await client.post(f"{url}/finish", headers=OWNER)
            self.assertEqual(waiting.status_code, 202)
            self.voice.status = "done"
            result = (await client.post(f"{url}/finish", headers=OWNER)).json()["result"]
            self.assertEqual([w["status"] for w in result["words"]], ["alone", "helped", "not_used"])
            self.assertEqual([c["said"] for c in result["corrections"]], ["ich warte auf dem Bus"])
            repeated = (await client.post(f"{url}/finish", headers=OWNER)).json()
            self.assertEqual(repeated["result"], result)
            self.assertEqual(len(self.requests), 1)  # A repeated request is not paid again.

            following = (await client.get(TALK, headers=OWNER)).json()
            self.assertEqual(following["seconds_left"], 360)
            plan = following["lesson"]["plan"]
            self.assertEqual([w["word_id"] for w in plan["words"][:2]], self.ids[1:3])
            self.assertEqual((plan["mission"], plan["focus"]), ("You call a taxi.", "Cases after auf."))
            self.assertEqual(plan["recap"]["corrections"], result["corrections"])
            self.assertIn("ich warte auf dem Bus", lesson_prompt(plan, 300))
        # Reviews of tutor quality were never allowed, so the transcript is not kept.
        async with self.database.connection() as conn:
            self.assertEqual(await db.fetch_all(conn, "SELECT id FROM tutor_conversations"), [])

    async def test_daily_limit_and_unfinished_calls(self) -> None:
        async with http(self.app()) as client:
            lesson = (await client.get(TALK, headers=OWNER)).json()["lesson"]
            url = f"{TALK}/{lesson['id']}"
            self.voice.fail = True
            self.assertEqual((await client.post(f"{url}/start", headers=OWNER)).status_code, 503)
            self.voice.fail = False
            self.assertEqual((await client.post(f"{url}/start", headers=OWNER)).status_code, 200)

            # The call is still running: all its minutes are reserved and no second one can start.
            self.voice.status = "in-progress"
            state = (await client.get(TALK, headers=OWNER)).json()
            self.assertEqual((state["seconds_left"], state["call_open"]), (0, True))
            second = f"{TALK}/{state['lesson']['id']}/start"
            self.assertEqual((await client.post(second, headers=OWNER)).status_code, 409)

            # The app was closed during the call; the next visit frees the unused minutes.
            self.voice.status, self.voice.seconds = "done", 560
            state = (await client.get(TALK, headers=OWNER)).json()
            self.assertEqual((state["seconds_left"], state["waiting_for_result"]), (40, lesson["id"]))
            self.assertEqual((await client.post(second, headers=OWNER)).status_code, 409)
            await self.sql("UPDATE talk_lessons SET started_at = started_at - interval '1 day'")
            self.assertEqual((await client.get(TALK, headers=OWNER)).json()["seconds_left"], 600)

    async def test_next_lesson_builds_on_a_call_recovered_later(self) -> None:
        async with http(self.app(review(self.ids))) as client:
            lesson = (await client.get(TALK, headers=OWNER)).json()["lesson"]
            url = f"{TALK}/{lesson['id']}"
            await client.post(f"{url}/start", headers=OWNER)
            # The app was closed during the call. Opening it again prepares a lesson too early.
            early = (await client.get(TALK, headers=OWNER)).json()
            self.assertEqual((early["waiting_for_result"], early["call_open"]), (lesson["id"], False))
            await client.post(f"{url}/finish", headers=OWNER)
            plan = (await client.get(TALK, headers=OWNER)).json()["lesson"]["plan"]
            self.assertEqual(plan["mission"], "You call a taxi.")
            self.assertEqual(plan["recap"]["corrections"][0]["said"], "ich warte auf dem Bus")

    async def test_result_that_cannot_be_made_can_be_skipped(self) -> None:
        async with http(self.app(message([], "refusal"))) as client:
            lesson = (await client.get(TALK, headers=OWNER)).json()["lesson"]
            url = f"{TALK}/{lesson['id']}"
            self.assertEqual((await client.post(f"{url}/skip", headers=OWNER)).status_code, 404)
            await client.post(f"{url}/start", headers=OWNER)
            self.assertEqual((await client.post(f"{url}/finish", headers=OWNER)).status_code, 503)
            self.assertEqual((await client.post(f"{url}/skip", headers=SPOUSE)).status_code, 404)
            self.assertEqual((await client.post(f"{url}/skip", headers=OWNER)).status_code, 200)
            state = (await client.get(TALK, headers=OWNER)).json()
            self.assertIsNone(state["waiting_for_result"])
            self.assertEqual(state["seconds_left"], 360)  # The minutes were still used.
            again = await client.post(f"{TALK}/{state['lesson']['id']}/start", headers=OWNER)
            self.assertEqual(again.status_code, 200)
            self.assertEqual(len(self.requests), 1)

    async def test_a_call_that_never_connected_costs_nothing(self) -> None:
        async with http(self.app()) as client:
            lesson = (await client.get(TALK, headers=OWNER)).json()["lesson"]
            url = f"{TALK}/{lesson['id']}"
            await client.post(f"{url}/start", headers=OWNER)
            self.voice.known = False
            self.assertEqual((await client.post(f"{url}/finish", headers=OWNER)).status_code, 202)
            await self.sql("UPDATE talk_lessons SET started_at = started_at - interval '4 minutes'")
            ended = (await client.post(f"{url}/finish", headers=OWNER)).json()
            self.assertEqual((ended["status"], ended["result"]), ("failed", None))
            self.assertEqual((await client.get(TALK, headers=OWNER)).json()["seconds_left"], 600)

    async def test_short_call_failed_review_and_saved_transcript(self) -> None:
        await tutor_review.set_permission(self.database, self.owner["id"], True)
        app = self.app(message([], "refusal"), review(self.ids))
        async with http(app) as client:
            lesson = (await client.get(TALK, headers=OWNER)).json()["lesson"]
            url = f"{TALK}/{lesson['id']}"
            await client.post(f"{url}/start", headers=OWNER)
            self.assertEqual((await client.post(f"{url}/finish", headers=OWNER)).status_code, 503)
            retried = (await client.post(f"{url}/finish", headers=OWNER)).json()
            self.assertEqual(retried["status"], "finished")
            saved = await tutor_review.export(self.database)
            self.assertEqual(len(saved), 1)
            self.assertTrue(saved[0]["tutor_versions"][0].startswith("talk-"))

            lesson = (await client.get(TALK, headers=OWNER)).json()["lesson"]
            url = f"{TALK}/{lesson['id']}"
            self.voice.turns, self.voice.seconds = ["Ja."], 20
            await client.post(f"{url}/start", headers=OWNER)
            short = (await client.post(f"{url}/finish", headers=OWNER)).json()
            self.assertEqual((short["status"], short["result"]), ("finished", None))
            self.assertEqual(len(self.requests), 2)

    async def test_switched_off_and_without_cards(self) -> None:
        async with http(self.app(ELEVENLABS_AGENT_ID=None)) as client:
            self.assertEqual((await client.get(TALK, headers=OWNER)).status_code, 503)
            boot = (await client.get("/api/v1/bootstrap", headers=OWNER)).json()
            self.assertFalse(boot["learner"]["talk_available"])
        async with http(self.app()) as client:
            boot = (await client.get("/api/v1/bootstrap", headers=OWNER)).json()
            self.assertTrue(boot["learner"]["talk_available"])
            self.assertIsNone((await client.get(TALK, headers=SPOUSE)).json()["lesson"])

    def test_agent_is_private_and_words_that_need_work_come_first(self) -> None:
        platform = agent_config()["platform_settings"]
        self.assertTrue(platform["auth"]["enable_auth"])
        self.assertFalse(platform["privacy"]["record_voice"])
        rows = [
            {"id": i, "lemma": f"w{i}", "card": {"translation": ""}, "reps": reps, "lapses": 0,
             "due": due, "missed": missed}
            for i, (reps, due, missed) in enumerate(
                [(5, False, 0), (None, None, 0), (2, True, 0), (2, False, 3), (4, False, 0)])
        ]
        self.assertEqual([w["word_id"] for w in talk.choose_words(rows, [4])], [4, 3, 2])


if __name__ == "__main__":
    unittest.main()
