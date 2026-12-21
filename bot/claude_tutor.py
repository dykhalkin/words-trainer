"""Claude backend for the tutor chat; tools and validation are shared with bot.agent."""

from __future__ import annotations

import json
from collections.abc import Sequence
from dataclasses import dataclass
from decimal import Decimal
from typing import Any

from agents import FunctionTool
from agents.tool_context import ToolContext
from anthropic import AsyncAnthropic, beta_async_tool
from anthropic.lib.tools import BetaAsyncFunctionTool

MAX_TOKENS = 16_000
FALLBACK_BETA = "server-side-fallback-2026-07-01"


@dataclass(frozen=True)
class ClaudePrices:
    """USD per million tokens."""

    input: Decimal
    output: Decimal
    cache_write: Decimal
    cache_read: Decimal


@dataclass(frozen=True)
class ClaudeRun:
    text: str
    stop_reason: str | None
    input_tokens: int
    output_tokens: int
    cost_usd: Decimal


def _claude_tool(tool: FunctionTool, context: Any) -> BetaAsyncFunctionTool[Any]:
    """Expose an existing tutor tool to Claude, keeping its own argument validation."""

    async def call(**arguments: Any) -> str:
        payload = json.dumps(arguments, ensure_ascii=False)
        return str(
            await tool.on_invoke_tool(
                ToolContext(
                    context=context,
                    tool_name=tool.name,
                    tool_call_id=tool.name,
                    tool_arguments=payload,
                ),
                payload,
            )
        )

    return beta_async_tool(
        call,
        name=tool.name,
        description=tool.description,
        input_schema=tool.params_json_schema,
    )


async def run_tutor(
    client: AsyncAnthropic,
    *,
    model: str,
    prices: ClaudePrices,
    instructions: str,
    messages: Sequence[dict[str, Any]],
    tools: Sequence[FunctionTool],
    context: Any,
    max_turns: int,
) -> ClaudeRun:
    # The API requires the first message to be the learner's and rejects empty content.
    history = [item for item in messages if item["content"]]
    while history and history[0]["role"] != "user":
        history.pop(0)

    runner = client.beta.messages.tool_runner(
        model=model,
        max_tokens=MAX_TOKENS,
        max_iterations=max_turns,
        system=instructions,
        messages=history,  # type: ignore[arg-type]
        tools=[_claude_tool(tool, context) for tool in tools],
        output_config={"effort": "medium"},
        cache_control={"type": "ephemeral"},
        betas=[FALLBACK_BETA],
        fallbacks="default",
    )
    input_tokens = output_tokens = 0
    cost = Decimal(0)
    last = None
    async for message in runner:
        last = message
        # Iterations list every attempt, including one declined before a fallback answered;
        # top-level usage covers only the attempt that produced the message.
        for usage in message.usage.iterations or [message.usage]:
            written = usage.cache_creation_input_tokens or 0
            read = usage.cache_read_input_tokens or 0
            input_tokens += usage.input_tokens + written + read
            output_tokens += usage.output_tokens
            cost += (
                usage.input_tokens * prices.input
                + written * prices.cache_write
                + read * prices.cache_read
                + usage.output_tokens * prices.output
            )
    text = "".join(block.text for block in last.content if block.type == "text") if last else ""
    return ClaudeRun(
        text=text.strip(),
        stop_reason=last.stop_reason if last else None,
        input_tokens=input_tokens,
        output_tokens=output_tokens,
        cost_usd=cost / Decimal(1_000_000),
    )
