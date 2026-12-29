"""Copy finished ElevenLabs conversations into our database before ElevenLabs deletes them."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

import httpx

from vocab import db, tutor_review

BASE_URL = "https://api.elevenlabs.io/v1/convai"
ROLES = {"agent": "tutor", "user": "learner"}


def transcript_from(detail: dict[str, Any]) -> list[dict[str, Any]]:
    return [
        {"role": ROLES[turn["role"]], "text": turn["message"], "at": turn["time_in_call_secs"]}
        for turn in detail["transcript"]
        if turn["role"] in ROLES and turn.get("message")
    ]


async def import_conversations(
    database: db.Database,
    learner: dict[str, Any],
    *,
    api_key: str,
    agent_id: str,
    talk_agent_id: str | None = None,
    min_seconds: int = 30,
    transport: httpx.AsyncBaseTransport | None = None,
) -> dict[str, int]:
    """Only for an agent that this one learner talks to: ElevenLabs does not know who called."""
    if learner["tutor_review_since"] is None:
        raise PermissionError("this learner has not allowed reviews of tutor conversations")
    if agent_id == talk_agent_id:
        raise PermissionError("learners share the Talk agent; its calls are saved by themselves")
    counts = {"saved": 0, "already_saved": 0, "skipped": 0}
    async with httpx.AsyncClient(
        headers={"xi-api-key": api_key}, timeout=30, transport=transport
    ) as client:

        async def get(path: str, **params: Any) -> dict[str, Any]:
            response = await client.get(BASE_URL + path, params=params)
            response.raise_for_status()
            return dict(response.json())

        cursor: str | None = None
        while True:
            page = await get(
                "/conversations", agent_id=agent_id, page_size=100,
                **({"cursor": cursor} if cursor else {}),
            )
            for item in page["conversations"]:
                started = datetime.fromtimestamp(item["start_time_unix_secs"], timezone.utc)
                if (
                    item["status"] != "done"
                    or item["call_duration_secs"] < min_seconds
                    or started < learner["tutor_review_since"]
                ):
                    counts["skipped"] += 1
                    continue
                detail = await get(f"/conversations/{item['conversation_id']}")
                saved = await tutor_review.save_conversation(
                    database, learner["id"], provider="elevenlabs",
                    external_id=item["conversation_id"],
                    version=str(detail.get("version_id") or "unknown"),
                    started_at=started, duration_seconds=item["call_duration_secs"],
                    transcript=transcript_from(detail),
                )
                counts["saved" if saved else "already_saved"] += 1
            cursor = page.get("next_cursor")
            if not page.get("has_more") or not cursor:
                return counts
