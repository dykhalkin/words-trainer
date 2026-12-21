"""Run the Words Trainer mobile HTTP API server."""

from __future__ import annotations

import uvicorn

from .app import create_app
from .config import load_api_settings


def main() -> None:
    settings = load_api_settings()
    uvicorn.run(
        create_app(settings=settings),
        host=settings.api_host,
        port=settings.api_port,
        log_level="info",
    )


if __name__ == "__main__":
    main()
