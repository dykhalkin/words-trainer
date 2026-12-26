from __future__ import annotations

import json
import random
import tempfile
import unittest
import unittest.mock
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

from api.serializers import serialize_card
from bot.choices import ChoiceService, Codex, CodexFailed, run_choice_cycle
from tests.support import temporary_database
from vocab import choices, db, issues, scheduler, words
from vocab.exercises import GENERATORS, ExerciseContext
from vocab.exercises import grammar
from vocab.models import VerbPrep, Word

GAP = {
    "sentence": "Seit die Nachfrage nachlässt, ___ die Preise.", "answer": "sinken", "why": "No object.",
    "wrong": [{"text": text, "why": f"{text} needs an object."} for text in ("senken", "versenken", "ermäßigen")],
}
MEANINGS = [
    {"text": "опускать", "word": "senken"}, {"text": "петь", "word": "singen"},
    {"text": "вонять", "word": "stinken"},
]
SET = choices.ChoiceSet.model_validate({"gaps": [GAP], "meanings": MEANINGS})


def word(lemma: str = "sinken", translation: str = "опускаться; тонуть", kind: str = "other") -> Word:
    return Word(lemma, kind, translation, f"Beispiel mit {lemma}.", "x")


NIGHT = datetime(2026, 12, 27, 2, 0).astimezone()


def respond_with(written: dict[str, Any], accept: Any, seen: list[Any]) -> Any:
    """A fake Codex: it writes `written` for every card and accepts options by `accept`."""
    async def ask(prompt: str, _output: Any) -> dict[str, Any]:
        content = json.loads(prompt[prompt.index("open no files.") + len("open no files."):])
        seen.append(content)
        if "card" in content[0]:
            return {"items": [{"card": item["card"], "choices": written} for item in content]}
        return {"verdicts": [
            {"question": item["question"], "reasoning": "x", "acceptable": [
                int(number) for number, text in item["options"].items() if accept(text)]}
            for item in content]}
    return ask


class ChoiceTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.context = temporary_database()
        self.database = await self.context.__aenter__()
        self.addAsyncCleanup(self.context.__aexit__, None, None, None)
        await words.bootstrap_user(self.database, name="A", chat_id=1)
        deck = await words.create_deck(self.database, 1, "de", "Deutsch")
        self.deck_id = deck["id"]

    async def add(self, *items: Word) -> list[int]:
        return [
            (await words.add_word(
                self.database, user_id=1, language="de", deck_id=self.deck_id, word=item))[0]["id"]
            for item in items
        ]

    async def progress(self, word_id: int, reps: int, interval: float) -> None:
        async with self.database.connection() as conn:
            await conn.execute(
                """INSERT INTO progress(word_id, reps, lapses, ease, interval_days, due_at)
                   VALUES (%s, %s, 0, 2.5, %s, now() - interval '1 hour')""", (word_id, reps, interval))

    async def test_wrong_choice_is_graded_at_once_and_explained(self) -> None:
        [word_id] = await self.add(word())
        await choices.save(self.database, choices.card_key("de", word()), SET)
        await self.progress(word_id, 0, 0)
        task = await scheduler.create_task(self.database, 1, random.Random(1))
        self.assertEqual(task["type"], "gap_choice")
        self.assertEqual(sorted(task["options"]), ["ermäßigen", "senken", "sinken", "versenken"])
        self.assertNotIn("опускаться", task["prompt"])
        verdict = await scheduler.submit_answer(
            self.database, 1, task["task_id"], str(task["options"].index("senken") + 1))
        self.assertFalse(verdict["correct"])
        self.assertEqual((verdict["expected"], verdict["note"]), ("sinken", "senken needs an object."))

    async def test_new_card_asks_for_the_meaning_with_prepared_options(self) -> None:
        await self.add(word())
        await choices.save(self.database, choices.card_key("de", word()), SET)
        task = await scheduler.create_task(self.database, 1, random.Random(1))
        self.assertEqual(task["type"], "choice")
        self.assertEqual(set(task["options"]), {"опускаться; тонуть", "опускать", "петь", "вонять"})
        verdict = await scheduler.submit_answer(self.database, 1, task["task_id"], "петь")
        self.assertFalse(verdict["correct"])
        self.assertEqual(verdict["note"], "«петь» — singen")

    async def test_quick_session_alternates_meaning_and_sentence(self) -> None:
        await self.add(word())
        await choices.save(self.database, choices.card_key("de", word()), SET)
        session = await scheduler.start_session(self.database, 1, kind="quick")
        types = []
        for _ in range(3):
            task = await scheduler.create_task(
                self.database, 1, random.Random(1), session_id=session["id"])
            types.append(task["type"])
            await scheduler.submit_answer(self.database, 1, task["task_id"], "1")
        self.assertEqual(types, ["choice", "gap_choice", "choice"])

    async def test_mastered_cards_get_it_sometimes(self) -> None:
        types = {
            scheduler._stage_task_types(word(), 3, random.Random(seed))[0] for seed in range(30)}
        self.assertEqual(types, {"gap_choice", "cloze"})

    async def test_without_a_set_options_look_alike_and_never_share_the_meaning(self) -> None:
        await self.add(
            word("bearbeiten", "обрабатывать"), word("verarbeiten", "перерабатывать"),
            word("erarbeiten", "вырабатывать"), word("abarbeiten", "отрабатывать"),
            word("editieren", "редактировать; обрабатывать"), word("Apfel", "яблоко"),
            word("Haus", "дом"), word("Buch", "книга"), word("schnell", "быстрый"),
            word("umarbeiten", "переделывать"), word("ausarbeiten", "прорабатывать"),
            word("mitarbeiten", "сотрудничать"),
        )
        async with self.database.connection() as conn:
            row = await db.fetch_one(conn, "SELECT * FROM words WHERE lemma = 'bearbeiten'")
            for seed in range(8):
                task = await GENERATORS["choice_ru_de"].generate(
                    db.word_from_row(row), conn, random.Random(seed), ExerciseContext(1, "de"))
                self.assertEqual(len(set(task.payload["options"])), 4)
                self.assertTrue(all(o.endswith("arbeiten") for o in task.payload["options"]))
                self.assertEqual(task.grading_policy, "tutor_on_mismatch")

    async def test_government_offers_the_other_case(self) -> None:
        denken = VerbPrep("denken an + Akk", "verb_prep", "думать", "Ich denke an dich.", "x",
                          verb="denken", preposition="an", case="Akk")
        async with self.database.connection() as conn:
            payload, _ = await grammar._prep_task(denken, conn, random.Random(1), ExerciseContext(1, "de"))
        self.assertEqual(set(payload["options"]), {"an Akk", "an Dat"})

    async def test_only_questions_with_one_right_answer_are_kept(self) -> None:
        await self.add(word())
        ambiguous = {**GAP, "sentence": "Wir ___ hier alles sofort."}
        broken = {**GAP, "sentence": "Kein Platz im Satz."}
        seen: list[Any] = []

        def accept(text: str) -> bool:
            return text in {"sinken", "опускаться; тонуть", "опускать"}

        service = ChoiceService(None, ask=respond_with(
            {"gaps": [GAP, broken], "meanings": MEANINGS}, accept, seen))
        self.assertEqual(await run_choice_cycle(service, self.database, now=NIGHT), 1)
        self.assertNotIn("answer", json.dumps(seen[1]))
        self.assertEqual(len(seen[1]), 2)  # the malformed question is not even checked
        async with self.database.connection() as conn:
            stored = await choices.load_for(conn, "de", word())
            self.assertIsNone(await db.fetch_one(conn, "SELECT * FROM llm_usage"))
        self.assertEqual((len(stored.gaps), stored.meanings), (1, []))
        self.assertEqual(await run_choice_cycle(service, self.database, now=NIGHT), 0)

        await self.add(word("senken", "понижать"))
        refuses = ChoiceService(None, ask=respond_with(
            {"gaps": [ambiguous], "meanings": []}, lambda _: True, seen))
        self.assertEqual(
            [await run_choice_cycle(refuses, self.database, now=NIGHT) for _ in range(3)], [1, 1, 0])

    async def test_preparation_runs_at_night_within_its_limit_and_pauses_on_failure(self) -> None:
        await self.add(*(word(f"wort{i}", f"слово{i}") for i in range(12)))
        seen: list[Any] = []
        service = ChoiceService(None, ask=respond_with(
            {"gaps": [GAP], "meanings": []}, lambda text: text == "sinken", seen))
        noon = NIGHT.replace(hour=12)
        self.assertEqual(await run_choice_cycle(service, self.database, now=noon), 0)
        self.assertEqual(await run_choice_cycle(ChoiceService(None), self.database, now=NIGHT), 0)
        self.assertEqual(seen, [])
        with unittest.mock.patch("bot.choices.CARDS_PER_NIGHT", 11):
            done = [await run_choice_cycle(service, self.database, now=NIGHT) for _ in range(3)]
        self.assertEqual(done, [10, 1, 0])
        self.assertEqual(len(seen), 4)

        # The real runner with a program that fails, as after an expired sign-in.
        broken = ChoiceService("/usr/bin/false")
        with self.assertRaises(CodexFailed):
            await run_choice_cycle(broken, self.database, now=NIGHT)
        later = NIGHT + timedelta(hours=1)
        self.assertEqual(await run_choice_cycle(broken, self.database, now=later), 0)
        with self.assertRaises(CodexFailed):
            await run_choice_cycle(broken, self.database, now=NIGHT + timedelta(days=1))
        self.assertEqual(len(await choices.pending(self.database, 1, 20)), 1)

    async def test_codex_gets_no_secrets_and_one_bad_card_does_not_cost_the_others(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            program = Path(folder, "codex")
            program.write_text(
                "#!/bin/sh\ncat > /dev/null\n"
                'while [ "$1" != "--output-last-message" ]; do shift; done\n'
                'printf \'{"secret": "%s"}\' "$TELEGRAM_BOT_TOKEN" > "$2"\n')
            program.chmod(0o755)
            with unittest.mock.patch.dict("os.environ", {"TELEGRAM_BOT_TOKEN": "private"}):
                self.assertEqual(await Codex(str(program))("x", choices.ChoiceSet), {"secret": ""})

        async def ask(prompt: str, output: Any) -> dict[str, Any]:
            if output.__name__ == "_Items":
                return {"items": [
                    {"card": 0, "choices": {"gaps": [{"sentence": "x"}], "meanings": []}},
                    {"card": 1, "choices": {"gaps": [GAP], "meanings": []}}, {"card": 9}]}
            [question] = json.loads(prompt[prompt.index("open no files.") + 14:])
            right = next(int(n) for n, text in question["options"].items() if text == "sinken")
            return {"verdicts": [{"question": 1, "reasoning": "x", "acceptable": [right]}]}

        first, second = await ChoiceService(None, ask=ask).prepare("de", [word("a"), word()])
        self.assertEqual((first.gaps, len(second.gaps)), ([], 1))

    async def test_app_receives_the_set_until_the_card_changes(self) -> None:
        await self.add(word())
        await choices.save(self.database, choices.card_key("de", word()), SET)
        async with self.database.connection() as conn:
            row = await db.fetch_one(conn, "SELECT * FROM words")
            key = choices.card_key("de", db.word_from_row(row))
            prepared = await choices.load(conn, [key])
        card = serialize_card(row, now=datetime.now(timezone.utc), prepared=prepared)
        self.assertEqual(card["choices"]["gaps"][0]["answer"], "sinken")
        edited = {**row, "card": {**row["card"], "translation": "тонуть"}}
        self.assertIsNone(serialize_card(edited, now=datetime.now(timezone.utc), prepared=prepared)["choices"])

    async def test_reported_question_is_replaced(self) -> None:
        [word_id] = await self.add(word())
        await choices.save(self.database, choices.card_key("de", word()), SET)
        await self.progress(word_id, 0, 0)
        task = await scheduler.create_task(self.database, 1, random.Random(1))
        await scheduler.submit_answer(self.database, 1, task["task_id"], "1")
        await issues.report(self.database, 1, task["task_id"], "exercise")
        self.assertEqual(len(await choices.pending(self.database, 1, 10)), 1)


if __name__ == "__main__":
    unittest.main()
