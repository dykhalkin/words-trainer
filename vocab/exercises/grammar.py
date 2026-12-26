"""Grammar drills (stage 3): noun articles & plural, verb conjugation, verb rection."""

from __future__ import annotations

import random
from typing import Any

from psycopg import AsyncConnection

from .. import db
from ..languages import ExerciseContext
from ..models import PERSONS, Noun, Verb, VerbPrep, Word, normalize_preposition
from .base import (
    CheckResult,
    GeneratedExercise,
    check_text,
    display_case,
    display_lemma,
    display_rection,
    plural_variants,
    verb_prep_answer_variants,
)

# With these the case alone changes the meaning, so the other case is the real trap.
TWO_WAY_PREPOSITIONS = {"an", "auf", "in", "über", "unter", "vor", "hinter", "neben", "zwischen"}
TENSE_NAMES = {"praesens": "Präsens", "perfekt": "Perfekt", "praeteritum": "Präteritum"}


async def generate(
    word: Word,
    conn: AsyncConnection[dict[str, Any]],
    rng: random.Random,
    context: ExerciseContext,
):
    produced = None
    if isinstance(word, Noun):
        produced = _noun_task(word, rng)
    elif isinstance(word, Verb):
        produced = _verb_task(word, rng)
    elif isinstance(word, VerbPrep):
        produced = await _prep_task(word, conn, rng, context)
    if produced is None:
        return None
    payload, expected = produced
    if payload.get("options"):
        return GeneratedExercise(
            payload, expected, "choice", None, "deterministic", objective="recognition"
        )
    return GeneratedExercise(
        payload, expected, "free_text", context.language, "tutor_on_mismatch"
    )


def _noun_task(word: Noun, rng: random.Random):
    if word.recall_number == "plural":
        return None  # Singular article drills do not assess a plural recall target.
    visible_word = display_lemma(word)
    singular = visible_word.split(" ", 1)[1]
    subtypes = ["article"] + (["plural"] if word.plural_full else [])
    subtype = rng.choice(subtypes)
    if subtype == "article":
        options = [f"{article} {singular}" for article in ("der", "die", "das")]
        payload = {
            "prompt": f"Выбери правильную полную форму: «{word.translation}».",
            "options": options,
        }
        expected = {
            "sub": "article",
            "answer": visible_word,
            "accepted": [visible_word],
            "options": options,
        }
    else:
        payload = {
            "prompt": f"Wie lautet der Plural von «{visible_word}» ({word.translation})?",
        }
        expected = {
            "sub": "plural",
            "answer": word.plural_full,
            "accepted": plural_variants(word.plural_full),
        }
    return payload, expected


def _verb_task(word: Verb, rng: random.Random):
    if set(word.conjugation) != set(TENSE_NAMES):
        return None
    if any(len(word.conjugation.get(tense, [])) != len(PERSONS) for tense in TENSE_NAMES):
        return None
    tense = rng.choice(list(word.conjugation))
    person_idx = rng.randrange(len(PERSONS))
    form = word.form(tense, person_idx)
    if not form:
        return None
    full_cell = word.conjugation[tense][person_idx]
    payload = {
        "prompt": (
            f"«{display_lemma(word)}» ({word.sense or word.translation}): "
            f"{TENSE_NAMES.get(tense, tense)}, {PERSONS[person_idx]} — ?"
        ),
    }
    expected = {"sub": "conjugation", "answer": full_cell, "accepted": [form, full_cell]}
    return payload, expected


async def _prep_task(
    word: VerbPrep,
    conn: AsyncConnection[dict[str, Any]],
    rng: random.Random,
    context: ExerciseContext,
):
    word_id = getattr(word, "db_id", 0)
    others = await db.sample_words(
        conn,
        user_id=context.user_id,
        language=context.language,
        kind="verb_prep",
        exclude_id=word_id,
        limit=12,
    )
    answer = display_rection(word.preposition, word.case)
    pool = {
        display_rection(w.preposition, w.case)
        for w in others
        if isinstance(w, VerbPrep)
    } - {answer}
    options = [answer]
    other_case = {"Akk": "Dat", "Dat": "Akk"}.get(display_case(word.case))
    if normalize_preposition(word.preposition).casefold() in TWO_WAY_PREPOSITIONS and other_case:
        options.append(display_rection(word.preposition, other_case))
        pool.discard(options[-1])
    options += rng.sample(sorted(pool), k=min(4 - len(options), len(pool)))
    rng.shuffle(options)
    payload = {
        "prompt": f"«{word.verb}» ({word.translation}): " + ("какой предлог и падеж?" if normalize_preposition(word.preposition) else "какой падеж дополнения? Предлог не нужен."),
        "options": options,
    }
    expected = {
        "sub": "rection",
        "answer": answer,
        "accepted": verb_prep_answer_variants(
            word.verb, word.preposition, word.case, include_verb=False
        )
        + verb_prep_answer_variants(
            word.verb, word.preposition, word.case, include_verb=True
        ),
        "options": options,
    }
    return payload, expected


def check(expected: dict, answer: str) -> CheckResult:
    answer = answer.strip()
    options = expected.get("options")
    if answer.isdigit() and options and 1 <= int(answer) <= len(options):
        answer = options[int(answer) - 1]
    exact_quality = 4 if expected["sub"] in ("article", "rection") else 5
    return check_text(
        answer, expected["accepted"], expected["answer"],
        exact_quality=exact_quality, allow_typo=False,
    )
