from __future__ import annotations

import random
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bot.drill import finish_answer
from bot.presentation import tutor_text, verdict_text
from bot.keyboards import FlowCallback
from vocab.exercises import flashcard, grammar
from vocab.languages import ExerciseContext
from vocab.models import VerbPrep
from vocab.words import validate_card


class ReviewUxTests(unittest.IsolatedAsyncioTestCase):
    async def test_direct_government_does_not_request_a_preposition(self):
        for preposition in ('—', ''):
            word = VerbPrep(lemma='beeinflussen Akk',kind='verb_prep',translation='влиять',example='Die Medien beeinflussen die Meinung.',pronunciation='x',verb='beeinflussen',preposition=preposition,case='Akk')
            task = await flashcard.RuDe.generate(word,None,random.Random(0),ExerciseContext(1,'de'))
            self.assertNotIn('(с предлогом',task.payload['prompt'])
            self.assertNotIn('—',task.expected['lemma'])
            self.assertTrue(flashcard.RuDe.check(task.expected,'Jemanden beeinflussen').correct)
            self.assertTrue(flashcard.RuDe.check(task.expected,'Etwas beeinflussen').correct)
            self.assertTrue(flashcard.RuDe.check(task.expected,'beeinflussen Akk').correct)
            self.assertFalse(flashcard.RuDe.check(task.expected,'jemandem beeinflussen').correct)
            self.assertFalse(flashcard.RuDe.check(task.expected,'auf jemanden beeinflussen').correct)
            with patch('vocab.exercises.grammar.db.sample_words',AsyncMock(return_value=[])):
                prompt,_ = await grammar._prep_task(word,None,random.Random(0),ExerciseContext(1,'de'))
            self.assertIn('Предлог не нужен',prompt['prompt'])
        card,_ = validate_card('de',dict(lemma='beeinflussen Akk',kind='verb_prep',translation='влиять',example='Die Medien beeinflussen die Meinung.',pronunciation='x',verb='beeinflussen',preposition='',case='Akk'))
        self.assertEqual(card.to_word().preposition,'')

    async def test_uncertain_result_pauses_and_hides_internal_diagnostics(self):
        message=SimpleNamespace(answer=AsyncMock())
        verdict=dict(task_id='task',correct=True,decision='accepted',neutral_reason='invalid_task',answer='Jemanden beeinflussen',expected='beeinflussen Akk',note='Проверки ответа разошлись.',word='beeinflussen Akk',example='Die Medien beeinflussen die Meinung.',session_complete=False)
        with patch('bot.drill.scheduler.begin_answer_submission',AsyncMock(return_value=verdict)),patch('bot.drill.send_task',AsyncMock()) as following:
            await finish_answer(message,object(),{'id':1},'task','Jemanden beeinflussen',edit=False)
        following.assert_not_awaited()
        args=message.answer.call_args
        self.assertNotIn('Проверки ответа',args.args[0])
        self.assertIn('без штрафа',args.args[0])
        self.assertIn('Jemanden beeinflussen',args.args[0])
        buttons=[b for row in args.kwargs['reply_markup'].inline_keyboard for b in row]
        next_button=next(b for b in buttons if b.text=='Дальше')
        self.assertEqual(FlowCallback.unpack(next_button.callback_data).task_id,'task')

    def test_explanation_formats_emphasis_and_escapes_html(self):
        rendered=tutor_text('Ответ **правильный**: `jemanden` <script>')
        self.assertEqual(rendered,'Ответ <b>правильный</b>: <code>jemanden</code> &lt;script&gt;')


class PhrasePracticeDesignTests(unittest.TestCase):
    def test_regular_recall_never_displays_the_phrase_to_be_recalled(self):
        from vocab.scheduler import _stage_task_types
        from vocab.models import Phrase
        word = Phrase(lemma="die Vitamine und Mineralstoffe", kind="phrase", translation="витамины и минеральные вещества", example="Obst enthält viele Vitamine und Mineralstoffe.", pronunciation="x", phrase_type="collocation")
        for stage in range(4):
            for seed in range(10):
                types = _stage_task_types(word, stage, random.Random(seed))
                self.assertNotIn("phrase_context", types)
                self.assertTrue(types)
