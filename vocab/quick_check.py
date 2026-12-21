"""Instant verdicts for typed answers whose only problem is a mechanical slip.

Everything here must be obvious without judging meaning: different punctuation, one mistyped
letter, or a noun whose article is missing or wrong. Anything that could be another word, form or synonym returns None and
goes to the semantic grader.
"""

from __future__ import annotations

import json
import re
from collections.abc import Collection
from typing import Any

from psycopg import AsyncConnection

from . import db
from .exercises.base import fold_umlauts, normalize
from .grading import AnswerGrade, spelling_correction_note

ARTICLES = {"der", "die", "das"}
RECALL_TYPES = {"flashcard_ru_de", "recall"}
TYPO_TYPES = RECALL_TYPES | {"cloze", "phrase_cloze", "grammar", "noun_plural", "verb_form"}
# These exercises test the form itself, where a wrong vowel (Vorhange/Vorhänge) is the mistake.
FORM_TYPES = {"grammar", "noun_plural", "verb_form"}
VOWELS = set("aeiouyäöü")
MIN_TYPO_LENGTH = 7  # Short words have too many real one-letter neighbours (schon/schön).
# Swapping one prefix for another makes a different word (aufstehen/ausstehen, Vorurteil/verurteilen).
PREFIXES = (
    "ab", "an", "auf", "aus", "be", "bei", "ein", "emp", "ent", "er", "ge", "her", "hin", "mit",
    "nach", "ver", "vor", "weg", "wieder", "zer", "zu",
)
ENDING = 2  # A difference in the last letters may be a wrong inflection, not a typo.


def words_in(text: str) -> set[str]:
    return {token.casefold() for token in re.findall(r"[^\W\d_]+", text)}


def expected_answer(context: dict[str, Any]) -> str:
    expected = context.get("expected") or {}
    return str(expected.get("answer") or expected.get("lemma") or "")


def _slip(written: str, correct: str, *, english: bool = False) -> str | None:
    """Explain a single-letter slip in one word, or return None."""
    if len(correct) < MIN_TYPO_LENGTH or written[:1] != correct[:1]:
        return None
    if any(
        written.startswith(prefix) and not correct.startswith(prefix) for prefix in PREFIXES
    ) and any(correct.startswith(prefix) for prefix in PREFIXES):
        return None
    start = 0
    while start < min(len(written), len(correct)) and written[start] == correct[start]:
        start += 1
    a, b = written[start:], correct[start:]
    if len(correct) - start <= ENDING:
        return None
    if len(a) == len(b):
        if a[1:] == b[1:]:
            if english:
                return f"Correction: “{a[0]}” → “{b[0]}”."
            return f"Исправление: «{a[0]}» → «{b[0]}»."
        # ie/ei is a different sound and often a different word or tense.
        if a[:2] == b[1::-1] and a[2:] == b[2:] and set(a[:2]) != {"i", "e"}:
            if english:
                return f"Two letters are swapped: write “{b[:2]}”, not “{a[:2]}”."
            return f"Переставлены буквы: нужно «{b[:2]}», а не «{a[:2]}»."
    elif len(a) + 1 == len(b) and a == b[1:]:
        if english:
            return f"The letter “{b[0]}” is missing."
        return f"Пропущена буква «{b[0]}»."
    elif len(a) == len(b) + 1 and a[1:] == b:
        if english:
            return f"There is an extra letter “{a[0]}”."
        return f"Лишняя буква «{a[0]}»."
    return None


def _letters(text: str) -> list[str]:
    return re.findall(r"[^\W_]+", fold_umlauts(normalize(text)))


def _typo(
    answer: str,
    correct: str,
    known_words: Collection[str],
    *,
    form_tested: bool,
    english: bool,
) -> AnswerGrade | None:
    written, target = normalize(answer).split(), normalize(correct).split()
    if len(written) != len(target):
        return None
    differing = [
        index
        for index, (a, b) in enumerate(zip(written, target))
        if fold_umlauts(a) != fold_umlauts(b)
    ]
    if len(differing) != 1:
        return None
    index = differing[0]
    if written[index] in known_words:
        return None  # A real word the learner studies: probably confusion, not a typo.
    if form_tested and [c for c in written[index] if c in VOWELS] != [
        c for c in target[index] if c in VOWELS
    ]:
        return None
    slip = _slip(written[index], target[index], english=english)
    if slip is None:
        return None
    return AnswerGrade(
        decision="partial",
        feedback_ru=spelling_correction_note(
            normalize(answer), normalize(correct), english=english
        )
        or slip,
        target_reproduced=True,
        corrected_answer=correct,
    )


def _article(
    answer: str, correct: str, card: dict[str, Any], *, english: bool
) -> AnswerGrade | None:
    target = normalize(correct).split()
    written = normalize(answer).split()
    if card.get("kind") != "noun" or len(target) != 2 or target[0] not in ARTICLES:
        return None
    article, noun = target
    if fold_umlauts(written[-1]) != fold_umlauts(noun):
        return None
    if len(written) == 1:
        feedback = (
            f"The word is right, but it needs its article: {correct}."
            if english
            else f"Слово верное, но нужен артикль: {correct}."
        )
    elif len(written) == 2 and written[0] in ARTICLES and written[0] != article:
        if normalize(str(card.get("plural_full") or "")) == " ".join(written):
            return None  # A correct plural of the same noun.
        feedback = (
            f"The word is right, but the article is different: {correct}."
            if english
            else f"Слово верное, но артикль другой: {correct}."
        )
    else:
        return None
    return AnswerGrade(decision="rejected", feedback_ru=feedback, target_reproduced=True)


async def known_words(conn: AsyncConnection[dict[str, Any]], user_id: int) -> set[str]:
    """Every word form on the learner's cards."""
    rows = await db.fetch_all(conn, "SELECT card FROM words WHERE user_id = %s", (user_id,))
    known: set[str] = set()
    for row in rows:
        card = row["card"]
        known |= words_in(
            json.dumps(
                [card.get(key) for key in ("lemma", "plural_full", "conjugation", "example")],
                ensure_ascii=False,
            )
        )
    return known


def check(
    context: dict[str, Any],
    answer: str,
    *,
    known_words: Collection[str] = (),
    english: bool = False,
) -> AnswerGrade | None:
    """Grade a mechanical slip, or return None when meaning has to be judged."""
    exercise_type = context.get("exercise_type")
    correct = expected_answer(context)
    if (
        context.get("language") != "de"
        or exercise_type not in TYPO_TYPES
        or (context.get("objective") or "recall") != "recall"
        or not correct
        or not normalize(answer)
    ):
        return None
    if _letters(answer) == _letters(correct):
        return AnswerGrade(
            decision="accepted",
            feedback_ru=(
                "Only the punctuation differs."
                if english
                else "Отличаются только знаки препинания."
            ),
            target_reproduced=True,
        )
    if exercise_type in RECALL_TYPES:
        grade = _article(answer, correct, context.get("card") or {}, english=english)
        if grade:
            return grade
    return _typo(
        answer, correct, known_words, form_tested=exercise_type in FORM_TYPES, english=english
    )
