from __future__ import annotations

import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bot import chat, drill
from bot.keyboards import ArticleCallback
from tests.support import temporary_database
from tests.test_synonyms import button, callback, message
from vocab import scheduler, words
from vocab.exercises import flashcard, grammar
from vocab.models import Noun


class PluralArticleTests(unittest.TestCase):
    def test_die_may_be_left_out_of_a_plural_only(self) -> None:
        plural = {"lemma": "die Räume", "kind": "noun", "plural": True}
        singular = {"lemma": "die Praxis", "kind": "noun", "plural": False}
        for answer in ("Räume", "die Räume", "raeume"):
            self.assertTrue(flashcard.RuDe.check(plural, answer).correct, answer)
        self.assertFalse(flashcard.RuDe.check(plural, "der Räume").correct)
        self.assertFalse(flashcard.RuDe.check(singular, "Praxis").correct)

        word = Noun(lemma="der Raum", kind="noun", translation="комната", example="Der Raum.",
                    pronunciation="x", article="der", singular="Raum", plural_full="die Räume")
        rng = SimpleNamespace(random=lambda: 0.99, choice=lambda values: values[-1],
                              shuffle=lambda values: None)
        _, expected = grammar._noun_task(word, rng)
        self.assertEqual(expected["sub"], "plural")
        self.assertTrue(grammar.check(expected, "Räume").correct)
        self.assertFalse(grammar.check(expected, "Raum").correct)


class ArticleButtonTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        temporary = temporary_database()
        self.database = await temporary.__aenter__()
        self.addAsyncCleanup(temporary.__aexit__, None, None, None)
        self.owner = await words.bootstrap_user(self.database, name="owner", chat_id=1001)
        self.deck = await words.create_deck(self.database, self.owner["id"], "de", "Core")
        self.task = await self.noun_task("der Vertrag", article="der", singular="Vertrag",
                                         plural_full="die Verträge")

    async def noun_task(self, lemma: str, **fields: str) -> dict:
        row, _ = await words.add_word(
            self.database, user_id=self.owner["id"], language="de", deck_id=self.deck["id"],
            word=Noun(lemma=lemma, kind="noun", translation="договор",
                      example="Der Vertrag ist lang.", pronunciation="x", **fields))
        return await scheduler.create_task(
            self.database, self.owner["id"], word_id=row["id"],
            task_type="flashcard_ru_de", session_id=None)

    async def send(self, text: str):
        output = message()
        object.__setattr__(output, "text", text)
        with patch("bot.drill.send_task", AsyncMock()), patch(
            "bot.chat.handle_card_feedback", AsyncMock(return_value=False)
        ):
            await chat.text_answer_or_chat(output, self.database, self.owner, None, None, None)
        return output

    async def status(self) -> str:
        context = await scheduler.task_context(self.database, self.owner["id"], self.task["task_id"])
        return context["status"]

    async def tap(self, article: str):
        output = message()
        object.__setattr__(output, "text", "«Vertrag» — какой артикль?")
        with patch("bot.drill.send_task", AsyncMock()):
            await drill.article_button(
                callback(output), ArticleCallback(task_id=self.task["task_id"], article=article),
                self.database, self.owner)
        return (await scheduler.task_context(
            self.database, self.owner["id"], self.task["task_id"]))["verdict"], output

    async def test_bare_noun_gets_buttons_and_is_not_graded(self) -> None:
        for noun in ("Vertrag", "Tisch"):  # A wrong noun is asked in the same way.
            output = await self.send(noun)
            self.assertIn(f"«{noun}»", output.answer.await_args.args[0])
            markup = output.answer.await_args.kwargs["reply_markup"]
            self.assertLessEqual(len(button(markup, "die").encode()), 64)
        await self.send("der")
        self.assertEqual(await self.status(), "open")

    async def test_right_article_is_correct(self) -> None:
        verdict, output = await self.tap("der")
        self.assertEqual((verdict["quality"], verdict["answer"]), (5, "der Vertrag"))
        output.edit_reply_markup.assert_awaited_once_with(reply_markup=None)

    async def test_wrong_article_is_rejected_and_old_buttons_do_nothing(self) -> None:
        verdict, _ = await self.tap("die")
        self.assertEqual(verdict["quality"], 1)
        again, _ = await self.tap("der")
        self.assertEqual(again["answer"], "die Vertrag")

    async def test_typed_article_is_graded_at_once(self) -> None:
        await self.send("der Vertrag")
        self.assertEqual(await self.status(), "answered")


if __name__ == "__main__":
    unittest.main()
