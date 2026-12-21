"""Free-form tutor, explanation, and staged-card confirmation handlers."""

from __future__ import annotations

import json
import logging
from typing import Any

from aiogram import F, Router
from aiogram.filters import Command
from aiogram.types import CallbackQuery, Message

from vocab import db, llm, reminders, scheduler, words, issues

from .agent import TutorService, explain_prompt
from .context import ContextExerciseService
from .drill import ask_article, finish_answer, send_task
from .grader import TutorGraderService
from .keyboards import ExplainCallback, PendingCallback, pending_keyboard
from .reminders import handle_pending_text
from .presentation import telegram_text_chunks, tutor_text

logger = logging.getLogger(__name__)
router = Router(name="chat")


def proposal_text(row: dict[str, Any]) -> str:
    raw = row["cards"]
    cards = json.loads(raw) if isinstance(raw, str) else list(raw)
    lines = [f"Предложение для колоды «{row['deck_name']}»:" ]
    for card in cards:
        prefix = "Фраза: " if card.get("kind") == "phrase" else ""
        lines.append(f"• {prefix}{card['lemma']} — {card['translation']}")
        if card.get("usage_context"):
            lines.append(f"  Ситуация: {card['usage_context']}")
        if card.get("government"):
            lines.append(f"  Управление: {card['government']}")
    for check in row.get("validation") or []:
        for warning in check.get("warnings", []):
            lines.append(f"⚠ {check['lemma']}: {warning}")
    lines.append("\nДобавить эти карточки?")
    return "\n".join(lines)


async def send_tutor_reply(
    message: Message,
    database: db.Database,
    learner: dict[str, Any],
    tutor: TutorService,
    prompt: str,
) -> None:
    if not tutor.available:
        await message.answer(
            "Преподаватель сейчас недоступен: ключ API не настроен. Тренировки работают как обычно."
        )
        return
    try:
        reply = await tutor.reply(database, learner, prompt)
    except llm.BudgetExceeded:
        await message.answer("Лимит расходов на преподавателя в этом месяце исчерпан.")
        return
    except Exception:
        logger.exception("tutor call failed")
        await message.answer("Преподаватель временно недоступен. Тренировки продолжают работать.")
        return
    for chunk in telegram_text_chunks(reply.text):
        await message.answer(tutor_text(chunk), parse_mode="HTML")
    for proposal in reply.proposals:
        row = await words.get_pending(database, learner["id"], proposal["pending_id"])
        if row:
            await message.answer(
                proposal_text(row), reply_markup=pending_keyboard(row["id"])
            )


async def _resume_training_if_needed(
    message: Message,
    database: db.Database,
    learner: dict[str, Any],
    context_generator: ContextExerciseService,
) -> None:
    if (
        not await scheduler.get_open_task(database, learner["id"])
        and await scheduler.get_open_session(database, learner["id"])
    ):
        await send_task(message, database, learner, context_generator)


async def handle_card_feedback(
    message: Message,
    database: db.Database,
    learner: dict[str, Any],
    context_generator: ContextExerciseService,
) -> bool:
    pending = await reminders.get_pending_action(database, learner["id"])
    if not pending or pending["kind"] != "card_feedback":
        return False
    payload = pending.get("payload", {})
    prompt_id = payload.get("prompt_message_id")
    if prompt_id and getattr(getattr(message, "reply_to_message", None), "message_id", None) != prompt_id:
        await message.answer("Комментарий не сохранён: ответьте на сообщение с просьбой описать проблему. /cancel — продолжить без комментария.")
        return True
    feedback = (message.text or "").strip()
    if len(feedback) < 3:
        await message.answer("Опишите, что именно неверно в карточке, чуть подробнее.")
        return True
    if len(feedback) > 2000:
        await message.answer("Комментарий слишком длинный. Сократите его до 2000 символов.")
        return True
    task_id = str(pending["payload"]["task_id"])
    if payload.get("issue_id"):
        flagged = await issues.add_note(database, learner["id"], payload["issue_id"], feedback)
    else:
        flagged = await words.save_card_feedback(database, learner["id"], task_id, reason=feedback)
    if not flagged:
        await reminders.clear_pending_action(database, learner["id"])
        await message.answer("Пометка уже обработана или контекст упражнения недоступен.")
        return True
    await reminders.clear_pending_action(database, learner["id"])
    await message.answer(
        "Комментарий сохранён до отдельного разбора. Список пометок — /issues."
    )
    await _resume_training_if_needed(message, database, learner, context_generator)
    return True


@router.message(F.text & ~F.text.startswith("/"))
async def text_answer_or_chat(
    message: Message,
    database: db.Database,
    learner: dict[str, Any],
    tutor: TutorService,
    grader: TutorGraderService,
    context_generator: ContextExerciseService,
) -> None:
    if await handle_card_feedback(
        message, database, learner, context_generator
    ):
        return
    task = await scheduler.get_open_task(database, learner["id"])
    if task:
        if await ask_article(message, database, learner, task["task_id"]):
            return
        await finish_answer(
            message,
            database,
            learner,
            task["task_id"],
            message.text or "",
            edit=False,
            grader=grader,
            context_generator=context_generator,
        )
        return
    if await handle_pending_text(message, database, learner):
        return
    await send_tutor_reply(message, database, learner, tutor, message.text or "")


@router.callback_query(ExplainCallback.filter())
async def explain(
    callback: CallbackQuery,
    callback_data: ExplainCallback,
    database: db.Database,
    learner: dict[str, Any],
    tutor: TutorService,
) -> None:
    await callback.answer()
    if not isinstance(callback.message, Message):
        return
    context = await scheduler.task_context(database, learner["id"], callback_data.task_id)
    if not context or context["status"] != "answered":
        await callback.message.answer("Контекст упражнения уже недоступен.")
        return
    await send_tutor_reply(
        callback.message,
        database,
        learner,
        tutor,
        explain_prompt(callback_data.task_id),
    )


@router.callback_query(PendingCallback.filter())
async def resolve_pending(
    callback: CallbackQuery,
    callback_data: PendingCallback,
    database: db.Database,
    learner: dict[str, Any],
) -> None:
    await callback.answer()
    if not isinstance(callback.message, Message):
        return
    try:
        if callback_data.accept:
            result = await words.commit_pending(
                database, learner["id"], callback_data.pending_id
            )
            text = f"Добавлено карточек: {result['inserted']}; уже было: {result['reused']}."
        else:
            await words.reject_pending(database, learner["id"], callback_data.pending_id)
            text = "Предложение отклонено."
    except LookupError:
        text = "Предложение уже обработано."
    await callback.message.edit_text(text, reply_markup=None)


@router.message(Command("cancel"))
async def cancel_card_feedback(message: Message, database: db.Database, learner: dict[str, Any], context_generator: ContextExerciseService) -> None:
    pending = await reminders.get_pending_action(database, learner["id"])
    if pending and pending["kind"] == "card_feedback":
        await reminders.clear_pending_action(database, learner["id"])
        await message.answer("Ввод комментария отменён. Сама пометка сохранена в /issues.")
        await _resume_training_if_needed(message, database, learner, context_generator)
    else:
        await message.answer("Нет ожидающего комментария.")
