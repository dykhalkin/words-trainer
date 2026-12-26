"""Multiple choice: pick the studied-language word for a Russian translation."""

from __future__ import annotations

import random
from typing import Any

from psycopg import AsyncConnection

from .. import choices
from ..languages import ExerciseContext, language_spec
from ..models import Word
from .base import CheckResult, GeneratedExercise, display_lemma


async def generate(
    word: Word,
    conn: AsyncConnection[dict[str, Any]],
    rng: random.Random,
    context: ExerciseContext,
):
    distractors = await choices.similar_options(
        conn, word, rng, user_id=context.user_id, language=context.language, option=display_lemma
    )
    visible_word = display_lemma(word)
    options = [*distractors, visible_word]
    rng.shuffle(options)
    correct_idx = options.index(visible_word)
    prompt_name = language_spec(context.language).prompt_name_ru
    payload = {
        "prompt": f"Как {prompt_name} «{word.translation}»?",
        "options": options,
    }
    expected = {
        "correct_index": correct_idx,
        "correct_text": visible_word,
        "options": options,
    }
    return GeneratedExercise(
        payload,
        expected,
        "choice",
        context.language,
        "tutor_on_mismatch",
        objective="recognition",
    )


def check(expected: dict, answer: str) -> CheckResult:
    answer = answer.strip()
    correct_idx = expected["correct_index"]
    correct_text = expected["correct_text"]
    if answer.isdigit():
        chosen = int(answer) - 1
        correct = chosen == correct_idx
    else:
        correct = answer.casefold().strip() == correct_text.casefold().strip()
    return CheckResult(
        correct=correct,
        quality=4 if correct else 1,
        expected=correct_text,
    )
