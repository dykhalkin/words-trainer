"""Tutor conversations for quality reviews: permission, storage, export and findings."""

from __future__ import annotations

import hashlib
import re
from datetime import datetime, timedelta, timezone
from typing import Any

from psycopg.types.json import Jsonb

from . import db

KEEP_DAYS = 180
CHAT_GAP = timedelta(minutes=30)
LONG_TURN_WORDS = 45
NOT_UNDERSTOOD = re.compile(
    r"nicht (?:ganz )?verstanden|verstehe? (?:\w+ ){0,2}nicht|wiederholen|"
    r"don'?t understand|didn'?t understand|не понял|не понимаю",
    re.IGNORECASE,
)
PRIVATE_DETAILS = (
    (re.compile(r"\S+@\S+\.\w+"), "[email]"),
    # Also without http://: "www.foo.de", "foo.de/profil" and "foo.de".
    (re.compile(
        r"(?:https?://|www\.)\S+|\b(?:[\w-]+\.)+[a-z]{2,}/\S*|"
        r"\b(?:[\w-]+\.)+(?:de|at|ch|com|org|net|eu|io|app|info|ru|me)\b",
        re.IGNORECASE,
    ), "[link]"),
    (re.compile(r"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,}(?: ?[A-Z0-9]{1,3})?\b"), "[account]"),
    (re.compile(r"\+?\d(?:[\s()/.-]?\d){6,}"), "[number]"),
)


def prompt_version(instructions: str) -> str:
    return hashlib.sha256(instructions.encode()).hexdigest()[:12]


async def set_permission(
    database: db.Database, user_id: int, allowed: bool, *, since: datetime | None = None
) -> datetime | None:
    """Allowing twice keeps the first date; stopping also hides the earlier conversations."""
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """UPDATE users SET tutor_review_since = CASE WHEN %s
                   THEN LEAST(COALESCE(tutor_review_since, now()), %s) END
               WHERE id = %s RETURNING tutor_review_since""",
            (allowed, since, user_id),
        )
    return row["tutor_review_since"] if row else None


async def save_conversation(
    database: db.Database,
    user_id: int,
    *,
    provider: str,
    external_id: str,
    version: str,
    started_at: datetime,
    duration_seconds: int,
    transcript: list[dict[str, Any]],
) -> bool:
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """INSERT INTO tutor_conversations(user_id, provider, external_id, prompt_version,
                      started_at, duration_seconds, transcript)
               VALUES (%s, %s, %s, %s, %s, %s, %s)
               ON CONFLICT (provider, external_id) DO NOTHING RETURNING id""",
            (user_id, provider, external_id, version, started_at, duration_seconds,
             Jsonb(transcript)),
        )
    return row is not None


def hide_private_details(text: str, name: str) -> str:
    for pattern, replacement in PRIVATE_DETAILS:
        text = pattern.sub(replacement, text)
    if len(name) > 2:
        text = re.sub(rf"\b{re.escape(name)}\b", "[name]", text, flags=re.IGNORECASE)
    return text


def measure(transcript: list[dict[str, Any]]) -> dict[str, Any]:
    """Simple signals that point a reviewer to weak conversations; they are not a grade."""
    tutor = [turn["text"] for turn in transcript if turn["role"] == "tutor"]
    learner = [turn["text"] for turn in transcript if turn["role"] == "learner"]
    tutor_words = sum(len(text.split()) for text in tutor)
    learner_words = sum(len(text.split()) for text in learner)
    return {
        "tutor_turns": len(tutor),
        "learner_turns": len(learner),
        "learner_word_share": round(learner_words / max(tutor_words + learner_words, 1), 2),
        "turns_with_several_questions": sum(text.count("?") > 1 for text in tutor),
        "long_tutor_turns": sum(len(text.split()) > LONG_TURN_WORDS for text in tutor),
        "learner_did_not_understand": sum(bool(NOT_UNDERSTOOD.search(text)) for text in learner),
    }


def _chat_conversations(rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Written messages have no conversation of their own; a long pause starts a new one."""
    found: list[dict[str, Any]] = []
    last: tuple[int, datetime] | None = None
    for row in rows:
        if last is None or last[0] != row["user_id"] or row["created_at"] - last[1] > CHAT_GAP:
            found.append({**row, "channel": "chat", "started_at": row["created_at"],
                          "versions": [], "transcript": []})
        current = found[-1]
        if row["prompt_version"] and row["prompt_version"] not in current["versions"]:
            current["versions"].append(row["prompt_version"])
        current["transcript"].append({
            "role": "learner" if row["role"] == "user" else "tutor", "text": row["content"],
        })
        last = (row["user_id"], row["created_at"])
    return found


async def export(database: db.Database, *, days: int = 7) -> list[dict[str, Any]]:
    """Conversations of learners who allow reviews, without names and obvious private details."""
    since = datetime.now(timezone.utc) - timedelta(days=days)
    async with database.connection() as conn:
        voice = await db.fetch_all(
            conn,
            """SELECT c.*, u.name FROM tutor_conversations c JOIN users u ON u.id = c.user_id
               WHERE c.started_at >= GREATEST(u.tutor_review_since, %s)
                 AND u.tutor_review_since IS NOT NULL""",
            (since,),
        )
        chat = await db.fetch_all(
            conn,
            """SELECT m.*, u.name FROM chat_messages m JOIN users u ON u.id = m.user_id
               WHERE m.created_at >= GREATEST(u.tutor_review_since, %s)
                 AND u.tutor_review_since IS NOT NULL
               ORDER BY m.user_id, m.id""",
            (since,),
        )
    rows = [{**row, "channel": "voice", "versions": [row["prompt_version"]]} for row in voice]
    rows += _chat_conversations(chat)
    return [
        {
            "learner": f"learner-{row['user_id']}",
            "channel": row["channel"],
            "started_at": row["started_at"],
            "duration_seconds": row.get("duration_seconds"),
            "tutor_versions": row["versions"],
            "signals": measure(row["transcript"]),
            "transcript": [
                {"role": turn["role"], "text": hide_private_details(turn["text"], row["name"])}
                for turn in row["transcript"]
            ],
        }
        for row in sorted(rows, key=lambda row: row["started_at"])
    ]


async def record_finding(
    database: db.Database, *, pattern: str, description: str, version: str
) -> dict[str, Any]:
    """A pattern seen again after its fix is open again."""
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """INSERT INTO tutor_findings(pattern, description, first_version, last_version)
               VALUES (%s, %s, %s, %s)
               ON CONFLICT (pattern) DO UPDATE SET description = EXCLUDED.description,
                   seen_count = tutor_findings.seen_count + 1,
                   last_version = EXCLUDED.last_version, fixed_in = NULL, updated_at = now()
               RETURNING *""",
            (pattern, description, version, version),
        )
    assert row is not None
    return row


async def mark_fixed(database: db.Database, *, pattern: str, version: str) -> dict[str, Any]:
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """UPDATE tutor_findings SET fixed_in = %s, updated_at = now()
               WHERE pattern = %s RETURNING *""",
            (version, pattern),
        )
    if not row:
        raise LookupError(f"finding not found: {pattern}")
    return row


async def list_findings(database: db.Database) -> list[dict[str, Any]]:
    async with database.connection() as conn:
        return await db.fetch_all(
            conn,
            """SELECT * FROM tutor_findings
               ORDER BY fixed_in IS NOT NULL, seen_count DESC, updated_at DESC""",
        )


async def delete_old(database: db.Database) -> int:
    async with database.connection() as conn:
        result = await conn.execute(
            "DELETE FROM tutor_conversations WHERE started_at < now() - make_interval(days => %s)",
            (KEEP_DAYS,),
        )
    return int(result.rowcount)
