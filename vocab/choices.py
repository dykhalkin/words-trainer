"""Prepared multiple-choice material: sentences and wrong options that are hard to tell apart."""

from __future__ import annotations

import difflib
import hashlib
import json
import random
import re
from collections.abc import Callable
from typing import Any

from psycopg import AsyncConnection
from psycopg.types.json import Jsonb
from pydantic import BaseModel, ConfigDict, Field

from . import db
from .exercises.base import normalize
from .models import Word

GAP = "___"
MAX_ATTEMPTS = 2
KEY_FIELDS = (
    "lemma", "kind", "translation", "recall_form", "sense", "usage_context", "government",
    "article", "singular", "plural_full", "recall_number", "verb", "preposition", "case",
)


class _Part(BaseModel):
    model_config = ConfigDict(extra="forbid")


class WrongOption(_Part):
    text: str = Field(min_length=1, max_length=80)
    why: str = Field(min_length=3, max_length=300)


class Gap(_Part):
    sentence: str = Field(min_length=10, max_length=300)
    answer: str = Field(min_length=1, max_length=80)
    why: str = Field(min_length=3, max_length=300)
    wrong: list[WrongOption]


class WrongMeaning(_Part):
    text: str = Field(min_length=1, max_length=160)
    word: str = Field(min_length=1, max_length=80)


class ChoiceSet(_Part):
    gaps: list[Gap] = Field(default_factory=list)
    meanings: list[WrongMeaning] = Field(default_factory=list)


def card_key(language: str, word: Word) -> str:
    values = [language, *(str(getattr(word, name, "") or "") for name in KEY_FIELDS)]
    return hashlib.sha256(json.dumps(values, ensure_ascii=False).encode()).hexdigest()


def translation_parts(text: str) -> set[str]:
    return {normalize(part) for part in re.split(r"[;,/]", text) if part.strip()}


def well_formed_gap(gap: Gap) -> bool:
    options = {normalize(text) for text in (gap.answer, *(item.text for item in gap.wrong))}
    return gap.sentence.count(GAP) == 1 and len(gap.wrong) == 3 and len(options) == 4


def well_formed_meanings(word: Word, meanings: list[WrongMeaning]) -> bool:
    own = translation_parts(word.translation)
    return (
        len(meanings) == 3
        and len({normalize(item.text) for item in meanings}) == 3
        and all(own.isdisjoint(translation_parts(item.text)) for item in meanings)
    )


async def load(
    conn: AsyncConnection[dict[str, Any]], keys: list[str]
) -> dict[str, ChoiceSet]:
    rows = await db.fetch_all(
        conn, "SELECT card_key, gaps, meanings FROM choice_sets WHERE card_key = ANY(%s)", (keys,)
    )
    return {
        row["card_key"]: ChoiceSet(gaps=row["gaps"], meanings=row["meanings"]) for row in rows
    }


async def load_for(
    conn: AsyncConnection[dict[str, Any]], language: str, word: Word
) -> ChoiceSet:
    key = card_key(language, word)
    return (await load(conn, [key])).get(key) or ChoiceSet()


async def save(database: db.Database, key: str, prepared: ChoiceSet) -> None:
    """Keep what passed the check. A second attempt never throws away the first one's results."""
    data = prepared.model_dump()
    async with database.connection() as conn:
        await conn.execute(
            """INSERT INTO choice_sets(card_key, gaps, meanings) VALUES (%s, %s, %s)
               ON CONFLICT (card_key) DO UPDATE SET
                   gaps = CASE WHEN choice_sets.gaps = '[]' THEN EXCLUDED.gaps
                               ELSE choice_sets.gaps END,
                   meanings = CASE WHEN choice_sets.meanings = '[]' THEN EXCLUDED.meanings
                                   ELSE choice_sets.meanings END,
                   attempts = choice_sets.attempts + 1, prepared_at = now()""",
            (key, Jsonb(data["gaps"]), Jsonb(data["meanings"])),
        )


async def prepared_today(database: db.Database) -> int:
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            "SELECT count(*)::int AS n FROM choice_sets WHERE prepared_at > now() - interval '12 hours'",
        )
    assert row is not None
    return int(row["n"])


async def pending(database: db.Database, user_id: int, limit: int) -> list[tuple[str, str, Word]]:
    """Cards without a set: forgotten and due ones first, the most often forgotten before others."""
    async with database.connection() as conn:
        rows = await db.fetch_all(
            conn,
            """SELECT w.* FROM words w JOIN decks d ON d.id = w.deck_id
               LEFT JOIN progress p ON p.word_id = w.id
               WHERE w.user_id = %s AND w.card_status = 'active' AND NOT d.is_archive
               ORDER BY CASE WHEN p.reps = 0 THEN 0 WHEN p.due_at <= now() THEN 1
                             WHEN p.word_id IS NULL THEN 2 ELSE 3 END,
                        coalesce(p.lapses, 0) DESC, p.due_at, w.id""",
            (user_id,),
        )
        cards = {}
        for row in rows:
            word = db.word_from_row(row)
            cards.setdefault(card_key(row["language"], word), (str(row["language"]), word))
        done = {
            row["card_key"]
            for row in await db.fetch_all(
                conn,
                """SELECT card_key FROM choice_sets WHERE card_key = ANY(%s)
                   AND (gaps <> '[]' OR attempts >= %s)""",
                (list(cards), MAX_ATTEMPTS),
            )
        }
    return [(key, *card) for key, card in cards.items() if key not in done][:limit]


async def discard(conn: AsyncConnection[dict[str, Any]], language: str, word: Word) -> None:
    """The learner reported a question made from this set: prepare a new one."""
    await conn.execute("DELETE FROM choice_sets WHERE card_key = %s", (card_key(language, word),))


async def similar_options(
    conn: AsyncConnection[dict[str, Any]],
    word: Word,
    rng: random.Random,
    *,
    user_id: int,
    language: str,
    option: Callable[[Word], str],
    count: int = 3,
) -> list[str]:
    """Wrong options from the learner's own cards, for a card that has no prepared set.

    Words that look alike are the ones people mix up. A card that shares a translation may be a
    second right answer, so it is only used when there are too few others.
    """
    candidates = await db.sample_words(
        conn, user_id=user_id, language=language, exclude_id=getattr(word, "db_id", 0), limit=1000
    )
    own = translation_parts(word.translation)
    head = word.headword.casefold()

    def closeness(other: Word) -> tuple[bool, bool, float]:
        ratio = difflib.SequenceMatcher(None, head, other.headword.casefold()).ratio()
        return own.isdisjoint(translation_parts(other.translation)), other.kind == word.kind, ratio

    chosen: list[tuple[tuple[bool, bool], str]] = []
    seen = {option(word)}
    for other in sorted(candidates, key=closeness, reverse=True):
        if option(other) not in seen:
            seen.add(option(other))
            chosen.append((closeness(other)[:2], option(other)))
        if len(chosen) == count * 2:
            break
    # The nearest ones, not always the same three; less suitable ones only fill empty places.
    best = [text for rank, text in chosen if rank == (True, True)]
    pool = best if len(best) >= count else [text for _rank, text in chosen[:count]]
    return rng.sample(pool, min(count, len(pool)))
