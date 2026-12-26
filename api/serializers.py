"""Serialize vocab domain rows into mobile-friendly JSON contracts."""

from __future__ import annotations

import re
from datetime import datetime, timezone
from typing import Any

from vocab import db, srs
from vocab.choices import ChoiceSet, card_key
from vocab.exercises import cloze as cloze_exercise
from vocab.exercises import phrase as phrase_exercise
from vocab.languages import LANGUAGE_NAMES
from vocab.models import PERSONS, TENSES, Noun, Phrase, Verb, VerbPrep, Word, normalize_preposition

TENSE_LABELS = {
    "praesens": "Präsens",
    "perfekt": "Perfekt",
    "praeteritum": "Präteritum",
}


def _stage_name(reps: int | None, interval_days: float | None, has_progress: bool) -> str:
    if not has_progress:
        return "new"
    stage_num = srs.stage(int(reps or 0), float(interval_days or 0.0))
    return {
        0: "relearning",
        1: "familiarisation",
        2: "consolidation",
        3: "mastered",
    }[stage_num]


def _build_cloze(word: Word) -> dict[str, str] | None:
    if not word.example:
        return None
    if isinstance(word, Noun):
        return None
    if isinstance(word, Phrase):
        gap = phrase_exercise.phrase_gap(word.lemma, word.example)
        if gap is None:
            return None
        sentence, answer = gap
        normalized_sentence = re.sub(r"_{4,}", "___", sentence, count=1)
        return {"sentence_with_blank": normalized_sentence, "blank_answer": answer}

    target = cloze_exercise.find_blank(word)
    if not target:
        return None
    sentence = re.sub(rf"\b{re.escape(target)}\b", "___", word.example, count=1)
    if "___" not in sentence:
        return None
    return {"sentence_with_blank": sentence, "blank_answer": target}


def _build_verb_strip(word: Word) -> dict[str, str] | None:
    if not isinstance(word, Verb):
        return None
    try:
        praesens = word.form("praesens", 2)
        perfekt = word.form("perfekt", 2)
        praeteritum = word.form("praeteritum", 2)
    except Exception:
        return None
    if not (praesens and perfekt and praeteritum):
        return None
    return {
        "praesens": praesens,
        "perfekt": perfekt,
        "praeteritum": praeteritum,
    }


def _build_verb_forms(word: Word) -> list[dict[str, Any]]:
    if not isinstance(word, Verb):
        return []
    entries: list[dict[str, Any]] = []
    subject_variants = [
        ["ich"],
        ["du"],
        ["er", "sie", "es"],
        ["wir"],
        ["ihr"],
        ["sie", "Sie"],
    ]
    # Sample representative person/tense combos so clients have full drill variety offline
    picks = [
        ("perfekt", 2),
        ("praeteritum", 0),
        ("praesens", 1),
        ("perfekt", 0),
        ("praeteritum", 2),
        ("praesens", 2),
    ]
    for tense, person_idx in picks:
        if tense not in TENSES:
            continue
        try:
            expected = word.form(tense, person_idx).strip()
        except Exception:
            continue
        if not expected:
            continue
        person_label = PERSONS[person_idx]
        with_subject = [f"{subj} {expected}" for subj in subject_variants[person_idx]]
        entries.append(
            {
                "tense": TENSE_LABELS.get(tense, tense),
                "person": person_label,
                "expected_form": expected,
                "accepted_with_subject": with_subject,
            }
        )
    return entries


def grading_prompt(
    word: Word,
    language: str,
    exercise_type: str,
    prompt: str,
    constraints: dict[str, Any],
    expected_answer: str | None,
) -> str:
    """The whole question the learner saw in the app.

    The app shows the task in several labels and sends only the main one, for example just the
    verb. Without the tense and person the grader has to guess, and its two checks disagree.
    """
    if exercise_type == "verb_form":
        tense, person = constraints.get("tense"), constraints.get("person")
        if not (tense and person):  # App versions up to 0.2.0 do not send them.
            matches = [
                form for form in _build_verb_forms(word)
                if form["expected_form"] == (expected_answer or "").strip()
            ]
            if not matches:
                return prompt
            tense = " / ".join(dict.fromkeys(form["tense"] for form in matches))
            person = " / ".join(dict.fromkeys(form["person"] for form in matches))
        return (
            f"«{prompt}»: {tense}, {person} — ? "
            "(the form used in a main clause; the subject pronoun is optional)"
        )
    if exercise_type == "noun_plural":
        return f"Write the plural: «{prompt}» (the article die is optional)"
    if exercise_type in {"cloze", "phrase_cloze"}:
        return f"Fill the gap: {prompt}"
    if exercise_type == "recall":
        shape = ""
        if isinstance(word, Noun):
            shape = " (plural)" if word.recall_number == "plural" else " (with its article)"
        elif isinstance(word, VerbPrep):
            shape = " (with preposition and case)" if word.preposition else " (with its object in the right case)"
        elif isinstance(word, Phrase):
            shape = " (the whole phrase)"
        elif (word.recall_form or word.lemma).startswith("sich "):
            shape = " (reflexive verb, including sich)"
        return f"Say in {LANGUAGE_NAMES.get(language, 'the studied language')}: «{prompt}»{shape}"
    return prompt


def _visible_form_and_aliases(word: Word) -> tuple[str, str | None, list[str]]:
    aliases: list[str] = []
    government_text: str | None = word.government or None

    if isinstance(word, Noun):
        if word.recall_number == "plural" and word.plural_full:
            return word.plural_full, government_text, aliases
        return word.recall_form or word.lemma, government_text, aliases

    if isinstance(word, VerbPrep):
        prep = normalize_preposition(word.preposition)
        case = word.case.strip()
        if prep:
            compact = f"{word.verb} {prep} {case}".strip()
            government_text = f"{prep} + {case}" if case else prep
            aliases.extend(
                [
                    compact,
                    f"{word.verb} {prep} + {case}",
                    word.lemma,
                ]
            )
            if word.verb.startswith("sich "):
                bare = word.verb[5:].strip()
                aliases.append(f"{bare} sich {prep} {case}")
        else:
            compact = word.recall_form or word.verb
            government_text = f"{case} (no preposition)" if case else "no preposition"
            aliases.extend([compact, f"{word.verb} {case}"])
            case_lower = case.casefold()
            if case_lower.startswith("akk"):
                aliases.extend(
                    [
                        f"jemanden {word.verb}",
                        f"etwas {word.verb}",
                        f"{word.verb} jemanden",
                        f"{word.verb} etwas",
                    ]
                )
            elif case_lower.startswith("dat"):
                aliases.extend(
                    [
                        f"jemandem {word.verb}",
                        f"etwas {word.verb}",
                        f"{word.verb} jemandem",
                        f"{word.verb} etwas",
                    ]
                )
        return word.recall_form or compact, government_text, list(dict.fromkeys(a.strip() for a in aliases if a.strip()))

    visible = word.recall_form or word.lemma
    if isinstance(word, Verb) and visible.startswith("sich "):
        bare = visible[5:].strip()
        aliases.append(f"{bare} sich")
    if isinstance(word, Phrase) and "..." in visible:
        aliases.append(visible.replace("...", "").replace("  ", " ").strip())
    return visible, government_text, aliases


def serialize_card(
    row: dict[str, Any], *, now: datetime, prepared: dict[str, ChoiceSet] | None = None
) -> dict[str, Any]:
    word = db.word_from_row(row)
    choice_set = (prepared or {}).get(card_key(str(row["language"]), word))
    has_progress = row.get("p_word_id") is not None
    reps = int(row["reps"]) if has_progress and row.get("reps") is not None else 0
    lapses = int(row["lapses"]) if has_progress and row.get("lapses") is not None else 0
    ease = float(row["ease"]) if has_progress and row.get("ease") is not None else 2.5
    interval_days = (
        float(row["interval_days"]) if has_progress and row.get("interval_days") is not None else 0.0
    )
    due_at: datetime | None = row.get("due_at")
    is_due = bool(due_at is not None and due_at <= now)
    is_archive_deck = bool(row.get("deck_is_archive"))

    card_status = "archived" if is_archive_deck else str(row.get("card_status") or "active")
    stage = _stage_name(reps, interval_days, has_progress)
    visible_form, government_text, aliases = _visible_form_and_aliases(word)

    return {
        "id": int(row["id"]),
        "deck_id": int(row["deck_id"]),
        "language": str(row["language"]),
        "dictionary_form": word.lemma,
        "recall_form": word.recall_form or None,
        "visible_form": visible_form,
        "kind": word.kind,
        "translation": word.translation,
        "sense": word.sense or word.translation,
        "usage_context": word.usage_context or "",
        "example": word.example,
        "pronunciation": word.pronunciation or "",
        "government": government_text,
        "article": word.article if isinstance(word, Noun) and word.article else None,
        "singular_bare": word.singular if isinstance(word, Noun) and word.singular else None,
        "plural_full": word.plural_full if isinstance(word, Noun) and word.plural_full else None,
        "is_plural_recall": bool(isinstance(word, Noun) and word.recall_number == "plural"),
        "phrase_type": word.phrase_type if isinstance(word, Phrase) else None,
        "verb_strip": _build_verb_strip(word),
        "verb_forms": _build_verb_forms(word),
        "cloze": _build_cloze(word),
        "choices": choice_set.model_dump() if choice_set else None,
        "accepted_aliases": aliases,
        "status": card_status,
        "stage": stage,
        "streak": reps,
        "lapses": lapses,
        "ease": ease,
        "interval_days": interval_days,
        "due_at": due_at.astimezone(timezone.utc).isoformat() if due_at else None,
        "is_due": is_due and card_status == "active",
    }


def serialize_deck(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": int(row["id"]),
        "language": str(row["language"]),
        "name": str(row["name"]),
        "is_archive": bool(row["is_archive"]),
        "active_count": int(row.get("active_count") or 0),
        "due_count": int(row.get("due_count") or 0),
        "new_count": int(row.get("new_count") or 0),
    }


def serialize_report(row: dict[str, Any]) -> dict[str, Any]:
    created_at = row.get("created_at")
    return {
        "id": int(row["id"]),
        "word_id": int(row["word_id"]),
        "lemma": str(row.get("lemma") or ""),
        "deck_name": str(row.get("deck_name") or ""),
        "category": str(row["category"]),
        "reason": str(row.get("reason") or ""),
        "created_at": created_at.astimezone(timezone.utc).isoformat()
        if isinstance(created_at, datetime)
        else str(created_at or ""),
    }


def serialize_proposal(row: dict[str, Any]) -> dict[str, Any]:
    """Preview of staged cards; nothing here is saved until the learner confirms."""
    warnings = [check.get("warnings", []) for check in row.get("validation") or []]
    cards = []
    for index, card in enumerate(row["cards"]):
        cards.append(
            {
                "dictionary_form": card["lemma"],
                "kind": card["kind"],
                "translation": card["translation"],
                "sense": card.get("sense") or "",
                "usage_context": card.get("usage_context") or "",
                "government": card.get("government") or None,
                "example": card.get("example") or "",
                "pronunciation": card.get("pronunciation") or "",
                "warnings": warnings[index] if index < len(warnings) else [],
            }
        )
    return {
        "id": row["id"],
        "language": row["language"],
        "deck_name": row["deck_name"],
        "cards": cards,
    }


def serialize_talk(row: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": row["id"],
        "status": row["status"],
        "plan": row["plan"],
        "duration_seconds": row["duration_seconds"],
        "result": row["result"],
    }
