"""Multiple choice: pick the translation of a German word (easiest, stage 0)."""

from __future__ import annotations

import random
from typing import Any

from psycopg import AsyncConnection

from .. import choices
from ..languages import ExerciseContext
from ..models import Word
from .base import CheckResult, GeneratedExercise, display_lemma


async def generate(
    word: Word,
    conn: AsyncConnection[dict[str, Any]],
    rng: random.Random,
    context: ExerciseContext,
):
    prepared = await choices.load_for(conn, context.language, word)
    if prepared.meanings:
        wrong = {item.text: f"«{item.text}» — {item.word}" for item in prepared.meanings}
    else:
        similar = await choices.similar_options(
            conn, word, rng, user_id=context.user_id, language=context.language,
            option=lambda item: item.translation,
        )
        wrong = dict.fromkeys(similar, "")
    options = [*wrong, word.translation]
    rng.shuffle(options)
    correct_idx = options.index(word.translation)
    payload = {
        "prompt": f"Что означает «{display_lemma(word)}»?",
        "options": options,
    }
    expected = {
        "correct_index": correct_idx,
        "correct_text": word.translation,
        "options": options,
        "notes": wrong,
    }
    if prepared.meanings:  # Checked beforehand: none of these is a second right answer.
        return GeneratedExercise(
            payload, expected, "choice", None, "deterministic", objective="recognition"
        )
    return GeneratedExercise(
        payload, expected, "choice", "ru", "tutor_on_mismatch", objective="recognition"
    )


def check(expected: dict, answer: str) -> CheckResult:
    answer = answer.strip()
    correct_idx = expected["correct_index"]
    correct_text = expected["correct_text"]
    if answer.isdigit():
        chosen = int(answer) - 1
        ok = chosen == correct_idx
    else:
        ok = answer.casefold().strip() == correct_text.casefold().strip()
    note = "" if ok else (expected.get("notes") or {}).get(answer, "")
    return CheckResult(correct=ok, quality=4 if ok else 1, expected=correct_text, note=note)
