"""Quick acceptance benchmark for any OpenAI-compatible local grader (e.g., Ollama gemma4:12b)."""

from __future__ import annotations

import asyncio
import os
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from api.config import ApiSettings
from bot.grader import TutorGraderService
from tests.support import temporary_database
from vocab import grading, words


@dataclass
class EvalCase:
    name: str
    context: dict[str, Any]
    answer: str
    expected_status: str  # correct | fits | almost_correct | not_quite


CASES = [
    EvalCase(
        name="1. Synonym -> Fits",
        context={
            "language": "de",
            "answer_language": "de",
            "exercise_type": "recall",
            "prompt": "Скажите по-немецки: доступный",
            "objective": "recall",
            "visible_constraints": {},
            "word": "zugänglich",
        },
        answer="verfügbar",
        expected_status="fits",
    ),
    EvalCase(
        name="2. Single-letter typo -> Almost correct",
        context={
            "language": "de",
            "answer_language": "de",
            "exercise_type": "recall",
            "prompt": "Скажите по-немецки: в принципе, по сути",
            "objective": "recall",
            "visible_constraints": {},
            "word": "grundsätzlich",
        },
        answer="gründsätzlich",
        expected_status="almost_correct",
    ),
    EvalCase(
        name="3. Unrelated word -> Not quite",
        context={
            "language": "de",
            "answer_language": "de",
            "exercise_type": "recall",
            "prompt": "Скажите по-немецки: постный",
            "objective": "recall",
            "visible_constraints": {},
            "word": "mager",
        },
        answer="eng",
        expected_status="not_quite",
    ),
    EvalCase(
        name="4. Missing noun article -> Not quite",
        context={
            "language": "de",
            "answer_language": "de",
            "exercise_type": "recall",
            "prompt": "Скажите по-немецки (с артиклем): влияние",
            "objective": "recall",
            "visible_constraints": {"required_shape": "with article"},
            "word": "der Einfluss",
        },
        answer="Einfluss",
        expected_status="not_quite",
    ),
    EvalCase(
        name="5. Wrong noun article -> Not quite",
        context={
            "language": "de",
            "answer_language": "de",
            "exercise_type": "recall",
            "prompt": "Скажите по-немецки (с артиклем): решение (выбор)",
            "objective": "recall",
            "visible_constraints": {"required_shape": "with article"},
            "word": "die Entscheidung",
        },
        answer="der Entscheidung",
        expected_status="not_quite",
    ),
    EvalCase(
        name="6. Cloze synonym -> Fits",
        context={
            "language": "de",
            "answer_language": "de",
            "exercise_type": "cloze",
            "prompt": "Вставь пропущенное слово: Das Dokument ist online ____.",
            "hint": "доступный",
            "objective": "recall",
            "visible_constraints": {},
            "word": "zugänglich",
        },
        answer="verfügbar",
        expected_status="fits",
    ),
]


def _status(grade: grading.AnswerGrade) -> str:
    out = grading.outcome(
        grade.decision,
        response_mode="free_text",
        objective="recall",
        target_reproduced=grade.target_reproduced,
        task_valid=grade.task_valid,
    )
    if not grade.task_valid:
        return "ungraded"
    if out.neutral_reason == "alternative":
        return "fits"
    if grade.decision == "accepted":
        return "correct"
    if grade.decision == "partial":
        return "almost_correct"
    return "not_quite"


async def main() -> int:
    base_url = os.environ.get("OPENAI_BASE_URL", "http://127.0.0.1:11434/v1")
    model = os.environ.get("GRADER_MODEL", "gemma4:12b")
    print(f"Benchmarking model={model} at {base_url}\n")

    settings = ApiSettings(
        OPENAI_BASE_URL=base_url,
        GRADER_MODEL=model,
        TUTOR_MODEL=model,
    )
    service = TutorGraderService(settings)  # type: ignore[arg-type]

    passed = 0
    async with temporary_database() as database:
        learner = await words.bootstrap_user(database, name="eval_user", chat_id=999999)
        for case in CASES:
            t0 = time.perf_counter()
            try:
                grade = await service.grade(
                    database,
                    learner,
                    context=case.context,
                    answer=case.answer,
                )
                elapsed = time.perf_counter() - t0
                actual = _status(grade)
                ok = actual == case.expected_status
                if ok:
                    passed += 1
                badge = "PASS" if ok else "DIFF"
                print(
                    f"[{badge}] {case.name} ({elapsed:.2f}s)\n"
                    f"       expected={case.expected_status} actual={actual} "
                    f"(decision={grade.decision}, target_repro={grade.target_reproduced}, valid={grade.task_valid})\n"
                    f"       corrected={grade.corrected_answer!r} compare={grade.comparison_expression!r}\n"
                    f"       feedback={grade.feedback_ru}"
                )
            except Exception as exc:
                elapsed = time.perf_counter() - t0
                print(f"[ERR ] {case.name} ({elapsed:.2f}s): {exc}")

    print(f"\nScore: {passed}/{len(CASES)}")
    return 0 if passed == len(CASES) else 1


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
