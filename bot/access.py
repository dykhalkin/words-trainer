"""Owner approval of new learners, and connecting the iPhone app."""

from __future__ import annotations

import logging
from typing import Any
from zoneinfo import ZoneInfo

from aiogram import Bot, Router
from aiogram.filters import Command
from aiogram.types import CallbackQuery, Message, User

from vocab import access, db

from .keyboards import (
    AppAccessCallback,
    LearnerAccessCallback,
    app_access_keyboard,
    app_code_keyboard,
    learner_access_keyboard,
)

router = Router(name="access")
logger = logging.getLogger(__name__)

WAITING_TEXT = (
    "This is a private vocabulary trainer. Your request was sent to the owner. "
    "You will get a message here once it is approved."
)
WELCOME_TEXT = (
    "You're in! You have one empty deck, “My words”. Tell me here which words you want to "
    "learn and I'll suggest cards.\n\n"
    "/practice – start learning\n/howto – how it works\n/app – connect the iPhone app"
)


async def handle_stranger(
    bot: Bot, database: db.Database, owner_chat_id: int, chat_id: int, user: User | None
) -> None:
    """Someone without access pressed Start: ask the owner, and give no service."""
    name = user.full_name if user else ""
    username = user.username if user else None
    state = await access.request_access(database, chat_id, name, username)
    if state == "closed":
        return
    if state == "new":
        who = " ".join(name.split())[:40] + (f" (@{username})" if username else "")
        try:
            await bot.send_message(
                owner_chat_id,
                f"New access request\n{who}\nTelegram ID: {chat_id}",
                reply_markup=learner_access_keyboard(chat_id, "approve", "decline"),
            )
        except Exception:
            # The owner never saw it, so let the person's next Start ask again.
            await access.drop_request(database, chat_id)
            raise
    await bot.send_message(chat_id, WAITING_TEXT)


@router.callback_query(LearnerAccessCallback.filter())
async def learner_access_action(
    callback: CallbackQuery,
    callback_data: LearnerAccessCallback,
    database: db.Database,
    learner: dict[str, Any],
    bot: Bot,
    owner_chat_id: int,
) -> None:
    if learner["chat_id"] != owner_chat_id or not isinstance(callback.message, Message):
        await callback.answer()
        return
    chat_id, action = callback_data.chat_id, callback_data.action
    if action == "approve":
        person = await access.approve_request(database, chat_id)
        result, buttons = "Approved", ("block",)
    elif action == "decline":
        person = await access.decline_request(database, chat_id)
        result, buttons = "Declined", ("approve",)
    elif action in {"block", "unblock"} and chat_id != owner_chat_id:
        person = await access.set_blocked_by_chat(database, chat_id, action == "block")
        result, buttons = (
            ("Blocked", ("unblock",)) if action == "block" else ("Approved", ("block",))
        )
    else:
        person = None
    if not person:
        await callback.answer("Already handled")
        return
    await callback.answer(result)
    await callback.message.edit_text(
        f"{result}: {person['name']}\nTelegram ID: {chat_id}",
        reply_markup=learner_access_keyboard(chat_id, *buttons),
    )
    if action == "approve":
        try:
            await bot.send_message(chat_id, WELCOME_TEXT)
        except Exception:
            logger.exception("welcome message failed")


def app_access_text(
    devices: list[dict[str, Any]], timezone: str, install_url: str | None = None
) -> str:
    install = f"Install AiLang: {install_url}" if install_url else "Install and open AiLang."
    lines = [
        "AiLang for iPhone",
        "",
        f"1. {install}",
        "2. On its first screen, tap “Demo data”.",
        "3. Tap “Get code” below and enter the code in the app.",
        "",
        "The app and this bot share your words and progress.",
    ]
    if devices:
        zone = ZoneInfo(timezone)
        lines += ["", "Connected devices:"]
        for device in devices:
            line = f"• {device['name']}, since {device['created_at'].astimezone(zone):%d.%m.%Y}"
            if device["last_used_at"]:
                line += f", last used {device['last_used_at'].astimezone(zone):%d.%m %H:%M}"
            lines.append(line)
    return "\n".join(lines)


async def _view(
    database: db.Database, learner: dict[str, Any], install_url: str | None
) -> tuple[str, Any]:
    devices = await access.list_devices(database, learner["id"])
    return app_access_text(devices, learner["timezone"], install_url), app_access_keyboard(devices)


@router.message(Command("app"))
async def show_app_access(
    message: Message,
    database: db.Database,
    learner: dict[str, Any],
    app_install_url: str | None = None,
) -> None:
    text, keyboard = await _view(database, learner, app_install_url)
    await message.answer(text, reply_markup=keyboard)


@router.callback_query(AppAccessCallback.filter())
async def app_access_action(
    callback: CallbackQuery,
    callback_data: AppAccessCallback,
    database: db.Database,
    learner: dict[str, Any],
    app_install_url: str | None = None,
) -> None:
    if not isinstance(callback.message, Message):
        await callback.answer()
        return
    if callback_data.action == "code":
        code = await access.create_code(database, learner["id"])
        await callback.answer()
        await callback.message.answer(
            f"Your app code: {code}\n\n"
            "It works once, for the next 10 minutes. Don't share it: "
            "it gives access to your account.",
            reply_markup=app_code_keyboard(code),
        )
        return
    removed = await access.revoke_device(database, learner["id"], callback_data.device_id)
    await callback.answer("Device disconnected" if removed else "Already disconnected")
    text, keyboard = await _view(database, learner, app_install_url)
    await callback.message.edit_text(text, reply_markup=keyboard)
