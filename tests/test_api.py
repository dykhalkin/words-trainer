from __future__ import annotations

import unittest
from datetime import datetime, timezone
from typing import Any

import httpx
from pydantic import SecretStr

from api.app import create_app
from api.config import ApiSettings
from api.serializers import grading_prompt, serialize_card
from vocab import db, grading, words
from vocab.models import Noun, Phrase, Verb, VerbPrep

from .support import temporary_database


class FakeGrader:
    def __init__(self, *, available: bool = True, grade_result: grading.AnswerGrade | None = None):
        self.available = available
        self.grade_result = grade_result
        self.calls: list[dict[str, Any]] = []

    async def grade(self, database, learner, *, context, answer, english=False) -> grading.AnswerGrade:
        self.calls.append({"learner_id": learner["id"], "context": context, "answer": answer})
        if not self.available:
            raise RuntimeError("OpenAI is not configured")
        assert self.grade_result is not None
        return self.grade_result


class SerializerTests(unittest.TestCase):
    def test_serialize_verb_and_noun_cloze_invariants(self) -> None:
        now = datetime.now(timezone.utc)
        noun = Noun(
            lemma="der Vertrag",
            kind="noun",
            translation="договор",
            example="Wir haben den Vertrag gestern unterschrieben.",
            pronunciation="fer-trak",
            article="der",
            singular="Vertrag",
            plural_full="die Verträge",
        )
        noun_row = {
            "id": 1,
            "user_id": 1,
            "deck_id": 10,
            "language": "de",
            "kind": "noun",
            "card": db.word_to_card(noun),
            "card_status": "active",
            "deck_is_archive": False,
            "p_word_id": None,
        }
        serialized_noun = serialize_card(noun_row, now=now)
        self.assertIsNone(serialized_noun["cloze"])  # Spec 5.1: never noun cloze
        self.assertEqual(serialized_noun["article"], "der")
        self.assertEqual(serialized_noun["plural_full"], "die Verträge")
        self.assertEqual(serialized_noun["stage"], "new")

        verb = Verb(
            lemma="schweigen",
            kind="verb",
            translation="молчать",
            example="Er schweigt dazu.",
            pronunciation="shvai-gen",
            conjugation={
                "praesens": ["ich schweige", "du schweigst", "er/es/sie schweigt", "wir schweigen", "ihr schweigt", "Sie schweigen"],
                "perfekt": ["ich habe geschwiegen", "du hast geschwiegen", "er/es/sie hat geschwiegen", "wir haben geschwiegen", "ihr habt geschwiegen", "Sie haben geschwiegen"],
                "praeteritum": ["ich schwieg", "du schwiegst", "er/es/sie schwieg", "wir schwiegen", "ihr schwiegt", "Sie schwiegen"],
            },
        )
        verb_row = {
            "id": 2,
            "user_id": 1,
            "deck_id": 10,
            "language": "de",
            "kind": "verb",
            "card": db.word_to_card(verb),
            "card_status": "active",
            "deck_is_archive": False,
            "p_word_id": 2,
            "reps": 3,
            "lapses": 0,
            "ease": 2.6,
            "interval_days": 8.0,
            "due_at": now,
        }
        serialized_verb = serialize_card(verb_row, now=now)
        self.assertEqual(serialized_verb["cloze"], {"sentence_with_blank": "Er ___ dazu.", "blank_answer": "schweigt"})
        self.assertEqual(serialized_verb["verb_strip"]["praesens"], "schweigt")
        self.assertEqual(serialized_verb["verb_strip"]["perfekt"], "hat geschwiegen")
        self.assertEqual(serialized_verb["stage"], "consolidation")
        self.assertTrue(len(serialized_verb["verb_forms"]) >= 3)

        phrase = Phrase(
            lemma="auf den Punkt bringen",
            kind="phrase",
            phrase_type="fixed",
            translation="сформулировать точно",
            example="Sie konnte das Problem auf den Punkt bringen.",
            pronunciation="",
        )
        phrase_row = {
            "id": 3,
            "user_id": 1,
            "deck_id": 10,
            "language": "de",
            "kind": "phrase",
            "card": db.word_to_card(phrase),
            "card_status": "active",
            "deck_is_archive": False,
            "p_word_id": None,
        }
        serialized_phrase = serialize_card(phrase_row, now=now)
        self.assertEqual(
            serialized_phrase["cloze"],
            {
                "sentence_with_blank": "Sie konnte das Problem ___.",
                "blank_answer": "auf den Punkt bringen",
            },
        )


class ApiIntegrationTests(unittest.IsolatedAsyncioTestCase):
    async def test_bootstrap_idempotent_sync_and_semantic_grading(self) -> None:
        async with temporary_database() as database:
            # Seed two learners and a B1.1 deck for owner
            owner = await words.bootstrap_user(database, name="misha", chat_id=1001)
            other = await words.bootstrap_user(database, name="spouse", chat_id=2002)

            b11 = await words.create_deck(database, owner["id"], "de", "B1.1")
            other_deck = await words.create_deck(database, other["id"], "de", "A2")

            card1, _ = await words.add_word(
                database,
                user_id=owner["id"],
                deck_id=b11["id"],
                language="de",
                word=VerbPrep(
                    lemma="beeinflussen",
                    kind="verb_prep",
                    verb="beeinflussen",
                    preposition="",
                    case="Akk",
                    translation="влиять",
                    sense="оказывать влияние",
                    usage_context="О факторе, который меняет решение",
                    example="Das Wetter beeinflusst unsere Pläne.",
                    pronunciation="",
                ),
            )
            await words.add_word(
                database,
                user_id=other["id"],
                deck_id=other_deck["id"],
                language="de",
                word=Noun(
                    lemma="der Tisch",
                    kind="noun",
                    article="der",
                    singular="Tisch",
                    plural_full="die Tische",
                    translation="стол",
                    example="Der Tisch ist groß.",
                    pronunciation="",
                ),
            )

            fake_grader = FakeGrader(
                available=True,
                grade_result=grading.AnswerGrade(
                    decision="accepted",
                    feedback_ru="Подходит по смыслу, но отслеживается другой глагол.",
                    target_reproduced=False,
                    task_valid=True,
                    comparison_expression="ändern",
                    corrected_answer=None,
                ),
            )
            settings = ApiSettings(
                DATABASE_URL=database.dsn,
                OWNER_CHAT_ID=1001,
                OWNER_API_TOKEN=SecretStr("secret-owner-token"),
                API_TOKENS="spouse:secret-spouse-token",
            )
            app = create_app(settings=settings, database=database, grader=fake_grader)  # type: ignore[arg-type]

            transport = httpx.ASGITransport(app=app)
            async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
                # 1. Health is public
                health = await client.get("/api/v1/health")
                self.assertEqual(health.status_code, 200)
                self.assertTrue(health.json()["ai_grading_available"])

                # 2. Missing / wrong token rejected
                unauth = await client.get("/api/v1/bootstrap")
                self.assertEqual(unauth.status_code, 401)

                bad_auth = await client.get(
                    "/api/v1/bootstrap",
                    headers={"Authorization": "Bearer wrong-token"},
                )
                self.assertEqual(bad_auth.status_code, 401)

                # 3. Valid owner bootstrap returns B1.1 deck and only owner's cards
                headers = {"Authorization": "Bearer secret-owner-token"}
                boot = await client.get("/api/v1/bootstrap", headers=headers)
                self.assertEqual(boot.status_code, 200)
                body = boot.json()
                self.assertEqual(body["learner"]["name"], "misha")
                deck_names = [d["name"] for d in body["decks"]]
                self.assertIn("B1.1", deck_names)
                self.assertNotIn("A2", deck_names)
                self.assertEqual(len(body["cards"]), 1)
                self.assertEqual(body["cards"][0]["id"], card1["id"])

                # 4. Semantic grading endpoint maps accepted alternative -> fits
                grade_res = await client.post(
                    "/api/v1/grade-semantic",
                    headers=headers,
                    json={
                        "word_id": card1["id"],
                        "exercise_type": "recall",
                        "prompt": "оказывать влияние",
                        "answer_language": "de",
                        "answer": "ändern",
                    },
                )
                self.assertEqual(grade_res.status_code, 200)
                g_body = grade_res.json()
                self.assertEqual(g_body["status"], "fits")
                self.assertEqual(g_body["quality"], 0)
                self.assertEqual(g_body["comparison_expression"], "ändern")
                self.assertEqual(g_body["grading_source"], "tutor")

                # A plain typo is settled without the grader, which would say "accepted".
                typo_res = await client.post(
                    "/api/v1/grade-semantic",
                    headers=headers,
                    json={
                        "word_id": card1["id"],
                        "exercise_type": "recall",
                        "prompt": "оказывать влияние",
                        "answer_language": "de",
                        "answer": "beeinflusen",
                        "expected_answer": "beeinflussen",
                    },
                )
                typo = typo_res.json()
                self.assertEqual(typo["status"], "almost_correct")
                self.assertEqual(typo["quality"], 3)
                self.assertEqual(typo["grading_source"], "deterministic")

                # 5. Offline review sync is strictly idempotent
                sync_payload = {
                    "reviews": [
                        {
                            "client_event_id": "ios-evt-0001",
                            "word_id": card1["id"],
                            "deck_id": b11["id"],
                            "exercise_type": "recall",
                            "response_mode": "free_text",
                            "answer_language": "de",
                            "prompt": "оказывать влияние",
                            "expected_answer": "beeinflussen",
                            "answer": "beeinflussen",
                            "status": "correct",
                            "quality": 5,
                            "affects_schedule": True,
                            "grading_source": "deterministic",
                        }
                    ],
                    "reports": [
                        {
                            "client_event_id": "ios-rep-0001",
                            "task_id": "ios-evt-0001",
                            "word_id": card1["id"],
                            "category": "exercise",
                            "comment": "Prompt hint was slightly ambiguous",
                        }
                    ],
                }
                sync1 = await client.post("/api/v1/sync/reviews", headers=headers, json=sync_payload)
                self.assertEqual(sync1.status_code, 200)
                self.assertIn("ios-evt-0001", sync1.json()["synced_event_ids"])

                # Retry identical batch -> skipped, no duplicate review or SRS double-advance!
                sync2 = await client.post("/api/v1/sync/reviews", headers=headers, json=sync_payload)
                self.assertEqual(sync2.status_code, 200)
                self.assertIn("ios-evt-0001", sync2.json()["skipped_event_ids"])

                boot2 = await client.get("/api/v1/bootstrap", headers=headers)
                b2 = boot2.json()
                self.assertEqual(b2["cards"][0]["streak"], 1)
                self.assertEqual(b2["stats"]["overall"]["today"]["review_attempts"], 1)
                self.assertEqual(len(b2["reports"]), 1)
                self.assertEqual(b2["reports"][0]["category"], "exercise")

                # 6. Archive sync moves card to Archive deck
                arch_res = await client.post(
                    "/api/v1/sync/reviews",
                    headers=headers,
                    json={"archives": [{"client_event_id": "ios-arch-0001", "word_id": card1["id"]}]},
                )
                self.assertEqual(arch_res.status_code, 200)
                boot3 = await client.get("/api/v1/bootstrap", headers=headers)
                self.assertEqual(boot3.json()["cards"][0]["status"], "archived")


class GradingPromptTests(unittest.TestCase):
    def test_verb_form_names_tense_and_person(self) -> None:
        verb = Verb(
            lemma="ansagen", kind="verb", translation="объявлять", example="Er sagt an.",
            pronunciation="",
            conjugation={
                "praesens": ["ich sage an", "du sagst an", "er/es/sie sagt an", "wir sagen an",
                             "ihr sagt an", "Sie sagen an"],
                "perfekt": ["ich habe angesagt", "du hast angesagt", "er/es/sie hat angesagt",
                            "wir haben angesagt", "ihr habt angesagt", "Sie haben angesagt"],
                "praeteritum": ["ich sagte an", "du sagtest an", "er/es/sie sagte an",
                                "wir sagten an", "ihr sagtet an", "Sie sagten an"],
            },
        )

        def prompt(constraints: dict[str, str], expected: str) -> str:
            return grading_prompt(verb, "de", "verb_form", "ansagen", constraints, expected)

        self.assertIn("Präteritum, ich —", prompt({"tense": "Präteritum", "person": "ich"}, "sagte an"))
        # Versions up to 0.2.0 send no tense; ich and er/es/sie share this form.
        self.assertIn("Präteritum, ich / er/es/sie —", prompt({}, "sagte an"))
        self.assertIn("Perfekt, er/es/sie —", prompt({}, "hat angesagt"))
        self.assertNotIn("hat angesagt", prompt({}, "hat angesagt"))
        self.assertEqual(prompt({}, "unbekannt"), "ansagen")
