"""Next-word choice: a sentence whose gap four plausible options compete for, and one fits."""

from __future__ import annotations

import random
from typing import Any

from psycopg import AsyncConnection

from .. import choices
from ..languages import ExerciseContext
from ..models import Word
from .base import CheckResult, GeneratedExercise, same


async def generate(
    word: Word,
    conn: AsyncConnection[dict[str, Any]],
    rng: random.Random,
    context: ExerciseContext,
):
    prepared = await choices.load_for(conn, context.language, word)
    if not prepared.gaps:
        return None
    gap = rng.choice(prepared.gaps)
    options = [gap.answer, *(item.text for item in gap.wrong)]
    rng.shuffle(options)
    payload = {
        "prompt": "Что подходит в предложение?\n\n" + gap.sentence.replace(choices.GAP, "____"),
        "options": options,
    }
    expected = {
        "answer": gap.answer,
        "options": options,
        "notes": {gap.answer: gap.why, **{item.text: item.why for item in gap.wrong}},
    }
    return GeneratedExercise(
        payload, expected, "choice", None, "deterministic", objective="recognition"
    )


def check(expected: dict, answer: str) -> CheckResult:
    correct = same(answer, expected["answer"])
    note = expected["notes"].get(answer.strip(), "")
    return CheckResult(correct, 4 if correct else 1, expected["answer"], note)
