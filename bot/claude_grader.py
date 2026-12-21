"""Claude calls for answer grading: one structured verdict per request."""

from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal

from anthropic import AsyncAnthropic, transform_schema

from vocab.grading import AnswerGrade

from .claude_tutor import ClaudePrices

MAX_TOKENS = 2_000
GRADE_FORMAT = {"type": "json_schema", "schema": transform_schema(AnswerGrade)}


@dataclass(frozen=True)
class GradeCall:
    """A billed model call; ``grade`` is None when its output was unusable."""

    grade: AnswerGrade | None
    input_tokens: int
    output_tokens: int
    cost_usd: Decimal


async def grade_once(
    client: AsyncAnthropic,
    *,
    model: str,
    prices: ClaudePrices,
    instructions: str,
    extra_instructions: str,
    payload: str,
) -> GradeCall:
    system = [
        # Shared by grader and verifier, so a drill session reuses one cached prefix.
        {"type": "text", "text": instructions, "cache_control": {"type": "ephemeral"}}
    ]
    if extra_instructions:
        system.append({"type": "text", "text": extra_instructions})
    message = await client.messages.create(
        model=model,
        max_tokens=MAX_TOKENS,
        system=system,  # type: ignore[arg-type]
        messages=[{"role": "user", "content": payload}],
        output_config={"effort": "low", "format": GRADE_FORMAT},  # type: ignore[typeddict-item]
    )
    usage = message.usage
    written = usage.cache_creation_input_tokens or 0
    read = usage.cache_read_input_tokens or 0
    cost = (
        usage.input_tokens * prices.input
        + written * prices.cache_write
        + read * prices.cache_read
        + usage.output_tokens * prices.output
    ) / Decimal(1_000_000)
    grade = None
    if message.stop_reason == "end_turn":
        text = "".join(block.text for block in message.content if block.type == "text")
        try:
            grade = AnswerGrade.model_validate_json(text)
        except ValueError:
            pass
    return GradeCall(grade, usage.input_tokens + written + read, usage.output_tokens, cost)
