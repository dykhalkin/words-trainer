"""Language-specific identity, validation, and exercise capabilities."""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass

from .models import PHRASE_TYPES, TENSES, Noun, Phrase, Verb, VerbPrep, Word, conjugated_form


class CardValidationError(ValueError):
    pass


@dataclass(frozen=True)
class ExerciseContext:
    user_id: int
    language: str


@dataclass(frozen=True)
class LanguageSpec:
    code: str
    prompt_name_ru: str
    exercise_types: tuple[str, ...]


GERMAN = LanguageSpec(
    code="de",
    prompt_name_ru="по-немецки",
    exercise_types=(
        "choice",
        "choice_ru_de",
        "gap_choice",
        "flashcard_ru_de",
        "cloze",
        "grammar",
        "phrase_cloze",
        "phrase_context",
    ),
)
FALLBACK = LanguageSpec(
    code="*",
    prompt_name_ru="на изучаемом языке",
    exercise_types=(
        "choice",
        "choice_ru_de",
        "gap_choice",
        "flashcard_ru_de",
        "phrase_cloze",
        "phrase_context",
    ),
)
REGISTRY = {"de": GERMAN}

LANGUAGE_NAMES = {"de": "German", "en": "English", "es": "Spanish"}
LANGUAGE_ALIASES = {
    "de": "de",
    "deutsch": "de",
    "german": "de",
}


def normalize_spaces(value: str) -> str:
    return re.sub(r"\s+", " ", unicodedata.normalize("NFC", value).strip())


def normalize_language_code(language: str) -> str:
    """Return the canonical lowercase ISO 639-1 code used in persistence."""
    normalized = normalize_spaces(language).casefold()
    code = LANGUAGE_ALIASES.get(normalized, normalized)
    if not re.fullmatch(r"[a-z]{2}", code):
        raise ValueError("language must be a two-letter code (for example: de)")
    return code


def normalize_lemma(language: str, lemma: str) -> str:
    language = normalize_language_code(language)
    normalized = normalize_spaces(lemma)
    if language == "de":
        return normalized.lower()
    return normalized.casefold()


def normalize_deck_name(name: str) -> str:
    return normalize_spaces(name).casefold()


def language_spec(language: str) -> LanguageSpec:
    return REGISTRY.get(normalize_language_code(language), FALLBACK)


def validate_word(word: Word, language: str, *, strict_agent: bool = False) -> list[str]:
    """Validate a card, returning non-fatal warnings."""
    language = normalize_language_code(language)
    if not normalize_spaces(word.lemma):
        raise CardValidationError("lemma is required")
    if not normalize_spaces(word.translation):
        raise CardValidationError("translation is required")
    if not normalize_spaces(word.example):
        raise CardValidationError("example is required")
    if strict_agent:
        if not normalize_spaces(word.pronunciation):
            raise CardValidationError("pronunciation is required")

    if language == "de" and isinstance(word, Verb):
        if set(word.conjugation) != set(TENSES):
            raise CardValidationError("German verb requires Präsens, Perfekt, and Präteritum")
        for tense in TENSES:
            cells = word.conjugation.get(tense, [])
            if len(cells) != 6 or any(not normalize_spaces(cell) for cell in cells):
                raise CardValidationError(f"German verb requires six non-empty {tense} forms")
            if strict_agent and any(not conjugated_form(cell, i) for i, cell in enumerate(cells)):
                raise CardValidationError("German verb cells require a matching subject and verb form")
    if language == "de" and isinstance(word, Noun):
        if word.article.lower() not in {"der", "die", "das"}:
            raise CardValidationError("German noun requires der/die/das")
        if not normalize_spaces(word.singular):
            raise CardValidationError("German noun singular is required")
        if strict_agent and not normalize_spaces(word.plural_full):
            raise CardValidationError("German noun plural is required")
        if strict_agent:
            canonical = f"{word.article.lower()} {word.singular}"
            if word.recall_number == "plural":
                canonical = word.plural_full
            if normalize_spaces(word.lemma) != normalize_spaces(canonical):
                raise CardValidationError("noun lemma must match its recall number and structured fields")
            if not word.plural_full.startswith("die "):
                raise CardValidationError("German plural requires die and the complete noun")
    if language == "de" and isinstance(word, VerbPrep):
        if not all(normalize_spaces(v) for v in (word.verb, word.case)):
            raise CardValidationError("German government card requires verb and case")
    if isinstance(word, Phrase):
        if word.phrase_type not in PHRASE_TYPES:
            raise CardValidationError(
                "phrase requires fixed, collocation, or frame phrase_type"
            )
        lexical_parts = re.findall(r"[^\W\d_]+", word.lemma, flags=re.UNICODE)
        if len(lexical_parts) < 2:
            raise CardValidationError("phrase requires at least two lexical parts")
        if word.phrase_type == "frame" and not re.search(r"\.{3}|…", word.lemma):
            raise CardValidationError("phrase frame requires an ellipsis placeholder")

    warnings: list[str] = []
    if (
        not isinstance(word, Phrase)
        and word.example
        and word.headword.lower() not in word.example.lower()
    ):
        warnings.append("example does not contain the literal headword; inflected form may still be valid")
    return warnings
