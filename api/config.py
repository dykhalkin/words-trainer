"""Configuration for the mobile HTTP API server."""

from __future__ import annotations

import os
from pathlib import Path

from dotenv import load_dotenv
from pydantic import Field, SecretStr
from pydantic_settings import SettingsConfigDict

from bot.config import DEFAULT_ENV_FILE, MODEL_PRICES_USD_PER_MILLION, TutorProviderSettings


class ApiSettings(TutorProviderSettings):
    model_config = SettingsConfigDict(extra="ignore", case_sensitive=False)

    database_url: str = Field(
        default="postgresql://words_trainer:words_trainer_dev@127.0.0.1:55432/words_trainer",
        alias="DATABASE_URL",
    )
    owner_chat_id: int | None = Field(default=None, alias="OWNER_CHAT_ID")
    owner_api_token: SecretStr | None = Field(default=None, alias="OWNER_API_TOKEN")
    # Optional multi-learner map: "misha:secret1,swetlana:secret2"
    api_tokens: str = Field(default="", alias="API_TOKENS")

    api_host: str = Field(default="0.0.0.0", alias="WORDS_API_HOST")
    api_port: int = Field(default=8080, alias="WORDS_API_PORT", ge=1, le=65535)

    # Optional OpenAI / OpenAI-compatible (Ollama, LM Studio, etc.) grading settings
    openai_api_key: SecretStr | None = Field(default=None, alias="OPENAI_API_KEY")
    openai_base_url: str | None = Field(default=None, alias="OPENAI_BASE_URL")
    tutor_model: str = Field(default="gpt-6-luna", alias="TUTOR_MODEL")
    curator_model: str = Field(default="gpt-6-luna", alias="CURATOR_MODEL")
    grader_model: str | None = Field(default=None, alias="GRADER_MODEL")
    llm_reservation_usd: float = Field(default=0.25, alias="LLM_RESERVATION_USD", gt=0)
    llm_input_usd_per_million: float = Field(default=0.10, alias="LLM_INPUT_USD_PER_MILLION", ge=0)
    llm_output_usd_per_million: float = Field(default=0.50, alias="LLM_OUTPUT_USD_PER_MILLION", ge=0)
    tutor_input_usd_per_million: float | None = Field(default=None, alias="TUTOR_INPUT_USD_PER_MILLION", ge=0)
    tutor_output_usd_per_million: float | None = Field(default=None, alias="TUTOR_OUTPUT_USD_PER_MILLION", ge=0)
    curator_input_usd_per_million: float | None = Field(default=None, alias="CURATOR_INPUT_USD_PER_MILLION", ge=0)
    curator_output_usd_per_million: float | None = Field(default=None, alias="CURATOR_OUTPUT_USD_PER_MILLION", ge=0)
    grader_input_usd_per_million: float | None = Field(default=None, alias="GRADER_INPUT_USD_PER_MILLION", ge=0)
    grader_output_usd_per_million: float | None = Field(default=None, alias="GRADER_OUTPUT_USD_PER_MILLION", ge=0)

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

    def parsed_named_tokens(self) -> dict[str, str]:
        """Return token -> learner name mapping from API_TOKENS."""
        mapping: dict[str, str] = {}
        for entry in self.api_tokens.split(","):
            entry = entry.strip()
            if not entry or ":" not in entry:
                continue
            learner_name, token = entry.split(":", 1)
            learner_name = learner_name.strip()
            token = token.strip()
            if learner_name and token:
                mapping[token] = learner_name
        return mapping


def load_api_settings() -> ApiSettings:
    path = Path(os.environ.get("WORDSBOT_ENV_FILE", DEFAULT_ENV_FILE)).expanduser()
    if path.exists():
        load_dotenv(path, override=False)
    return ApiSettings()
