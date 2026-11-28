"""Deterministic exercise preflight; linguistic review remains explicit."""
from __future__ import annotations

import random
from .languages import ExerciseContext
from .models import Phrase, Word
from .exercises import cloze, flashcard, phrase

VERSION = 'card-quality-v1'

async def preflight(word: Word, language: str) -> dict:
    context = ExerciseContext(user_id=0, language=language)
    rng = random.Random(0)
    exercises = []
    warnings = []
    generators = [('flashcard_ru_de', flashcard.RuDe)]
    generators += [('phrase_cloze', phrase.Cloze), ('phrase_context', phrase.Context)] if isinstance(word, Phrase) else [('cloze', cloze)]
    for name, generator in generators:
        item = await generator.generate(word, None, rng, context)
        if item is None:
            continue
        canonical = item.expected.get('example') if name == 'phrase_context' else item.expected.get('answer', item.expected.get('lemma'))
        if not canonical or not generator.check(item.expected, canonical).correct:
            raise ValueError(f'{name}: reference answer does not satisfy the exercise')
        exercises.append({'type': name, 'payload': item.payload, 'expected': item.expected})
    if not word.sense or not word.usage_context:
        warnings.append('Уточните одно значение и ситуацию: перевод может допускать несколько ответов.')
    return {'version': VERSION, 'warnings': warnings, 'exercises': exercises}
