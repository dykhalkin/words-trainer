"""Transactional task, session, queue, and push scheduling."""

from __future__ import annotations

import json
import random
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

from psycopg import AsyncConnection
from psycopg.types.json import Jsonb

from . import db, grading, quick_check, reminders, srs, statistics
from .exercises import GENERATORS, GeneratedExercise
from .exercises.base import display_card_lemma, display_lemma, short_verb_tense_strip
from .languages import ExerciseContext, language_spec
from .models import Phrase, Verb, Word

STAGE_TYPES = {
    0: ["choice"],
    1: ["flashcard_ru_de"],
    2: ["flashcard_ru_de", "cloze"],
    3: ["cloze", "grammar", "flashcard_ru_de"],
}
FALLBACK = ["flashcard_ru_de", "choice"]
PHRASE_STAGE_TYPES = {
    0: ["choice"],
    1: ["flashcard_ru_de"],
    2: ["phrase_cloze", "flashcard_ru_de"],
    3: ["phrase_cloze", "flashcard_ru_de"],
}
GAP_CHOICE_SHARE = 1 / 3  # of the reviews of mastered cards
DEFAULT_NEW_SCAN = 5
PRACTICE_NEW_EVERY = 4
STARTED_SCAN_LIMIT = 100
TASK_TTL = timedelta(hours=24)
SESSION_IDLE_TTL = timedelta(minutes=30)
QUICK_SESSION_TTL = timedelta(minutes=5)


def _stage(row: dict[str, Any]) -> int:
    return srs.stage(int(row.get("reps") or 0), float(row.get("interval_days") or 0))


def _stage_task_types(
    word: Word, stage: int, rng: random.Random, *, is_new: bool = False
) -> list[str]:
    """Return the normal exercise rotation for this card and learning stage."""
    stage_types = (
        list(PHRASE_STAGE_TYPES[stage])
        if isinstance(word, Phrase)
        else list(STAGE_TYPES[stage])
    )
    if isinstance(word, Verb) and stage == 2:
        stage_types.append("grammar")
    if (isinstance(word, Verb) and stage in {2, 3}) or (
        isinstance(word, Phrase) and stage == 3
    ):
        rng.shuffle(stage_types)
    # A first meeting asks for the meaning; choosing in a sentence needs some knowledge of the word.
    if (stage == 0 and not is_new) or (stage == 3 and rng.random() < GAP_CHOICE_SHARE):
        stage_types.insert(0, "gap_choice")
    return stage_types


async def _candidate_rows(
    conn: AsyncConnection[dict[str, Any]],
    *,
    user_id: int,
    queue: str,
    deck_id: int | None = None,
    session_id: str | None = None,
    limit: int = STARTED_SCAN_LIMIT,
) -> list[dict[str, Any]]:
    deck_clause = " AND w.deck_id = %s" if deck_id is not None else ""
    params: list[Any] = [user_id]
    if deck_id is not None:
        params.append(deck_id)
    session_clause = ""
    if session_id is not None:
        session_clause = """ AND NOT EXISTS (
            SELECT 1 FROM tasks t WHERE t.session_id = %s AND t.word_id = w.id
              AND t.status = 'answered' AND t.verdict->>'blocks_session' = 'true'
        )"""
        params.append(session_id)

    if queue in {"due", "review", "learning"}:
        due_clause = " AND p.due_at <= now()" if queue != "learning" else ""
        params.append(limit)
        rows = await db.fetch_all(
            conn,
            """SELECT w.*, p.reps, p.lapses, p.ease, p.interval_days, p.due_at
               FROM progress p JOIN words w ON w.id = p.word_id
               JOIN decks d ON d.id = w.deck_id
               WHERE w.user_id = %s AND w.card_status = 'active' AND NOT d.is_archive"""
            + deck_clause
            + session_clause
            + due_clause
            + " ORDER BY p.due_at NULLS FIRST, w.id LIMIT %s",
            tuple(params),
        )
        if queue == "review":
            return [row for row in rows if _stage(row) == 3]
        if queue == "learning":
            return [row for row in rows if _stage(row) < 3]
        return rows

    if queue == "new":
        params.append(limit)
        return await db.fetch_all(
            conn,
            """SELECT w.* FROM words w JOIN decks d ON d.id = w.deck_id
               LEFT JOIN progress p ON p.word_id = w.id
               WHERE w.user_id = %s AND w.card_status = 'active' AND NOT d.is_archive"""
            + deck_clause
            + session_clause
            + " AND p.word_id IS NULL ORDER BY w.id LIMIT %s",
            tuple(params),
        )
    raise ValueError(f"unsupported queue: {queue}")


async def _pick_row(
    conn: AsyncConnection[dict[str, Any]],
    *,
    user_id: int,
    queue: str,
    deck_id: int | None,
    session_id: str | None,
    rng: random.Random,
) -> dict[str, Any] | None:
    if queue == "auto":
        return await _pick_practice_row(
            conn,
            user_id=user_id,
            deck_id=deck_id,
            session_id=session_id,
        )
    rows = await _candidate_rows(
        conn,
        user_id=user_id,
        queue=queue,
        deck_id=deck_id,
        session_id=session_id,
        limit=STARTED_SCAN_LIMIT,
    )
    if not rows:
        return None
    return rng.choice(rows[:DEFAULT_NEW_SCAN]) if queue == "new" else rows[0]


async def _pick_practice_row(
    conn: AsyncConnection[dict[str, Any]],
    *,
    user_id: int,
    deck_id: int | None,
    session_id: str | None,
) -> dict[str, Any] | None:
    """Rotate eligible cards across restarts, reserving every fourth slot for new cards.

    Count presentations, including abandoned tasks: restarting without answering
    must move the queue forward too. Explicit due-only queues keep their policy.
    """
    deck_clause = " AND w.deck_id = %s" if deck_id is not None else ""
    params: list[Any] = [user_id]
    if deck_id is not None:
        params.append(deck_id)
    history = await db.fetch_one(
        conn,
        """SELECT count(*)::int AS count FROM tasks t
           JOIN words w ON w.id = t.word_id
           LEFT JOIN sessions s ON s.id = t.session_id
           WHERE t.user_id = %s AND (t.session_id IS NULL OR s.kind = 'long')"""
        + deck_clause,
        tuple(params),
    )
    prefer_new = (history["count"] + 1) % PRACTICE_NEW_EVERY == 0
    return await db.fetch_one(
        conn,
        """SELECT w.*, p.reps, p.lapses, p.ease, p.interval_days, p.due_at
           FROM words w JOIN decks d ON d.id = w.deck_id
           LEFT JOIN progress p ON p.word_id = w.id
           LEFT JOIN (
               SELECT word_id, max(created_at) AS last_seen
               FROM tasks WHERE user_id = %s GROUP BY word_id
           ) seen ON seen.word_id = w.id
           WHERE w.user_id = %s AND w.card_status = 'active' AND NOT d.is_archive
             AND (p.word_id IS NULL OR p.due_at <= now())"""
        + deck_clause
        + """ AND NOT EXISTS (
               SELECT 1 FROM tasks t WHERE t.session_id = %s AND t.word_id = w.id
                 AND t.status = 'answered' AND t.verdict->>'blocks_session' = 'true'
           )
           ORDER BY (p.word_id IS NULL) = %s DESC,
                    seen.last_seen NULLS FIRST, p.due_at NULLS FIRST, random()
           LIMIT 1""",
        (user_id, *params, session_id, prefer_new),
    )


async def _pick_quick_row(
    conn: AsyncConnection[dict[str, Any]],
    *,
    user_id: int,
    session_id: str,
    deck_id: int | None,
) -> dict[str, Any] | None:
    """Pick quick-practice cards in stable, low-progress-first cycles."""
    deck_clause = " AND w.deck_id = %s" if deck_id is not None else ""
    params: list[Any] = [session_id, user_id]
    if deck_id is not None:
        params.append(deck_id)
    params.append(session_id)
    return await db.fetch_one(
        conn,
        """SELECT w.*, p.reps, p.lapses, p.ease, p.interval_days, p.due_at,
                  COALESCE(seen.seen_count, 0) AS quick_seen_count
           FROM words w
           JOIN decks d ON d.id = w.deck_id
           LEFT JOIN progress p ON p.word_id = w.id
           LEFT JOIN (
               SELECT word_id, count(*)::int AS seen_count
               FROM tasks WHERE session_id = %s GROUP BY word_id
           ) seen ON seen.word_id = w.id
           WHERE w.user_id = %s AND w.card_status = 'active' AND NOT d.is_archive"""
        + deck_clause
        + """ AND NOT EXISTS (
                  SELECT 1 FROM tasks t WHERE t.session_id = %s AND t.word_id = w.id
                    AND t.status = 'answered' AND t.verdict->>'blocks_session' = 'true'
              ) ORDER BY
                  COALESCE(seen.seen_count, 0),
                  CASE
                      WHEN p.word_id IS NULL THEN -1
                      WHEN p.reps = 0 THEN 0
                      WHEN p.reps <= 2 THEN 1
                      WHEN p.reps <= 4 AND p.interval_days < 21 THEN 2
                      ELSE 3
                  END,
                  COALESCE(p.reps, 0),
                  COALESCE(p.interval_days, 0),
                  w.id
              LIMIT 1""",
        tuple(params),
    )


async def _quick_task_types(
    conn: AsyncConnection[dict[str, Any]], session_id: str
) -> list[str]:
    row = await db.fetch_one(
        conn,
        "SELECT count(*)::int AS count FROM tasks WHERE session_id = %s",
        (session_id,),
    )
    return ["choice"] if row["count"] % 2 == 0 else ["gap_choice", "choice_ru_de"]


def quick_session_expired(
    session: dict[str, Any], *, now: datetime | None = None
) -> bool:
    if session.get("kind") != "quick":
        return False
    now = now or datetime.now(timezone.utc)
    return session["created_at"] + QUICK_SESSION_TTL <= now


async def _expire_quick_session(
    conn: AsyncConnection[dict[str, Any]], user_id: int, session_id: str
) -> dict[str, Any] | None:
    result = await conn.execute(
        """UPDATE sessions SET status = 'expired', ended_at = now()
           WHERE id = %s AND user_id = %s AND kind = 'quick' AND status = 'open'
           RETURNING *""",
        (session_id, user_id),
    )
    session = await result.fetchone()
    await conn.execute(
        """UPDATE tasks SET status = 'voided', voided_at = now()
           WHERE user_id = %s AND session_id = %s AND status = 'open'""",
        (user_id, session_id),
    )
    return session


async def _row_by_query(
    conn: AsyncConnection[dict[str, Any]],
    *,
    user_id: int,
    word_id: int | None,
    word_query: str | None,
    language: str | None,
) -> dict[str, Any] | None:
    if word_id is not None:
        return await db.fetch_one(
            conn,
            """SELECT w.*, p.reps, p.lapses, p.ease, p.interval_days, p.due_at
               FROM words w JOIN decks d ON d.id = w.deck_id
               LEFT JOIN progress p ON p.word_id = w.id
               WHERE w.user_id = %s AND w.id = %s
                 AND w.card_status = 'active' AND NOT d.is_archive""",
            (user_id, word_id),
        )
    if word_query is None:
        return None
    params: list[Any] = [user_id, f"%{word_query.strip()}%"]
    language_clause = ""
    if language:
        language_clause = " AND w.language = %s"
        params.append(language)
    return await db.fetch_one(
        conn,
        """SELECT w.*, p.reps, p.lapses, p.ease, p.interval_days, p.due_at
           FROM words w JOIN decks d ON d.id = w.deck_id
           LEFT JOIN progress p ON p.word_id = w.id
           WHERE w.user_id = %s AND w.lemma ILIKE %s
             AND w.card_status = 'active' AND NOT d.is_archive"""
        + language_clause
        + " ORDER BY length(w.lemma), w.id LIMIT 1",
        tuple(params),
    )


async def create_task(
    database: db.Database,
    user_id: int,
    rng: random.Random | None = None,
    *,
    word_id: int | None = None,
    word_query: str | None = None,
    language: str | None = None,
    task_type: str | None = None,
    queue: str = "auto",
    deck_id: int | None = None,
    session_id: str | None = None,
    previous_task_id: str | None = None,
) -> dict[str, Any] | None:
    rng = rng or random.Random()
    async with database.connection() as conn:
        async with conn.transaction():
            user_lock = await conn.execute("SELECT id FROM users WHERE id = %s FOR UPDATE", (user_id,))
            if not await user_lock.fetchone():
                raise LookupError("user not found")
            session: dict[str, Any] | None = None
            quick_types: list[str] = []
            if session_id is not None:
                session_result = await conn.execute(
                    """SELECT * FROM sessions
                       WHERE id = %s AND user_id = %s AND status = 'open' FOR UPDATE""",
                    (session_id, user_id),
                )
                session = await session_result.fetchone()
                if not session:
                    return None
                if quick_session_expired(session):
                    await _expire_quick_session(conn, user_id, session_id)
                    return None
                if previous_task_id and not await _can_advance(
                    conn, user_id, session_id, previous_task_id
                ):
                    return {"already_active": True}
                if session["deck_id"] is not None:
                    deck_id = session["deck_id"]
                if session["kind"] == "context":
                    return None
                if session["kind"] == "quick":
                    quick_types = await _quick_task_types(conn, session["id"])
                if (
                    session["kind"] == "micro"
                    and word_id is None
                    and word_query is None
                ):
                    queue = "due"
            if word_id is not None or word_query is not None:
                row = await _row_by_query(
                    conn,
                    user_id=user_id,
                    word_id=word_id,
                    word_query=word_query,
                    language=language,
                )
            elif session and session["kind"] == "quick":
                row = await _pick_quick_row(
                    conn,
                    user_id=user_id,
                    session_id=session["id"],
                    deck_id=deck_id,
                )
            else:
                row = await _pick_row(
                    conn,
                    user_id=user_id,
                    queue=queue,
                    deck_id=deck_id,
                    session_id=session_id,
                    rng=rng,
                )
            if not row:
                return None
            word = db.word_from_row(row)
            stage = _stage(row)
            context = ExerciseContext(user_id=user_id, language=word.language)
            allowed = set(language_spec(word.language).exercise_types)
            if quick_types:
                types = quick_types
            elif task_type:
                if task_type not in allowed:
                    return None
                types = [task_type]
            else:
                stage_types = _stage_task_types(
                    word, stage, rng, is_new=row.get("reps") is None
                )
                last_recall = await db.fetch_one(
                    conn,
                    """SELECT verdict->>'neutral_reason' AS reason FROM tasks
                        WHERE user_id = %s AND word_id = %s AND status = 'answered'
                          AND (verdict->>'neutral_reason' = 'alternative'
                               OR (correct AND verdict->>'srs_action' = 'review'))
                        ORDER BY answered_at DESC LIMIT 1""",
                    (user_id, row["id"]),
                )
                if last_recall and last_recall["reason"] == "alternative":
                    contextual = "phrase_cloze" if isinstance(word, Phrase) else "cloze"
                    stage_types = [contextual, *stage_types]
                types = [name for name in stage_types if name in allowed]
                types.extend(name for name in FALLBACK if name in allowed and name not in types)
            produced: GeneratedExercise | None = None
            selected_type = ""
            for name in types:
                generator = GENERATORS.get(name)
                if not generator:
                    continue
                produced = await generator.generate(word, conn, rng, context)
                if produced is not None:
                    selected_type = name
                    break
                if task_type and not quick_types:
                    return None
            if produced is None:
                return None
            payload, expected = produced.payload, dict(produced.expected)
            expected["card_snapshot"] = db.word_to_card(word)
            await conn.execute(
                """UPDATE tasks SET status = 'voided', voided_at = now()
                   WHERE user_id = %s AND status = 'open'""",
                (user_id,),
            )
            await conn.execute(
                """UPDATE answer_evaluations e SET status = 'discarded',
                          finished_at = now(), error = 'superseded by a new task'
                   FROM tasks t
                   WHERE e.task_id = t.id AND t.user_id = %s AND e.status = 'pending'
                     AND t.status = 'voided'""",
                (user_id,),
            )
            task_id = uuid.uuid4().hex[:16]
            expires_at = datetime.now(timezone.utc) + TASK_TTL
            if session and session["kind"] == "quick":
                expires_at = min(
                    expires_at, session["created_at"] + QUICK_SESSION_TTL
                )
            await conn.execute(
                """INSERT INTO tasks(
                       id, user_id, word_id, session_id, type, payload, expected, expires_at,
                       response_mode, answer_language, grading_policy, objective, visible_constraints, material_version
                   ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)""",
                (
                    task_id,
                    user_id,
                    row["id"],
                    session_id,
                    selected_type,
                    Jsonb(payload),
                    Jsonb(expected),
                    expires_at,
                    produced.response_mode,
                    produced.answer_language,
                    produced.grading_policy,
                    produced.objective,
                    Jsonb(produced.visible_constraints or {}),
                    "card-quality-v1",
                ),
            )
            if session_id:
                await conn.execute(
                    """UPDATE sessions SET last_activity_at = now()
                       WHERE id = %s AND user_id = %s AND status = 'open'""",
                    (session_id, user_id),
                )
            return {
                "task_id": task_id,
                "type": selected_type,
                "word": display_lemma(word),
                "word_id": row["id"],
                "language": word.language,
                "stage": stage,
                "response_mode": produced.response_mode,
                "answer_language": produced.answer_language,
                "grading_policy": produced.grading_policy,
                "objective": produced.objective,
                **payload,
            }


def _json_object(value: Any) -> dict[str, Any]:
    return json.loads(value) if isinstance(value, str) else dict(value or {})


async def _can_advance(
    conn: AsyncConnection, user_id: int, session_id: str, previous_task_id: str
) -> bool:
    """Called with the user lock: a delivered successor must never be replaced by a replay."""
    previous = await db.fetch_one(
        conn,
        "SELECT id, created_at FROM tasks WHERE id = %s AND user_id = %s AND session_id = %s AND status = 'answered'",
        (previous_task_id, user_id, session_id),
    )
    if not previous:
        return False
    newer = await db.fetch_one(
        conn,
        """SELECT id FROM tasks WHERE user_id = %s AND session_id = %s AND id <> %s
           AND created_at >= %s LIMIT 1""",
        (user_id, session_id, previous_task_id, previous["created_at"]),
    )
    return newer is None


async def _locked_task(
    conn: AsyncConnection[dict[str, Any]], user_id: int, task_id: str
) -> dict[str, Any] | None:
    await conn.execute("SELECT id FROM users WHERE id = %s FOR UPDATE", (user_id,))
    result = await conn.execute(
        """SELECT t.*, w.lemma, w.language, w.card, w.deck_id,
                  s.kind AS session_kind, s.created_at AS session_created_at,
                  s.status AS session_status
           FROM tasks t JOIN words w ON w.id = t.word_id
           LEFT JOIN sessions s ON s.id = t.session_id
           WHERE t.id = %s AND t.user_id = %s FOR UPDATE OF t""",
        (task_id, user_id),
    )
    return await result.fetchone()


def _expired(task: dict[str, Any]) -> bool:
    return task["status"] != "open" or task["expires_at"] <= datetime.now(timezone.utc)


async def _expire_task_quick_session(
    conn: AsyncConnection[dict[str, Any]], task: dict[str, Any]
) -> dict[str, Any] | None:
    if (
        task.get("session_kind") != "quick"
        or task.get("session_created_at") is None
        or task["session_created_at"] + QUICK_SESSION_TTL > datetime.now(timezone.utc)
    ):
        return None
    return await _expire_quick_session(
        conn, task["user_id"], task["session_id"]
    )


async def _commit_review(
    conn: AsyncConnection[dict[str, Any]],
    task: dict[str, Any],
    *,
    answer: str,
    correct: bool,
    quality: int,
    expected: str,
    note: str = "",
    grading_source: str,
    evaluation_id: str | None = None,
    grader_feedback: str | None = None,
    target_reproduced: bool = True,
    task_valid: bool = True,
    skipped: bool = False,
    comparison_expression: str | None = None,
    corrected_answer: str | None = None,
) -> dict[str, Any]:
    expired_session = await _expire_task_quick_session(conn, task)
    if expired_session:
        return {
            "error": "session expired",
            "task_id": task["id"],
            "session": expired_session,
        }
    now = datetime.now(timezone.utc)
    progress_result = await conn.execute(
        "SELECT * FROM progress WHERE word_id = %s FOR UPDATE", (task["word_id"],)
    )
    progress = await progress_result.fetchone()
    expected_data = _json_object(task["expected"])
    card = _json_object(expected_data.get("card_snapshot") or task["card"])
    objective = task.get("objective") or "recall"
    if task.get("session_kind") == "context":
        objective = "contrast" if objective == "contrast" else "free_expression"
    assisted = bool(task.get("assistance_level") or task.get("answer_disclosed"))
    if task.get("session_id"):
        exposed = await db.fetch_one(
            conn,
            """SELECT id FROM tasks
            WHERE session_id = %s AND word_id = %s AND id <> %s
              AND (assistance_level > 0 OR answer_disclosed OR objective = 'target_usage')
            LIMIT 1""",
            (task["session_id"], task["word_id"], task["id"]),
        )
        assisted = assisted or exposed is not None
    early = bool(
        task.get("session_kind") == "quick"
        and progress
        and progress["due_at"]
        and progress["due_at"] > now
    )
    decision = (
        "partial" if correct and quality == 3 else "accepted" if correct else "rejected"
    )
    if decision == "partial":
        note = grading.spelling_correction_note(answer, corrected_answer) or note
    outcome = grading.outcome(
        decision,
        response_mode=task["response_mode"],
        objective=objective,
        target_reproduced=target_reproduced,
        task_valid=task_valid,
        assisted=assisted,
        skipped=skipped,
        early_review=early,
    )
    quality = outcome.quality
    apply_srs = outcome.neutral_reason is None
    if apply_srs:
        schedule = srs.review(
            reps=progress["reps"] if progress else 0,
            lapses=progress["lapses"] if progress else 0,
            ease=progress["ease"] if progress else 2.5,
            interval_days=progress["interval_days"] if progress else 0.0,
            quality=quality,
            now=now,
        )
        await conn.execute(
            """INSERT INTO progress(word_id, reps, lapses, ease, interval_days, due_at)
               VALUES (%s, %s, %s, %s, %s, %s)
               ON CONFLICT(word_id) DO UPDATE SET
                   reps = EXCLUDED.reps,
                   lapses = EXCLUDED.lapses,
                   ease = EXCLUDED.ease,
                   interval_days = EXCLUDED.interval_days,
                   due_at = EXCLUDED.due_at,
                   updated_at = now()""",
            (
                task["word_id"], schedule.reps, schedule.lapses, schedule.ease,
                schedule.interval_days, schedule.due_at,
            ),
        )
        next_review_at = schedule.due_at
        interval_days = schedule.interval_days
        stage = srs.stage(schedule.reps, schedule.interval_days)
    else:
        if progress:
            existing_due_at = progress["due_at"]
            next_review_at = (
                existing_due_at.isoformat(timespec="seconds")
                if isinstance(existing_due_at, datetime)
                else existing_due_at
            )
            interval_days = float(progress["interval_days"])
            stage = srs.stage(progress["reps"], interval_days)
        else:
            next_review_at = None
            interval_days = 0.0
            stage = 0
    verdict = {
        "answer": answer,
        "decision": decision,
        "corrected_answer": corrected_answer,
        "correct": outcome.correct,
        "quality": quality,
        "assessed": outcome.assessed,
        "neutral": not apply_srs,
        "neutral_reason": outcome.neutral_reason,
        "target_reproduced": target_reproduced,
        "comparison_expression": comparison_expression,
        "task_valid": task_valid,
        "objective": objective,
        "blocks_session": not apply_srs
        and (not early or outcome.neutral_reason != "practice"),
        "srs_action": "review" if apply_srs else "neutral",
        "expected": expected,
        "note": note,
        "grader_feedback": grader_feedback,
        "grading_source": grading_source,
        "answer_evaluation_id": evaluation_id,
        "next_review_at": next_review_at,
        "interval_days": interval_days,
        "stage": stage,
    }
    await conn.execute(
        """UPDATE tasks SET status = 'answered', answered_at = now(), answer = %s,
               correct = %s, verdict = %s WHERE id = %s""",
        (answer, correct, Jsonb(verdict), task["id"]),
    )
    if not task_valid:
        await conn.execute("""INSERT INTO issue_reports(user_id,word_id,task_id,category,reason,card_snapshot,task_snapshot)
            SELECT %s,%s,t.id,'grading',%s,%s,to_jsonb(t) FROM tasks t WHERE t.id=%s
            ON CONFLICT (user_id,task_id) WHERE status='open' AND task_id IS NOT NULL DO NOTHING""",
            (task["user_id"],task["word_id"],grader_feedback or note or "Проверка задания требует разбора",Jsonb(card),task["id"]))
    if apply_srs:
        await conn.execute(
            """INSERT INTO reviews(
                   user_id, word_id, deck_id, task_id, task_type, answer, correct, quality,
                   grading_source, answer_evaluation_id, grader_feedback
               ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)""",
            (
                task["user_id"], task["word_id"], task["deck_id"], task["id"],
                task["type"], answer, correct, quality, grading_source, evaluation_id,
                grader_feedback,
            ),
        )
    session_complete = False
    session_answered_count: int | None = None
    session_correct_count: int | None = None
    session_assessed_count: int | None = None
    if task["session_id"]:
        updated = await conn.execute(
            """UPDATE sessions SET
                   answered_count = answered_count + 1,
                   assessed_count = assessed_count + %s,
                   correct_count = correct_count + %s,
                   last_activity_at = now()
               WHERE id = %s AND user_id = %s AND status = 'open'
               RETURNING *""",
            (
                int(outcome.assessed),
                int(correct and outcome.assessed),
                task["session_id"],
                task["user_id"],
            ),
        )
        session = await updated.fetchone()
        if session:
            session_answered_count = session["answered_count"]
            session_correct_count = session["correct_count"]
            session_assessed_count = session["assessed_count"]
        if session and session["target_count"] is not None:
            session_complete = session["answered_count"] >= session["target_count"]
            if session_complete:
                await conn.execute(
                    "UPDATE sessions SET status = 'completed', ended_at = now() WHERE id = %s",
                    (task["session_id"],),
                )
    visible_word = display_card_lemma(card, task["lemma"])
    result = {
        **verdict,
        "task_id": task["id"],
        "can_compare": bool(comparison_expression)
        and decision == "accepted"
        and outcome.neutral_reason == "alternative"
        and task["answer_language"] == task["language"],
        "word": visible_word,
        "kind": card.get("kind", "other"),
        "government": card.get("government", ""),
        "translation": card.get("translation", ""),
        "example": expected_data.get("reference_answer", "")
        if task["type"] == "context_llm"
        else card.get("example", ""),
        "next_review_at": next_review_at,
        "interval_days": interval_days,
        "stage": verdict["stage"],
        "session_complete": session_complete,
        "session_answered_count": session_answered_count,
        "session_correct_count": session_correct_count,
        "session_assessed_count": session_assessed_count,
    }
    tense_strip = short_verb_tense_strip(card)
    if tense_strip:
        result["tense_strip"] = tense_strip
    if task["type"] == "context_llm":
        result["context_explanation"] = expected_data.get("explanation_ru", "")
        result["practice_only"] = True
    return result


def _evaluation_context(task: dict[str, Any]) -> dict[str, Any]:
    payload = _json_object(task["payload"])
    expected = _json_object(task["expected"])
    card = _json_object(expected.get("card_snapshot") or task["card"])
    visible_word = display_card_lemma(card, task["lemma"])
    if card.get("kind") in {"noun", "verb_prep"}:
        card["lemma"] = visible_word
    return {
        "language": task["language"],
        "answer_language": task["answer_language"],
        "exercise_type": task["type"],
        "prompt": payload.get("prompt", ""),
        "objective": task.get("objective") or "recall",
        "visible_constraints": _json_object(task.get("visible_constraints")),
        "options": payload.get("options") or [],
        "hint": payload.get("hint"),
        "requirements": {
            "response_mode": task["response_mode"],
            "grading_policy": task["grading_policy"],
        },
        "expected": _json_object(task["expected"]),
        "word": visible_word,
        "card": card,
    }


async def begin_answer_submission(
    database: db.Database, user_id: int, task_id: str, answer: str
) -> dict[str, Any]:
    async with database.connection() as conn:
        async with conn.transaction():
            task = await _locked_task(conn, user_id, task_id)
            if not task:
                return {"error": "exercise expired", "task_id": task_id}
            expired_session = await _expire_task_quick_session(conn, task)
            if expired_session:
                return {
                    "error": "session expired",
                    "task_id": task_id,
                    "session": expired_session,
                }
            if _expired(task):
                if task["status"] == "open":
                    await conn.execute(
                        "UPDATE tasks SET status = 'voided', voided_at = now() WHERE id = %s",
                        (task_id,),
                    )
                return {"error": "exercise expired", "task_id": task_id}
            pending = await db.fetch_one(
                conn,
                """SELECT * FROM answer_evaluations
                   WHERE task_id = %s AND status = 'pending' FOR UPDATE""",
                (task_id,),
            )
            if pending:
                return {
                    "task_id": task_id,
                    "pending": True,
                    "in_progress": True,
                    "evaluation_id": pending["id"],
                }
            expected_data = _json_object(task["expected"])
            if task["response_mode"] == "choice" and answer.strip().isdigit():
                options = _json_object(task["payload"]).get("options") or []
                index = int(answer.strip()) - 1
                if 0 <= index < len(options):
                    answer = str(options[index])
            checked = GENERATORS[task["type"]].check(expected_data, answer)
            if task["grading_policy"] == "tutor_on_mismatch" and not checked.correct:
                context = _evaluation_context(task)
                slip = quick_check.check(context, answer)
                if slip and slip.decision == "partial":
                    slip = quick_check.check(
                        context, answer,
                        known_words=await quick_check.known_words(conn, user_id),
                    )
                if slip:
                    return await _commit_review(
                        conn,
                        task,
                        answer=answer,
                        correct=slip.decision != "rejected",
                        quality={"accepted": 5, "partial": 3, "rejected": 1}[slip.decision],
                        expected=checked.expected,
                        note=slip.feedback_ru,
                        grading_source="deterministic",
                        corrected_answer=slip.corrected_answer,
                    )
                evaluation_id = uuid.uuid4().hex
                await conn.execute(
                    """INSERT INTO answer_evaluations(
                           id, task_id, user_id, answer, answer_hash,
                           deterministic_result, context
                       ) VALUES (%s, %s, %s, %s, %s, %s, %s)""",
                    (
                        evaluation_id, task_id, user_id, answer,
                        grading.answer_hash(answer),
                        Jsonb(
                            {
                                "correct": checked.correct,
                                "quality": checked.quality,
                                "expected": checked.expected,
                                "note": checked.note,
                            }
                        ),
                        Jsonb(context),
                    ),
                )
                return {
                    "task_id": task_id,
                    "pending": True,
                    "evaluation_id": evaluation_id,
                    "answer": answer,
                    "context": context,
                }
            return await _commit_review(
                conn,
                task,
                answer=answer,
                correct=checked.correct,
                quality=checked.quality,
                expected=checked.expected,
                note=checked.note,
                grading_source="deterministic",
            )


async def submit_answer(
    database: db.Database, user_id: int, task_id: str, answer: str
) -> dict[str, Any]:
    """Compatibility entry point; free-text mismatches now return a pending evaluation."""
    return await begin_answer_submission(database, user_id, task_id, answer)


async def finalize_tutor_evaluation(
    database: db.Database,
    user_id: int,
    evaluation_id: str,
    *,
    decision: str,
    feedback: str,
    model: str,
    target_reproduced: bool = True,
    task_valid: bool = True,
    comparison_expression: str | None = None,
    corrected_answer: str | None = None,
) -> dict[str, Any]:
    quality_by_decision = {"accepted": 5, "partial": 3, "rejected": 1}
    if decision not in quality_by_decision:
        raise ValueError("unsupported tutor decision")
    async with database.connection() as conn:
        async with conn.transaction():
            evaluation = await db.fetch_one(
                conn,
                """SELECT id, task_id FROM answer_evaluations
                   WHERE id = %s AND user_id = %s""",
                (evaluation_id, user_id),
            )
            if not evaluation:
                return {"stale": True, "evaluation_id": evaluation_id}
            task = await _locked_task(conn, user_id, evaluation["task_id"])
            result = await conn.execute(
                """SELECT * FROM answer_evaluations
                   WHERE id = %s AND user_id = %s FOR UPDATE""",
                (evaluation_id, user_id),
            )
            evaluation = await result.fetchone()
            if not evaluation or evaluation["status"] != "pending":
                return {"stale": True, "evaluation_id": evaluation_id}
            if task and await _expire_task_quick_session(conn, task):
                await conn.execute(
                    """UPDATE answer_evaluations SET status = 'discarded', finished_at = now()
                       WHERE id = %s""",
                    (evaluation_id,),
                )
                return {"stale": True, "evaluation_id": evaluation_id}
            if not task or _expired(task):
                await conn.execute(
                    """UPDATE answer_evaluations SET status = 'discarded', finished_at = now()
                       WHERE id = %s""",
                    (evaluation_id,),
                )
                return {"stale": True, "evaluation_id": evaluation_id}
            quality = quality_by_decision[decision]
            expected_data = _json_object(task["expected"])
            canonical = GENERATORS[task["type"]].check(expected_data, "").expected
            if decision == "partial" and corrected_answer:
                corrected = GENERATORS[task["type"]].check(
                    expected_data, corrected_answer
                )
                if corrected.correct:
                    # A correction to the target is evidence of attempting that word,
                    # even if the model inconsistently tagged it as an alternative.
                    target_reproduced = True
                    comparison_expression = None
            verdict = await _commit_review(
                conn,
                task,
                answer=evaluation["answer"],
                correct=decision != "rejected",
                quality=quality,
                expected=canonical,
                note=feedback[:500],
                grading_source="tutor",
                evaluation_id=evaluation_id,
                grader_feedback=feedback[:500],
                target_reproduced=target_reproduced,
                task_valid=task_valid,
                comparison_expression=comparison_expression,
                corrected_answer=corrected_answer,
            )
            if verdict.get("error"):
                await conn.execute(
                    "UPDATE answer_evaluations SET status = 'discarded', finished_at = now() WHERE id = %s",
                    (evaluation_id,),
                )
                return {"stale": True, "evaluation_id": evaluation_id}
            await conn.execute(
                """UPDATE answer_evaluations SET status = 'succeeded', decision = %s,
                   quality = %s, feedback = %s, model = %s, target_reproduced = %s,
                   defect_type = %s, srs_action = %s, finished_at = now() WHERE id = %s""",
                (
                    decision,
                    verdict["quality"],
                    feedback[:500],
                    model,
                    target_reproduced,
                    "" if task_valid else "ambiguous_task",
                    verdict["srs_action"],
                    evaluation_id,
                ),
            )
            return verdict


async def fail_tutor_evaluation(
    database: db.Database,
    user_id: int,
    evaluation_id: str,
    *,
    error: str,
    model: str,
) -> dict[str, Any] | None:
    async with database.connection() as conn:
        result = await conn.execute(
            """UPDATE answer_evaluations
               SET status = 'failed', error = %s, model = %s, finished_at = now()
               WHERE id = %s AND user_id = %s AND status = 'pending'
               RETURNING *""",
            (error[:1000], model, evaluation_id, user_id),
        )
        return await result.fetchone()


async def evaluation_for_retry(
    database: db.Database, user_id: int, evaluation_id: str
) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn,
            """SELECT * FROM answer_evaluations
               WHERE id = %s AND user_id = %s AND status = 'failed'""",
            (evaluation_id, user_id),
        )


async def retry_tutor_evaluation(
    database: db.Database, user_id: int, evaluation_id: str
) -> dict[str, Any]:
    evaluation = await evaluation_for_retry(database, user_id, evaluation_id)
    if not evaluation:
        return {"error": "evaluation unavailable", "evaluation_id": evaluation_id}
    return await begin_answer_submission(
        database, user_id, evaluation["task_id"], evaluation["answer"]
    )


async def skip_task(
    database: db.Database, user_id: int, task_id: str
) -> dict[str, Any]:
    """Only the caller that closes an open task may advance the session."""
    async with database.connection() as conn:
        async with conn.transaction():
            task = await _locked_task(conn, user_id, task_id)
            if task:
                expired = await _expire_task_quick_session(conn, task)
                if expired:
                    return {"error": "session expired", "session": expired}
            if not task or _expired(task):
                return {"error": "exercise expired", "task_id": task_id}
            await conn.execute(
                """UPDATE answer_evaluations SET status = 'discarded',
                finished_at = now(), error = 'skipped' WHERE task_id = %s AND status = 'pending'""",
                (task_id,),
            )
            canonical = (
                GENERATORS[task["type"]]
                .check(_json_object(task["expected"]), "")
                .expected
            )
            return await _commit_review(
                conn,
                task,
                answer="",
                correct=False,
                quality=0,
                expected=canonical,
                grading_source="learner_override",
                skipped=True,
                target_reproduced=False,
            )


async def override_answer_incorrect(
    database: db.Database, user_id: int, task_id: str
) -> dict[str, Any]:
    """Old Telegram callbacks labelled 'Дальше без оценки' must remain neutral."""
    return await skip_task(database, user_id, task_id)


async def get_open_task(database: db.Database, user_id: int) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn,
            """SELECT id AS task_id, type, payload, word_id, session_id, response_mode,
                      answer_language, grading_policy, created_at, expires_at
               FROM tasks WHERE user_id = %s AND status = 'open' AND expires_at > now()""",
            (user_id,),
        )


async def task_context(
    database: db.Database, user_id: int, task_id: str
) -> dict[str, Any] | None:
    async with database.connection() as conn:
        row = await db.fetch_one(
            conn,
            """SELECT t.*, w.lemma, w.language, w.card FROM tasks t JOIN words w ON w.id = t.word_id
               WHERE t.id = %s AND t.user_id = %s""",
            (task_id, user_id),
        )
    if not row:
        return None
    expected = _json_object(row["expected"])
    card = _json_object(expected.get("card_snapshot") or row["card"])
    visible_word = display_card_lemma(card, row["lemma"])
    if card.get("kind") in {"noun", "verb_prep"}:
        card["lemma"] = visible_word
    output = {
        "task_id": row["id"],
        "word_id": row["word_id"],
        "status": row["status"],
        "type": row["type"],
        "objective": row.get("objective"),
        "language": row["language"],
        "response_mode": row["response_mode"],
        "answer_language": row["answer_language"],
        "grading_policy": row["grading_policy"],
        "payload": _json_object(row["payload"]),
        "word": visible_word,
        "card": card,
        "answer": row["answer"],
        "verdict": _json_object(row["verdict"]) if row["verdict"] else None,
    }
    if row["status"] == "answered":
        output["expected"] = _json_object(row["expected"])
    return output


async def sweep_expired(database: db.Database) -> int:
    async with database.connection() as conn:
        async with conn.transaction():
            failed = await conn.execute(
                """UPDATE answer_evaluations SET status = 'failed',
                          error = 'grading attempt timed out', finished_at = now()
                   WHERE status = 'pending' AND created_at < now() - interval '10 minutes'"""
            )
            expired = await conn.execute(
                """UPDATE tasks SET status = 'voided', voided_at = now()
                   WHERE status = 'open' AND expires_at <= now()"""
            )
            return failed.rowcount + expired.rowcount


async def start_session(
    database: db.Database,
    user_id: int,
    *,
    kind: str,
    deck_id: int | None = None,
    target_count: int | None = None,
    comparison: dict[str, Any] | None = None,
) -> dict[str, Any]:
    if kind not in {"micro", "long", "quick", "context"}:
        raise ValueError("session kind must be micro, long, quick, or context")
    if kind == "micro" and target_count is None:
        target_count = 5
    session_id = uuid.uuid4().hex[:16]
    async with database.connection() as conn:
        async with conn.transaction():
            await conn.execute("SELECT id FROM users WHERE id = %s FOR UPDATE", (user_id,))
            if deck_id is not None:
                deck_result = await conn.execute(
                    """SELECT id FROM decks
                       WHERE id = %s AND user_id = %s AND NOT is_archive""",
                    (deck_id, user_id),
                )
                if not await deck_result.fetchone():
                    raise ValueError("session deck must be an active learner-owned deck")
            if comparison:
                if (
                    kind != "context"
                    or not isinstance(comparison.get("alternative"), str)
                    or not 1 <= len(comparison["alternative"].strip()) <= 500
                ):
                    raise ValueError(
                        "comparison requires a context session and a short alternative"
                    )
                target = await _row_by_query(
                    conn,
                    user_id=user_id,
                    word_id=comparison.get("word_id"),
                    word_query=None,
                    language=None,
                )
                if not target or (deck_id is not None and target["deck_id"] != deck_id):
                    raise ValueError(
                        "comparison word must be active and belong to the learner and deck"
                    )
                if comparison.get("source_task_id"):
                    existing = await db.fetch_one(
                        conn,
                        """SELECT id FROM sessions
                           WHERE user_id = %s AND comparison->>'source_task_id' = %s
                             AND status IN ('open', 'completed') LIMIT 1""",
                        (user_id, comparison["source_task_id"]),
                    )
                    if existing:
                        return {"already_active": True, "id": existing["id"]}
            await conn.execute(
                """UPDATE sessions SET status = 'stopped', ended_at = now()
                   WHERE user_id = %s AND status = 'open'""",
                (user_id,),
            )
            await conn.execute(
                """UPDATE tasks SET status = 'voided', voided_at = now()
                   WHERE user_id = %s AND status = 'open'""",
                (user_id,),
            )
            result = await conn.execute(
                """INSERT INTO sessions(id, user_id, kind, deck_id, target_count, comparison)
                   VALUES (%s, %s, %s, %s, %s, %s) RETURNING *""",
                (
                    session_id,
                    user_id,
                    kind,
                    deck_id,
                    target_count,
                    Jsonb(comparison) if comparison else None,
                ),
            )
            return await result.fetchone()


async def get_open_session(database: db.Database, user_id: int) -> dict[str, Any] | None:
    async with database.connection() as conn:
        return await db.fetch_one(
            conn, "SELECT * FROM sessions WHERE user_id = %s AND status = 'open'", (user_id,)
        )


async def stop_session(
    database: db.Database, user_id: int, *, session_id: str | None = None
) -> dict[str, Any] | None:
    async with database.connection() as conn:
        async with conn.transaction():
            await conn.execute(
                "SELECT id FROM users WHERE id = %s FOR UPDATE", (user_id,)
            )
            result = await conn.execute(
                """UPDATE sessions SET status = 'stopped', ended_at = now()
                   WHERE user_id = %s AND status = 'open' AND (%s::text IS NULL OR id = %s) RETURNING *""",
                (user_id, session_id, session_id),
            )
            session = await result.fetchone()
            await conn.execute(
                """UPDATE tasks SET status = 'voided', voided_at = now()
                   WHERE user_id = %s AND status = 'open' AND (%s::text IS NULL OR session_id = %s)""",
                (user_id, session_id, session_id),
            )
            return session


async def close_idle_sessions(database: db.Database) -> int:
    cutoff = datetime.now(timezone.utc) - SESSION_IDLE_TTL
    quick_cutoff = datetime.now(timezone.utc) - QUICK_SESSION_TTL
    async with database.connection() as conn:
        async with conn.transaction():
            result = await conn.execute(
                """UPDATE sessions SET status = 'expired', ended_at = now()
                   WHERE status = 'open'
                     AND (last_activity_at < %s OR (kind = 'quick' AND created_at <= %s))
                   RETURNING user_id""",
                (cutoff, quick_cutoff),
            )
            rows = await result.fetchall()
            if rows:
                await conn.execute(
                    """UPDATE tasks SET status = 'voided', voided_at = now()
                       WHERE status = 'open' AND user_id = ANY(%s)""",
                    ([row["user_id"] for row in rows],),
                )
            return len(rows)


async def claim_push(
    database: db.Database, user_id: int, *, now: datetime | None = None, limit: int = 5
) -> dict[str, Any] | None:
    return await reminders.claim_due_delivery(database, user_id, now=now)


async def mark_delivery_sent(
    database: db.Database, delivery_id: int, telegram_message_id: int
) -> None:
    async with database.connection() as conn:
        await conn.execute(
            """UPDATE deliveries SET status = 'sent', telegram_message_id = %s, sent_at = now()
               WHERE id = %s AND status = 'claimed'""",
            (telegram_message_id, delivery_id),
        )


async def mark_delivery_failed(
    database: db.Database, delivery_id: int, error: str, *, release: bool = False
) -> None:
    async with database.connection() as conn:
        await conn.execute(
            """UPDATE deliveries SET status = %s, error = %s
               WHERE id = %s AND status = 'claimed'""",
            ("released" if release else "failed", error[:1000], delivery_id),
        )


async def claim_digest(
    database: db.Database, user_id: int, run_date: str, payload: dict[str, Any]
) -> dict[str, Any] | None:
    """Claim one weekly digest per learner/date across overlaps and restarts."""
    key = f"digest:{user_id}:{run_date}"
    async with database.connection() as conn:
        result = await conn.execute(
            """INSERT INTO deliveries(user_id, kind, idempotency_key, payload, claimed_at)
               VALUES (%s, 'digest', %s, %s, now())
               ON CONFLICT(idempotency_key) DO NOTHING RETURNING *""",
            (user_id, key, Jsonb(payload)),
        )
        return await result.fetchone()


async def list_due(database: db.Database, user_id: int, limit: int = 20) -> list[dict[str, Any]]:
    async with database.connection() as conn:
        return await _candidate_rows(conn, user_id=user_id, queue="due", limit=limit)


async def history(
    database: db.Database, user_id: int, *, word_id: int | None = None, limit: int = 100
) -> list[dict[str, Any]]:
    word_clause = " AND r.word_id = %s" if word_id is not None else ""
    params: list[Any] = [user_id]
    if word_id is not None:
        params.append(word_id)
    params.append(limit)
    async with database.connection() as conn:
        return await db.fetch_all(
            conn,
            """SELECT r.*, w.lemma FROM reviews r JOIN words w ON w.id = r.word_id
               WHERE r.user_id = %s"""
            + word_clause
            + " ORDER BY r.created_at DESC LIMIT %s",
            tuple(params),
        )


async def stats(
    database: db.Database,
    user_id: int,
    *,
    deck_id: int | None = None,
    days: int = 7,
    now: datetime | None = None,
) -> dict[str, Any]:
    return await statistics.stats(
        database, user_id, deck_id=deck_id, days=days, now=now
    )
