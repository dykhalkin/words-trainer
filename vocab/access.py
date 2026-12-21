"""Access: owner approval, one-time app codes, per-device tokens and blocking."""

from __future__ import annotations

import hashlib
import re
import secrets
from datetime import timedelta
from typing import Any

from . import db, words

# No 0/O, 1/I/L: the learner may type the code by hand.
CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
CODE_LENGTH = 8
CODE_LIFETIME = timedelta(minutes=10)
MAX_REQUESTS_PER_DAY = 20  # Keeps strangers from flooding the owner with requests.
FIRST_DECK_NAME = "My words"
ROLE_NAMES = {"owner", "spouse"}  # Assigned by `user bootstrap`.


def _hash(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()


def _clean_code(code: str) -> str:
    return re.sub(r"[\s\-–—]", "", code).upper()


async def create_code(database: db.Database, user_id: int) -> str:
    """Return a fresh code; the learner's previous unused code stops working."""
    code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LENGTH))
    async with database.connection() as conn:
        await conn.execute(
            """INSERT INTO app_pairing_codes(user_id, code_hash, expires_at)
               VALUES (%s, %s, now() + %s)
               ON CONFLICT (user_id) DO UPDATE SET
                   code_hash = EXCLUDED.code_hash, expires_at = EXCLUDED.expires_at""",
            (user_id, _hash(code), CODE_LIFETIME),
        )
    return f"{code[:4]}-{code[4:]}"


async def redeem_code(
    database: db.Database, code: str, device_name: str
) -> tuple[str, dict[str, Any]] | None:
    """Swap a valid code for a new device token. The code works once."""
    token = secrets.token_urlsafe(32)
    async with database.connection() as conn:
        async with conn.transaction():
            learner = await db.fetch_one(
                conn,
                """WITH used AS (
                       DELETE FROM app_pairing_codes WHERE code_hash = %s
                       RETURNING user_id, expires_at
                   )
                   SELECT u.* FROM users u JOIN used ON used.user_id = u.id
                   WHERE used.expires_at > now() AND u.blocked_at IS NULL
                   FOR UPDATE OF u""",
                (_hash(_clean_code(code)),),
            )
            if not learner:
                return None
            await conn.execute(
                "INSERT INTO app_devices(user_id, name, token_hash) VALUES (%s, %s, %s)",
                (learner["id"], " ".join(device_name.split())[:40] or "iPhone", _hash(token)),
            )
    return token, learner


async def learner_for_token(database: db.Database, token: str) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn,
            """WITH device AS (
                   UPDATE app_devices SET last_used_at = now() WHERE token_hash = %s
                   RETURNING user_id
               )
               SELECT u.* FROM users u JOIN device ON device.user_id = u.id
               WHERE u.blocked_at IS NULL""",
            (_hash(token),),
        )


async def list_devices(database: db.Database, user_id: int) -> list[dict[str, Any]]:
    async with database.connection() as conn:
        return await db.fetch_all(
            conn,
            """SELECT id, name, created_at, last_used_at FROM app_devices
               WHERE user_id = %s ORDER BY id""",
            (user_id,),
        )


async def revoke_device(database: db.Database, user_id: int, device_id: int) -> bool:
    async with database.connection() as conn:
        result = await conn.execute(
            "DELETE FROM app_devices WHERE id = %s AND user_id = %s", (device_id, user_id)
        )
        return result.rowcount > 0


async def set_blocked(database: db.Database, user_id: int, blocked: bool) -> dict[str, Any]:
    """Blocking also disconnects every device, so unblocking never revives an old token."""
    async with database.connection() as conn:
        async with conn.transaction():
            learner = await db.fetch_one(
                conn,
                """UPDATE users SET updated_at = now(),
                       blocked_at = CASE WHEN %s THEN COALESCE(blocked_at, now()) END
                   WHERE id = %s RETURNING *""",
                (blocked, user_id),
            )
            if blocked:
                await conn.execute("DELETE FROM app_devices WHERE user_id = %s", (user_id,))
                await conn.execute("DELETE FROM app_pairing_codes WHERE user_id = %s", (user_id,))
    return learner or {}


async def set_blocked_by_chat(
    database: db.Database, chat_id: int, blocked: bool
) -> dict[str, Any] | None:
    async with database.connection() as conn:
        learner = await db.fetch_one(conn, "SELECT id FROM users WHERE chat_id = %s", (chat_id,))
    return await set_blocked(database, learner["id"], blocked) if learner else None


async def learner_for_chat(database: db.Database, chat_id: int) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn, "SELECT * FROM users WHERE chat_id = %s AND blocked_at IS NULL", (chat_id,)
        )


async def request_access(
    database: db.Database, chat_id: int, name: str, username: str | None
) -> str:
    """Record a stranger's request: new, waiting, or closed (declined, blocked, too many)."""
    async with database.connection() as conn:
        async with conn.transaction():
            await conn.execute("SELECT pg_advisory_xact_lock(hashtext('access_requests'))")
            if await db.fetch_one(conn, "SELECT 1 AS x FROM users WHERE chat_id = %s", (chat_id,)):
                return "closed"
            known = await db.fetch_one(
                conn, "SELECT declined_at FROM access_requests WHERE chat_id = %s", (chat_id,)
            )
            if known:
                return "closed" if known["declined_at"] else "waiting"
            recent = await db.fetch_one(
                conn,
                """SELECT count(*)::int AS n FROM access_requests
                   WHERE requested_at > now() - interval '1 day'""",
            )
            if recent and recent["n"] >= MAX_REQUESTS_PER_DAY:
                return "closed"
            await conn.execute(
                "INSERT INTO access_requests(chat_id, name, username) VALUES (%s, %s, %s)",
                (chat_id, " ".join(name.split())[:40] or "Learner", username),
            )
    return "new"


async def drop_request(database: db.Database, chat_id: int) -> None:
    async with database.connection() as conn:
        await conn.execute("DELETE FROM access_requests WHERE chat_id = %s", (chat_id,))


async def decline_request(database: db.Database, chat_id: int) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn,
            """UPDATE access_requests SET declined_at = COALESCE(declined_at, now())
               WHERE chat_id = %s RETURNING *""",
            (chat_id,),
        )


async def approve_request(database: db.Database, chat_id: int) -> dict[str, Any] | None:
    """Make the person a learner with one empty deck. None when there is no open request."""
    async with database.connection() as conn:
        request = await db.fetch_one(
            conn, "SELECT * FROM access_requests WHERE chat_id = %s", (chat_id,)
        )
    if not request:
        return None
    learners = await words.list_users(database)
    learner = next((user for user in learners if user["chat_id"] == chat_id), None)
    if learner is None:
        taken = ROLE_NAMES | {user["name"].casefold() for user in learners}
        name, number = request["name"], 2
        while name.casefold() in taken:
            name, number = f"{request['name']} {number}", number + 1
        learner = await words.bootstrap_user(database, name=name, chat_id=chat_id)
    if not await words.list_decks(database, learner["id"]):
        await words.create_deck(database, learner["id"], "de", FIRST_DECK_NAME)
    await drop_request(database, chat_id)
    return learner


async def set_quiz(database: db.Database, token: str, quiz_on: bool) -> None:
    async with database.connection() as conn:
        await conn.execute(
            "UPDATE app_devices SET quiz_on = %s WHERE token_hash = %s AND quiz_on <> %s",
            (quiz_on, _hash(token), quiz_on),
        )


async def quiz_replaces_reminders(database: db.Database, user_id: int) -> bool:
    """True while a device in recent use shows quizzes. A lost phone must not silence the chat."""
    async with database.connection() as conn:
        return bool(
            await db.fetch_one(
                conn,
                """SELECT 1 AS x FROM app_devices WHERE user_id = %s AND quiz_on
                   AND last_used_at > now() - interval '3 days' LIMIT 1""",
                (user_id,),
            )
        )
