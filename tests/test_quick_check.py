from __future__ import annotations

import unittest
from typing import Any

from vocab import quick_check


def check(correct: str, answer: str, *, known: tuple[str, ...] = (), **context: Any) -> str | None:
    grade = quick_check.check(
        {"language": "de", "exercise_type": "recall", "expected": {"answer": correct}, **context},
        answer,
        known_words=known,
    )
    return grade.decision if grade else None


class QuickCheckTests(unittest.TestCase):
    def test_one_letter_slips_are_almost_correct(self) -> None:
        for correct, answer in (
            ("einrichten", "eineichten"), ("ähnlich", "Änlich"), ("recycelbar", "Recycelnbar"),
            ("erwärmen", "erwarmen"), ("die Beschädigung", "die Beschädingung"),
            ("schauen auf Akk", "shauen auf akk"), ("neugierig", "nuegierig"),
        ):
            with self.subTest(answer):
                self.assertEqual(check(correct, answer), "partial")

    def test_possible_language_errors_are_left_to_the_grader(self) -> None:
        for correct, answer in (
            ("aufstehen", "Ausstehen"), ("vorhanden", "vorhaben"), ("das Vorurteil", "das verurteil"),
            ("schon", "schön"), ("reiten", "Reinen"), ("steil", "Stall"), ("verschieden", "verscheiden"),
            ("er heiratet", "er heiraten"), ("gute Noten bekommen", "guten Noten bekommen"),
            ("sich gewöhnen an Akk", "sich gewöhnen auf Akk"), ("sich vorstellen", "vorstellen"),
            ("knapp", "Knappe"),
        ):
            with self.subTest(answer):
                self.assertIsNone(check(correct, answer))

    def test_known_word_and_tested_vowel_are_not_typos(self) -> None:
        self.assertEqual(check("vermieten", "vermeten"), "partial")
        self.assertIsNone(check("vermissen", "vermessen", known=("vermessen",)))
        self.assertIsNone(check("die Vorhänge", "die Vorhange", exercise_type="noun_plural"))
        self.assertIsNone(check("hat begonnen", "hat begannen", exercise_type="verb_form"))

    def test_article_and_punctuation(self) -> None:
        card = {"kind": "noun", "plural_full": "die Lehrer"}
        self.assertEqual(check("der Lehrer", "Das Lehrer", card=card), "rejected")
        self.assertEqual(check("der Lehrer", "Lehrer", card=card), "rejected")
        self.assertIsNone(check("der Lehrer", "die Lehrer", card=card))
        self.assertEqual(check("weder … noch …", "Weder .. noch"), "accepted")
        self.assertEqual(check("beeinflussen — Akk", "Beeinflussen akk"), "accepted")

    def test_other_languages_and_practice_are_not_touched(self) -> None:
        self.assertIsNone(check("einrichten", "eineichten", language="en"))
        self.assertIsNone(check("einrichten", "eineichten", objective="free_expression"))


if __name__ == "__main__":
    unittest.main()
