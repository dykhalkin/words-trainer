"""Live voice lessons: what to practise next, the daily limit, and results kept for next time."""

from __future__ import annotations

import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

from psycopg.types.json import Jsonb

from . import db
from .exercises.base import display_card_lemma

LANGUAGE = "de"  # The lesson instructions are written for German.
WORDS_PER_LESSON = 3
MIN_CALL_SECONDS = 60
MAX_CALL_SECONDS = 20 * 60
DEFAULT_FOCUS = "In a statement, the verb comes second."
# Used until a lesson has suggested the next situation itself.
MISSIONS = (
    "You are new in a team. A colleague asks about your work and how you like to work.",
    "Something you bought does not work. Explain the problem in the shop and find a solution.",
    "You want to rent a flat. Talk to the landlord about the flat, the costs and yourself.",
    "You and a friend plan a weekend together, but you want different things. Agree on a plan.",
    "You are at the doctor's. Describe what is wrong and ask what you should do.",
    "A customer wants to know why a project takes longer. Explain it and suggest a new plan.",
    "Your neighbour complains about noise. Stay friendly and find a rule for both of you.",
    "You are in an interview. Talk about something difficult that you managed well.",
)

CARDS_SQL = """
SELECT w.id, w.lemma, w.card, p.reps, p.lapses, p.due_at <= now() AS due,
       (SELECT count(*) FROM reviews r WHERE r.word_id = w.id AND NOT r.correct
           AND r.created_at > now() - interval '30 days')::int AS missed
FROM words w
JOIN decks d ON d.id = w.deck_id
LEFT JOIN progress p ON p.word_id = w.id
WHERE w.user_id = %s AND w.language = %s AND w.card_status = 'active' AND NOT d.is_archive
ORDER BY w.id"""


class LimitReached(RuntimeError):
    """Today's live minutes are used up, or another call is still running."""


def _word(row: dict[str, Any]) -> dict[str, Any]:
    card = row["card"]
    return {
        "word_id": row["id"],
        "form": display_card_lemma(card, row["lemma"]),
        "translation": card.get("translation") or "",
        "example": card.get("example") or "",
        "government": card.get("government") or "",
    }


def choose_words(rows: list[dict[str, Any]], unfinished: list[int]) -> list[dict[str, Any]]:
    """Words that needed help last time, then words missed in training, then due, then known.

    One place always stays free for another word, so a hard word cannot block progress."""
    order = {word_id: index for index, word_id in enumerate(unfinished[: WORDS_PER_LESSON - 1])}
    ranked = sorted(
        rows,
        key=lambda row: (
            order.get(row["id"], len(order)),
            -row["missed"],
            not (row["due"] and row["reps"]),
            not row["reps"],
            -(row["lapses"] or 0),
            row["id"],
        ),
    )
    return [_word(row) for row in ranked[:WORDS_PER_LESSON]]


async def _last_result(conn: Any, user_id: int) -> dict[str, Any] | None:
    return await db.fetch_one(
        conn,
        """SELECT plan, result FROM talk_lessons
           WHERE user_id = %s AND status = 'finished' AND result IS NOT NULL
           ORDER BY started_at DESC LIMIT 1""",
        (user_id,),
    )


async def _seconds_left(conn: Any, user_id: int) -> int:
    """A running call counts with everything it may still use."""
    row = await db.fetch_one(
        conn,
        """SELECT u.talk_minutes_per_day * 60 - coalesce((
                      SELECT sum(coalesce(l.duration_seconds, l.reserved_seconds))
                      FROM talk_lessons l
                      WHERE l.user_id = u.id
                        AND (l.started_at AT TIME ZONE u.timezone)::date
                            = (now() AT TIME ZONE u.timezone)::date
                  ), 0) AS seconds
           FROM users u WHERE u.id = %s""",
        (user_id,),
    )
    if not row:
        raise LookupError("user not found")
    return max(0, int(row["seconds"]))


async def seconds_left(database: db.Database, user_id: int) -> int:
    async with database.connection() as conn:
        return await _seconds_left(conn, user_id)


async def prepare(database: db.Database, user_id: int) -> dict[str, Any] | None:
    """Today's lesson; the same one until it is started. None without any cards."""
    async with database.connection() as conn, conn.transaction():
        await conn.execute("SELECT 1 FROM users WHERE id = %s FOR UPDATE", (user_id,))
        ready = await db.fetch_one(
            conn,
            """SELECT * FROM talk_lessons WHERE user_id = %s AND status = 'prepared'
               ORDER BY created_at DESC LIMIT 1""",
            (user_id,),
        )
        rows = await db.fetch_all(conn, CARDS_SQL, (user_id, LANGUAGE))
        active = {row["id"] for row in rows}
        if ready:
            fresh = ready["created_at"] > datetime.now(timezone.utc) - timedelta(hours=18)
            if fresh and all(word["word_id"] in active for word in ready["plan"]["words"]):
                return ready
            await conn.execute("DELETE FROM talk_lessons WHERE id = %s", (ready["id"],))
        if not rows:
            return None
        last = await _last_result(conn, user_id)
        result = last["result"] if last else {}
        count = await db.fetch_one(
            conn,
            "SELECT count(*)::int AS n FROM talk_lessons WHERE user_id = %s AND status <> 'failed'",
            (user_id,),
        )
        assert count is not None
        plan = {
            "words": choose_words(
                rows, [w["word_id"] for w in result.get("words", []) if w["status"] != "alone"]
            ),
            "mission": result.get("next_mission") or MISSIONS[count["n"] % len(MISSIONS)],
            "focus": result.get("next_focus") or DEFAULT_FOCUS,
            "recap": {
                "corrections": result.get("corrections", [])[:3],
                "better": result.get("went_well", ""),
            } if last else None,
        }
        return await db.fetch_one(
            conn,
            """INSERT INTO talk_lessons(id, user_id, language, plan)
               VALUES (%s, %s, %s, %s) RETURNING *""",
            (uuid.uuid4().hex, user_id, LANGUAGE, Jsonb(plan)),
        )


async def get(database: db.Database, user_id: int, lesson_id: str) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn, "SELECT * FROM talk_lessons WHERE id = %s AND user_id = %s", (lesson_id, user_id)
        )


async def running(database: db.Database, user_id: int) -> list[dict[str, Any]]:
    async with database.connection() as conn:
        return await db.fetch_all(
            conn,
            "SELECT * FROM talk_lessons WHERE user_id = %s AND status = 'started'",
            (user_id,),
        )


async def without_result(database: db.Database, user_id: int) -> str | None:
    """The latest finished call still waiting for its result; ElevenLabs keeps it for a week."""
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """SELECT id FROM talk_lessons WHERE user_id = %s AND status = 'ended'
                 AND started_at > now() - interval '6 days'
               ORDER BY started_at DESC LIMIT 1""",
            (user_id,),
        )
    return row["id"] if row else None


async def reserve(database: db.Database, user_id: int, lesson_id: str) -> dict[str, Any] | None:
    """Start a prepared lesson with the minutes left today. None if it cannot be started."""
    async with database.connection() as conn, conn.transaction():
        await conn.execute("SELECT 1 FROM users WHERE id = %s FOR UPDATE", (user_id,))
        busy = await db.fetch_one(
            conn,
            "SELECT 1 AS yes FROM talk_lessons WHERE user_id = %s AND status = 'started'",
            (user_id,),
        )
        seconds = min(await _seconds_left(conn, user_id), MAX_CALL_SECONDS)
        if busy or seconds < MIN_CALL_SECONDS:
            raise LimitReached
        return await db.fetch_one(
            conn,
            """UPDATE talk_lessons SET status = 'started', started_at = now(), reserved_seconds = %s
               WHERE id = %s AND user_id = %s AND status = 'prepared' RETURNING *""",
            (seconds, lesson_id, user_id),
        )


async def connected(
    database: db.Database, lesson_id: str, *, provider: str, external_id: str, version: str
) -> None:
    async with database.connection() as conn:
        await conn.execute(
            """UPDATE talk_lessons SET provider = %s, external_id = %s, prompt_version = %s
               WHERE id = %s""",
            (provider, external_id, version, lesson_id),
        )


async def cancel(database: db.Database, lesson_id: str) -> None:
    """The call could not be opened, so nothing was used and the lesson can be tried again."""
    async with database.connection() as conn:
        await conn.execute(
            """UPDATE talk_lessons SET status = 'prepared', started_at = NULL, reserved_seconds = 0
               WHERE id = %s AND status = 'started'""",
            (lesson_id,),
        )


async def ended(database: db.Database, lesson_id: str, duration_seconds: int) -> None:
    async with database.connection() as conn:
        await conn.execute(
            """UPDATE talk_lessons SET duration_seconds = %s,
                      status = CASE WHEN %s > 0 THEN 'ended' ELSE 'failed' END
               WHERE id = %s AND status = 'started'""",
            (duration_seconds, duration_seconds, lesson_id),
        )


async def finish(
    database: db.Database, lesson_id: str, result: dict[str, Any] | None
) -> dict[str, Any]:
    async with database.connection() as conn, conn.transaction():
        row = await db.fetch_one(
            conn,
            """UPDATE talk_lessons SET status = 'finished', result = %s
               WHERE id = %s RETURNING *""",
            (Jsonb(result) if result else None, lesson_id),
        )
        assert row is not None
        if result:  # A lesson prepared before this result does not build on it.
            await conn.execute(
                "DELETE FROM talk_lessons WHERE user_id = %s AND status = 'prepared'",
                (row["user_id"],),
            )
    return row


async def skip_result(database: db.Database, user_id: int, lesson_id: str) -> bool:
    """The learner goes on without the result of a finished call that could not be checked."""
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """UPDATE talk_lessons SET status = 'finished'
               WHERE id = %s AND user_id = %s AND status = 'ended' RETURNING id""",
            (lesson_id, user_id),
        )
    return row is not None


def plain(text: str) -> str:
    return " ".join(re.findall(r"\w+", text.casefold()))


def really_said(quote: str, transcript: list[dict[str, Any]]) -> bool:
    """Guards against a correction of something the learner never said."""
    said = plain(quote)
    return bool(said) and any(
        said in plain(turn["text"]) for turn in transcript if turn["role"] == "learner"
    )
