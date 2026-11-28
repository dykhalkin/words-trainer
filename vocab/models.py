"""Word models parsed from CSV sources."""

from __future__ import annotations

from dataclasses import dataclass, field
import re

PERSONS = ["ich", "du", "er/es/sie", "wir", "ihr", "Sie"]
TENSES = ["praesens", "perfekt", "praeteritum"]
PHRASE_TYPES = ["fixed", "collocation", "frame"]


@dataclass
class Word:
    lemma: str  # canonical key, e.g. "die Salbe", "bewegen", "denken an + Akk"
    kind: str  # noun | verb | verb_prep
    translation: str
    example: str
    pronunciation: str
    source_file: str = ""
    recall_form: str = field(default="", kw_only=True)
    sense: str = field(default="", kw_only=True)
    usage_context: str = field(default="", kw_only=True)
    government: str = field(default="", kw_only=True)

    @property
    def headword(self) -> str:
        """The bare word to practice, without article/preposition decoration."""
        return self.recall_form or self.lemma


@dataclass
class Noun(Word):
    article: str = ""  # der | die | das
    singular: str = ""  # Salbe
    recall_number: str = "singular"
    plural_full: str = ""  # die Salben (may be empty)

    @property
    def headword(self) -> str:
        return self.singular

    @property
    def plural_noun(self) -> str:
        parts = self.plural_full.split()
        return parts[-1] if parts else ""


@dataclass
class Verb(Word):
    # conjugation[tense] = list of 6 full cells ("ich bewege", ... "Sie bewegen")
    conjugation: dict[str, list[str]] = field(default_factory=dict)

    forms: dict[str, list[str]] = field(default_factory=dict)

    @property
    def headword(self) -> str:
        return self.recall_form or self.lemma

    def form(self, tense: str, person_idx: int) -> str:
        """Conjugated cell without the pronoun, e.g. 'habe bewegt'."""
        if tense in self.forms and len(self.forms[tense]) == 6:
            return self.forms[tense][person_idx]
        return conjugated_form(self.conjugation[tense][person_idx], person_idx)

    def all_form_tokens(self) -> set[str]:
        """Every conjugated verb token (last word of each cell), for cloze matching."""
        tokens: set[str] = set()
        for cells in self.conjugation.values():
            for cell in cells:
                parts = cell.split()
                if parts:
                    tokens.add(parts[-1])
        return tokens


@dataclass
class VerbPrep(Word):
    verb: str = ""  # denken / sich erinnern
    preposition: str = ""  # an
    case: str = ""  # Akk | Dat

    @property
    def headword(self) -> str:
        return self.verb

    @property
    def rection(self) -> str:
        return f"{self.preposition} + {self.case}"


@dataclass
class Phrase(Word):
    """A multiword learning unit with language-independent exercise semantics."""

    phrase_type: str = "fixed"  # fixed | collocation | frame


def conjugated_form(cell: str, person_idx: int) -> str:
    """Read legacy full cells; subject variants are metadata, never lexical forms."""
    subjects = ({"ich"}, {"du"}, {"er", "sie", "es"}, {"wir"}, {"ihr"}, {"sie"})
    parts = cell.strip().split(maxsplit=1)
    if len(parts) != 2:
        return ""
    subject = set(re.split(r"[/|]", parts[0].casefold()))
    return parts[1].strip() if subject and subject <= subjects[person_idx] else ""


def normalize_preposition(value: str) -> str:
    """Legacy dashes represent direct government, not an actual preposition."""
    value = value.strip().rstrip("+").strip()
    return "" if value in {"—", "–", "-", "без предлога"} else value
