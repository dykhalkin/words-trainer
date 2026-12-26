"""Runtime configuration loaded from a protected file outside the repository."""

from __future__ import annotations

import os
from decimal import Decimal
from pathlib import Path
from typing import Literal

from dotenv import load_dotenv
from pydantic import Field, SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

from .claude_tutor import ClaudePrices

DEFAULT_ENV_FILE = Path("~/.config/wordsbot/env").expanduser()
MODEL_PRICES_USD_PER_MILLION = {
    # Current GPT-6 family (Dec 2026 standard rates)
    "gpt-6.2-astra": (8.0, 40.0),
    "gpt-6.2-sol": (2.0, 10.0),
    "gpt-6.1-sol": (2.0, 10.0),
    "gpt-6.1-terra": (1.0, 5.0),
    "gpt-6-luna": (0.10, 0.50),
    # Economical GPT-5 family
    "gpt-5-mini": (0.25, 2.0),
    "gpt-5-nano": (0.05, 0.40),
    # Legacy GPT-5.6 entries kept for backwards compatibility
    "gpt-5.6-terra": (2.5, 15.0),
    "gpt-5.6-luna": (1.0, 6.0),
}

CLAUDE_PRICES = {
    # Input, output, 5-minute cache write, cache read
    "claude-sonnet-5-6": ClaudePrices(Decimal("2"), Decimal("10"), Decimal("2.5"), Decimal("0.1")),
    "claude-opus-5-6": ClaudePrices(Decimal("4"), Decimal("20"), Decimal("5"), Decimal("0.2")),
}


class TutorProviderSettings(BaseSettings):
    """Tutor and grader provider choice shared by the Telegram bot and the app API."""

    # Tutor chat. Context generation and curation always use the OpenAI settings.
    tutor_provider: Literal["openai", "anthropic"] = Field(
        default="openai", alias="TUTOR_PROVIDER"
    )
    anthropic_api_key: SecretStr | None = Field(default=None, alias="ANTHROPIC_API_KEY")
    claude_tutor_model: str = Field(default="claude-sonnet-5-6", alias="CLAUDE_TUTOR_MODEL")
    # Answer grading. With "anthropic", OpenAI stays as the backup when it is configured.
    grader_provider: Literal["openai", "anthropic"] = Field(
        default="openai", alias="GRADER_PROVIDER"
    )
    claude_grader_model: str = Field(default="claude-sonnet-5-6", alias="CLAUDE_GRADER_MODEL")

    # Live voice lessons in the app; "cli.py tutor talk-agent" creates the agent.
    elevenlabs_api_key: SecretStr | None = Field(default=None, alias="ELEVENLABS_API_KEY")
    elevenlabs_agent_id: str | None = Field(default=None, alias="ELEVENLABS_AGENT_ID")
    elevenlabs_base_url: str = Field(
        default="https://api.elevenlabs.io", alias="ELEVENLABS_BASE_URL"
    )

    @field_validator("claude_tutor_model", "claude_grader_model")
    @classmethod
    def claude_model_has_known_price(cls, value: str) -> str:
        # An unknown price would silently defeat the monthly budget cap.
        if value not in CLAUDE_PRICES:
            raise ValueError(f"unsupported Claude model; choose one of {sorted(CLAUDE_PRICES)}")
        return value


class Settings(TutorProviderSettings):
    model_config = SettingsConfigDict(extra="ignore", case_sensitive=False)

    telegram_bot_token: SecretStr = Field(alias="TELEGRAM_BOT_TOKEN")
    database_url: str = Field(alias="DATABASE_URL")
    owner_chat_id: int = Field(alias="OWNER_CHAT_ID")
    spouse_chat_id: int | None = Field(default=None, alias="SPOUSE_CHAT_ID")
    openai_api_key: SecretStr | None = Field(default=None, alias="OPENAI_API_KEY")
    openai_base_url: str | None = Field(default=None, alias="OPENAI_BASE_URL")
    tutor_model: str = Field(default="gpt-6-luna", alias="TUTOR_MODEL")
    curator_model: str = Field(default="gpt-6-luna", alias="CURATOR_MODEL")
    grader_model: str | None = Field(default=None, alias="GRADER_MODEL")
    llm_reservation_usd: float = Field(default=0.25, alias="LLM_RESERVATION_USD", gt=0)
    llm_input_usd_per_million: float = Field(
        default=0.10, alias="LLM_INPUT_USD_PER_MILLION", ge=0
    )
    llm_output_usd_per_million: float = Field(
        default=0.50, alias="LLM_OUTPUT_USD_PER_MILLION", ge=0
    )
    tutor_input_usd_per_million: float | None = Field(
        default=None, alias="TUTOR_INPUT_USD_PER_MILLION", ge=0
    )
    tutor_output_usd_per_million: float | None = Field(
        default=None, alias="TUTOR_OUTPUT_USD_PER_MILLION", ge=0
    )
    curator_input_usd_per_million: float | None = Field(
        default=None, alias="CURATOR_INPUT_USD_PER_MILLION", ge=0
    )
    curator_output_usd_per_million: float | None = Field(
        default=None, alias="CURATOR_OUTPUT_USD_PER_MILLION", ge=0
    )
    grader_input_usd_per_million: float | None = Field(
        default=None, alias="GRADER_INPUT_USD_PER_MILLION", ge=0
    )
    grader_output_usd_per_million: float | None = Field(
        default=None, alias="GRADER_OUTPUT_USD_PER_MILLION", ge=0
    )
    log_path: Path = Field(default=Path("~/Library/Logs/wordsbot/bot.log"), alias="BOT_LOG_PATH")
    # Prepares multiple-choice questions on the owner's ChatGPT subscription; off when empty.
    codex_path: str | None = Field(default=None, alias="CODEX_PATH")
    app_install_url: str | None = Field(default=None, alias="APP_INSTALL_URL")
    push_check_seconds: int = Field(default=60, alias="PUSH_CHECK_SECONDS", ge=30)

    def prices_for(self, role: str) -> tuple[float, float]:
        if role not in {"tutor", "curator", "grader"}:
            raise ValueError("unsupported LLM role")
        input_value = getattr(self, f"{role}_input_usd_per_million")
        output_value = getattr(self, f"{role}_output_usd_per_million")
        model = (
            self.curator_model
            if role == "curator"
            else (self.grader_model or self.tutor_model)
            if role == "grader"
            else self.tutor_model
        )
        if self.is_local_openai_base_url:
            model_input, model_output = (0.0, 0.0)
        else:
            model_input, model_output = MODEL_PRICES_USD_PER_MILLION.get(
                model,
                (self.llm_input_usd_per_million, self.llm_output_usd_per_million),
            )
        return (
            model_input if input_value is None else input_value,
            model_output if output_value is None else output_value,
        )

    @property
    def is_local_openai_base_url(self) -> bool:
        if not self.openai_base_url:
            return False
        lowered = self.openai_base_url.lower()
        return "127.0.0.1" in lowered or "localhost" in lowered or "::1" in lowered


def load_settings() -> Settings:
    path = Path(os.environ.get("WORDSBOT_ENV_FILE", DEFAULT_ENV_FILE)).expanduser()
    load_dotenv(path, override=False)
    return Settings()  # type: ignore[call-arg]
