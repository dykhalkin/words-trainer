"""Request limits for an API that can be reached from the internet."""

from __future__ import annotations

import time
from collections import deque

from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send

PAIR_PATH = "/api/v1/pair"
MAX_BODY_BYTES = 5 * 1024 * 1024  # A long offline queue is far below this.
REQUESTS_PER_MINUTE = 300
FAILED_CODES = 10
FAILED_CODES_TOTAL = 2000
FAILURE_WINDOW = 600.0


class RateCounter:
    def __init__(self, limit: int, window: float) -> None:
        self.limit, self.window = limit, window
        self._hits: dict[str, deque[float]] = {}

    def _recent(self, key: str, now: float) -> deque[float]:
        hits = self._hits.get(key, deque())
        while hits and hits[0] <= now - self.window:
            hits.popleft()
        return hits

    def full(self, key: str) -> bool:
        return len(self._recent(key, time.monotonic())) >= self.limit

    def add(self, key: str) -> None:
        now = time.monotonic()
        if len(self._hits) > 10_000:
            self._hits = {k: v for k, v in self._hits.items() if self._recent(k, now)}
        self._hits.setdefault(key, deque()).append(now)


def client_address(scope: Scope) -> str:
    peer = (scope.get("client") or ("unknown", 0))[0]
    # Only the local proxy (Tailscale) may name the real client.
    if peer in {"127.0.0.1", "::1"}:
        for name, value in scope["headers"]:
            if name == b"x-forwarded-for":
                return value.decode("latin-1").split(",")[-1].strip() or peer
    return peer


class RequestLimits:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app
        self.requests = RateCounter(REQUESTS_PER_MINUTE, 60.0)
        self.failed_codes = RateCounter(FAILED_CODES, FAILURE_WINDOW)
        self.failed_codes_total = RateCounter(FAILED_CODES_TOTAL, FAILURE_WINDOW)

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        client = client_address(scope)
        pairing = scope["path"] == PAIR_PATH
        if self.requests.full(client) or (
            pairing and (self.failed_codes.full(client) or self.failed_codes_total.full("all"))
        ):
            await JSONResponse({"error": "too_many_requests"}, status_code=429)(scope, receive, send)
            return
        self.requests.add(client)

        body = bytearray()
        more = True
        while more:
            message = await receive()
            if message["type"] == "http.disconnect":
                return
            body += message.get("body", b"")
            more = message.get("more_body", False)
            if len(body) > MAX_BODY_BYTES:
                await JSONResponse({"error": "too_large"}, status_code=413)(scope, receive, send)
                return
        delivered = False

        async def replay() -> Message:
            nonlocal delivered
            if delivered:
                return await receive()
            delivered = True
            return {"type": "http.request", "body": bytes(body), "more_body": False}

        async def watch(message: Message) -> None:
            if pairing and message["type"] == "http.response.start" and message["status"] == 401:
                self.failed_codes.add(client)
                self.failed_codes_total.add("all")
            await send(message)

        await self.app(scope, replay, watch)
