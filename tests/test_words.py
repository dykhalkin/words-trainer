from __future__ import annotations

import random
import unittest

from pydantic import ValidationError

from tests.support import temporary_database
from vocab import db, scheduler, words
from vocab.exercises import choice, grammar
from vocab.languages import ExerciseContext, language_spec
from vocab.models import PERSONS, TENSES, Phrase, Verb, Word


def simple_word(lemma: str, translation: str) -> Word:
    return Word(
        lemma=lemma,
        kind="other",
        translation=translation,
        example=f"Beispiel mit {lemma}.",
        pronunciation=lemma,
        source_file="test.csv",
    )


class WordLifecycleTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.context = temporary_database()
        self.database = await self.context.__aenter__()
        self.owner = await words.bootstrap_user(
            self.database, name="owner", chat_id=1001
        )
        self.spouse = await words.bootstrap_user(
            self.database, name="spouse", chat_id=1002
        )
        self.deck = await words.create_deck(self.database, self.owner["id"], "de", "A2")

    async def asyncTearDown(self) -> None:
        await self.context.__aexit__(None, None, None)

    async def test_agent_card_validation_and_persistent_staging(self) -> None:
        incomplete = {
            "lemma": "gehen",
            "kind": "verb",
            "translation": "идти",
            "example": "Ich gehe.",
            "pronunciation": "ge-en",
            "conjugation": {"praesens": ["ich gehe"]},
        }
        with self.assertRaisesRegex(Exception, "Präsens|tenses|six"):
            words.validate_card("de", incomplete)

        card = {
            "lemma": "die Praxis",
            "kind": "noun",
            "translation": "врачебный кабинет",
            "example": "Die Praxis ist heute geöffnet.",
            "pronunciation": "prak-sis",
            "article": "die",
            "singular": "Praxis",
            "plural_full": "die Praxen",
        }
        staged = await words.stage_cards(
            self.database,
            user_id=self.owner["id"],
            deck_id=self.deck["id"],
            cards=[card],
        )
        committed = await words.commit_pending(
            self.database, self.owner["id"], staged["pending_id"]
        )
        self.assertEqual(committed["inserted"], 1)
        stored = await words.get_word(self.database, self.owner["id"], "Praxis")
        self.assertEqual(stored.translation, "врачебный кабинет")

    async def test_bootstrap_does_not_create_general(self) -> None:
        self.assertEqual(await words.list_decks(self.database, self.spouse["id"]), [])

    async def test_language_normalization_preserves_meaningful_german_spelling(self) -> None:
        first, collision = await words.add_word(
            self.database,
            user_id=self.owner["id"],
            language="de",
            deck_id=self.deck["id"],
            word=simple_word("Maße", "размеры"),
        )
        duplicate, collision2 = await words.add_word(
            self.database,
            user_id=self.owner["id"],
            language="de",
            deck_id=self.deck["id"],
            word=simple_word("  MAẞE ", "размеры"),
        )
        distinct, collision3 = await words.add_word(
            self.database,
            user_id=self.owner["id"],
            language="de",
            deck_id=self.deck["id"],
            word=simple_word("Masse", "масса"),
        )
        self.assertFalse(collision)
        self.assertTrue(collision2)
        self.assertEqual(first["id"], duplicate["id"])
        self.assertFalse(collision3)
        self.assertNotEqual(first["id"], distinct["id"])

    async def test_language_names_are_stored_as_two_letter_codes(self) -> None:
        deck = await words.create_deck(
            self.database, self.owner["id"], "German", "Canonical German"
        )
        self.assertEqual(deck["language"], "de")
        with self.assertRaisesRegex(ValueError, "two-letter code"):
            await words.create_deck(
                self.database, self.owner["id"], "not-a-language", "Invalid"
            )

    async def test_phrase_cards_are_language_independent_and_use_phrase_exercises(self) -> None:
        french = await words.create_deck(
            self.database, self.owner["id"], "fr", "French phrases"
        )
        staged = await words.stage_cards(
            self.database,
            user_id=self.owner["id"],
            deck_id=french["id"],
            cards=[
                {
                    "lemma": "prendre une décision",
                    "kind": "phrase",
                    "phrase_type": "collocation",
                    "translation": "принять решение",
                    "example": "Je dois prendre une décision.",
                    "pronunciation": "прандр юн десизьон",
                }
            ],
        )
        committed = await words.commit_pending(
            self.database, self.owner["id"], staged["pending_id"]
        )
        stored = await words.get_word(
            self.database, self.owner["id"], committed["word_ids"][0]
        )
        self.assertIsInstance(stored, Phrase)
        self.assertEqual(stored.phrase_type, "collocation")
        self.assertIn("phrase_cloze", language_spec("fr").exercise_types)
        self.assertIn("phrase_context", language_spec("fr").exercise_types)

        async with self.database.connection() as conn:
            await conn.execute(
                """INSERT INTO progress(word_id, reps, interval_days, due_at)
                   VALUES (%s, 3, 8, now())""",
                (stored.db_id,),
            )
        task = await scheduler.create_task(
            self.database, self.owner["id"], word_id=stored.db_id
        )
        self.assertEqual(task["type"], "phrase_cloze")
        self.assertEqual(task["answer_language"], "fr")
        context_task = await scheduler.create_task(
            self.database,
            self.owner["id"],
            word_id=stored.db_id,
            task_type="phrase_context",
        )
        self.assertEqual(context_task["type"], "phrase_context")
        self.assertIn("полное предложение", context_task["prompt"])

        with self.assertRaisesRegex(ValueError, "ellipsis"):
            words.validate_card(
                "fr",
                {
                    "lemma": "cela dépend de la météo",
                    "kind": "phrase",
                    "phrase_type": "frame",
                    "translation": "это зависит от погоды",
                    "example": "Cela dépend de la météo.",
                    "pronunciation": "села депан",
                },
            )

    async def test_delete_deck_requires_an_empty_deck(self) -> None:
        inserted, _ = await words.add_word(
            self.database,
            user_id=self.owner["id"],
            language="de",
            deck_id=self.deck["id"],
            word=simple_word("bleiben", "оставаться"),
        )
        with self.assertRaisesRegex(ValueError, "not empty"):
            await words.delete_deck(self.database, self.owner["id"], self.deck["id"])
        stored = await words.get_word(self.database, self.owner["id"], inserted["id"])
        self.assertEqual(stored.deck_id, self.deck["id"])
        empty = await words.create_deck(self.database, self.owner["id"], "de", "Empty")
        result = await words.delete_deck(self.database, self.owner["id"], empty["id"])
        self.assertEqual(result, {"deleted_deck_id": empty["id"]})

    async def test_staging_requires_an_existing_owned_non_archive_deck(self) -> None:
        card = {
            "lemma": "heute",
            "kind": "other",
            "translation": "сегодня",
            "example": "Heute lerne ich Deutsch.",
            "pronunciation": "хойте",
        }
        with self.assertRaisesRegex(ValueError, "existing learner-owned"):
            await words.stage_cards(
                self.database, user_id=self.owner["id"], deck_id=999999, cards=[card]
            )
        spouse_deck = await words.create_deck(
            self.database, self.spouse["id"], "de", "Private staging"
        )
        with self.assertRaisesRegex(ValueError, "existing learner-owned"):
            await words.stage_cards(
                self.database,
                user_id=self.owner["id"],
                deck_id=spouse_deck["id"],
                cards=[card],
            )
        archive = await words.ensure_archive_deck(
            self.database, self.owner["id"], "de"
        )
        with self.assertRaisesRegex(ValueError, "existing learner-owned"):
            await words.stage_cards(
                self.database,
                user_id=self.owner["id"],
                deck_id=archive["id"],
                cards=[card],
            )

    async def test_generator_candidates_are_user_and_language_scoped(self) -> None:
        translations = ["один", "два", "три", "четыре"]
        owner_words = []
        for index, translation in enumerate(translations):
            row, _ = await words.add_word(
                self.database,
                user_id=self.owner["id"],
                language="de",
                deck_id=self.deck["id"],
                word=simple_word(f"wort{index}", translation),
            )
            owner_words.append(row)

        spouse_deck = await words.create_deck(
            self.database, self.spouse["id"], "de", "Private"
        )
        await words.add_word(
            self.database,
            user_id=self.spouse["id"],
            language="de",
            deck_id=spouse_deck["id"],
            word=simple_word("geheim", "СЕКРЕТ-СУПРУГИ"),
        )
        french = await words.create_deck(self.database, self.owner["id"], "fr", "French")
        await words.add_word(
            self.database,
            user_id=self.owner["id"],
            language="fr",
            deck_id=french["id"],
            word=simple_word("secret", "СЕКРЕТ-ФРАНЦУЗСКИЙ"),
        )

        async with self.database.connection() as conn:
            row = await db.fetch_one(conn, "SELECT * FROM words WHERE id = %s", (owner_words[0]["id"],))
            target = db.word_from_row(row)
            payload, _ = await choice.generate(
                target,
                conn,
                random.Random(1),
                ExerciseContext(self.owner["id"], "de"),
            )
        self.assertEqual(set(payload["options"]), set(translations))
        self.assertNotIn("СЕКРЕТ-СУПРУГИ", payload["options"])
        self.assertNotIn("СЕКРЕТ-ФРАНЦУЗСКИЙ", payload["options"])
        self.assertNotIn("grammar", language_spec("fr").exercise_types)

    async def test_partial_verb_generator_returns_none(self) -> None:
        partial = Verb(
            lemma="gehen",
            kind="verb",
            translation="идти",
            example="Ich gehe.",
            pronunciation="ge-en",
            conjugation={"praesens": ["ich gehe"]},
        )
        async with self.database.connection() as conn:
            generated = await grammar.generate(
                partial,
                conn,
                random.Random(1),
                ExerciseContext(self.owner["id"], "de"),
            )
        self.assertIsNone(generated)


if __name__ == "__main__":
    unittest.main()
