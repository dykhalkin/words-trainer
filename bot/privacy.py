"""The learner's choice whether their tutor conversations may be reviewed."""

from __future__ import annotations

from typing import Any

from aiogram import Router
from aiogram.filters import Command
from aiogram.filters.callback_data import CallbackData
from aiogram.types import CallbackQuery, InlineKeyboardButton, InlineKeyboardMarkup, Message

from vocab import db, tutor_review

router = Router(name="privacy")


class TutorReviewCallback(CallbackData, prefix="tutorreview"):
    allow: bool


def privacy_text(allowed: bool) -> str:
    return (
        "Help improve the tutor\n\n"
        "If you agree, the owner of this service and an AI model may read your future "
        "conversations with the tutor to find its mistakes. Your account name, email addresses, "
        "links and long numbers are hidden first. Other things you say about yourself stay "
        "readable.\n\n"
        "This is optional, and everything works the same without it. If you stop, your "
        "conversations are no longer included in reviews.\n\n"
        f"Now: {'allowed' if allowed else 'not allowed'}"
    )


def privacy_keyboard(allowed: bool) -> InlineKeyboardMarkup:
    text = "Stop" if allowed else "Allow"
    data = TutorReviewCallback(allow=not allowed).pack()
    return InlineKeyboardMarkup(
        inline_keyboard=[[InlineKeyboardButton(text=text, callback_data=data)]]
    )


@router.message(Command("privacy"))
async def show_privacy(message: Message, learner: dict[str, Any]) -> None:
    allowed = learner["tutor_review_since"] is not None
    await message.answer(privacy_text(allowed), reply_markup=privacy_keyboard(allowed))


@router.callback_query(TutorReviewCallback.filter())
async def change_privacy(
    callback: CallbackQuery,
    callback_data: TutorReviewCallback,
    database: db.Database,
    learner: dict[str, Any],
) -> None:
    allowed = callback_data.allow
    await tutor_review.set_permission(database, learner["id"], allowed)
    await callback.answer("Thank you!" if allowed else "Stopped")
    if isinstance(callback.message, Message):
        await callback.message.edit_text(
            privacy_text(allowed), reply_markup=privacy_keyboard(allowed)
        )
