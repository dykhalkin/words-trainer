"""Private chats of registered, unblocked learners only."""

from __future__ import annotations

import logging
from collections.abc import Awaitable, Callable
from typing import Any

from aiogram import BaseMiddleware
from aiogram.types import TelegramObject, Update

from vocab import access, db

from .access import handle_stranger

logger = logging.getLogger(__name__)


def update_chat(update: Update) -> tuple[int, str] | None:
    message = update.message or update.edited_message
    if message:
        return message.chat.id, message.chat.type
    callback = update.callback_query
    if callback and callback.message:
        return callback.message.chat.id, callback.message.chat.type
    return None


class LearnerMiddleware(BaseMiddleware):
    def __init__(self, database: db.Database, owner_chat_id: int) -> None:
        self.database = database
        self.owner_chat_id = owner_chat_id
        # Learners seen since start: only they are told about a storage failure.
        self._seen_chat_ids: set[int] = set()

    async def __call__(
        self,
        handler: Callable[[TelegramObject, dict[str, Any]], Awaitable[Any]],
        event: TelegramObject,
        data: dict[str, Any],
    ) -> Any:
        if not isinstance(event, Update):
            return await handler(event, data)
        chat = update_chat(event)
        if chat is None:
            return None
        chat_id, chat_type = chat
        if chat_type != "private":
            logger.warning("dropped unauthorized Telegram update")
            return None
        try:
            learner = await access.learner_for_chat(self.database, chat_id)
        except Exception:
            logger.exception("storage unavailable while resolving learner")
            bot = data.get("bot")
            if bot and chat_id in self._seen_chat_ids:
                await bot.send_message(chat_id, "Хранилище временно недоступно. Попробуйте позже.")
            return None
        if learner is None:
            self._seen_chat_ids.discard(chat_id)
            message = event.message
            command = ((message.text if message else None) or "").split(maxsplit=1)[:1]
            if message and command == ["/start"] and data.get("bot"):
                try:
                    await handle_stranger(
                        data["bot"], self.database, self.owner_chat_id, chat_id, message.from_user
                    )
                except Exception:
                    logger.exception("access request failed")
            else:
                logger.warning("dropped unauthorized Telegram update")
            return None
        self._seen_chat_ids.add(chat_id)
        data["learner"] = learner
        data["database"] = self.database
        return await handler(event, data)
