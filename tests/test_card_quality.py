from __future__ import annotations

import json
import random
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from bot.chat import handle_card_feedback
from vocab import db, issues, scheduler, storage, words
from vocab.exercises import cloze, flashcard, grammar, phrase
from vocab.languages import ExerciseContext
from vocab.models import Noun, Verb, Word, conjugated_form
from vocab.quality import preflight
from tests.support import temporary_database


class CardQualityTests(unittest.IsolatedAsyncioTestCase):
    async def test_slash_subjects_never_become_cloze_targets(self):
        six = ['ich schweige','du schweigst','er/sie/es schweigt','wir schweigen','ihr schweigt','sie/Sie schweigen']
        card = words.WordCard(lemma='schweigen',kind='verb',translation='молчать',example='Er schweigt dazu.',pronunciation='x',conjugation={t:six for t in ('praesens','perfekt','praeteritum')})
        word = card.to_word()
        self.assertEqual(word.forms['praesens'][2],'schweigt')
        self.assertEqual(cloze.find_blank(word),'schweigt')
        self.assertNotIn('er',cloze.candidate_forms(word))
        self.assertEqual(conjugated_form('er/es/sie schweigt',2),'schweigt')
        self.assertEqual(conjugated_form('sie/Sie schweigen',5),'schweigen')
        self.assertEqual(conjugated_form('something unexpected',2),'')
        legacy = Verb(lemma='schweigen',kind='verb',translation='молчать',example='Er schweigt dazu.',pronunciation='x',conjugation={t:six for t in ('praesens','perfekt','praeteritum')})
        self.assertEqual(cloze.find_blank(legacy),'schweigt')
        check = await preflight(word,'de')
        self.assertTrue(any('____' in e['payload']['prompt'] for e in check['exercises']))

    async def test_plural_recall_preserves_singular_gender_and_roundtrips(self):
        raw = dict(lemma='die Ballaststoffe',kind='noun',translation='пищевые волокна',example='Die Ballaststoffe sind wichtig.',pronunciation='x',article='die',singular='Ballaststoff',plural_full='die Ballaststoffe')
        with self.assertRaisesRegex(ValueError,'recall number'):
            words.validate_card('de',raw)
        raw.update(article='der',recall_number='plural',sense='пищевые волокна',usage_context='о составе пищи')
        card, _ = words.validate_card('de',raw)
        word = card.to_word()
        task = await flashcard.RuDe.generate(word,None,random.Random(0),ExerciseContext(0,'de'))
        self.assertEqual(task.expected['headword'],'die Ballaststoffe')
        self.assertIn('множественное',task.payload['prompt'])
        self.assertTrue(flashcard.RuDe.check(task.expected,'Die Ballaststoffe').correct)
        self.assertIsNone(grammar._noun_task(word,random.Random(0)))
        restored = storage.parse_row(storage.word_to_row(word),'agent')
        self.assertEqual(db.word_to_card(restored),db.word_to_card(word))

    async def test_phrase_usage_requires_sentence_even_for_legacy_expected(self):
        expected = {'answer':'seit … Jahren befreundet sein','phrase':'seit … Jahren befreundet sein','example':'Wir sind seit zehn Jahren befreundet.','accepted':['seit … Jahren befreundet sein','Wir sind seit zehn Jahren befreundet.']}
        self.assertFalse(phrase.Context.check(expected,expected['phrase']).correct)
        self.assertTrue(phrase.Context.check(expected,expected['example']).correct)

    async def test_comment_cannot_capture_an_unrelated_next_answer(self):
        message = SimpleNamespace(text='Die Fläche',reply_to_message=None,answer=AsyncMock())
        pending = {'kind':'card_feedback','payload':{'issue_id':1,'task_id':'t','prompt_message_id':42}}
        with patch('bot.chat.reminders.get_pending_action',AsyncMock(return_value=pending)), patch('bot.chat.issues.add_note',AsyncMock()) as save:
            self.assertTrue(await handle_card_feedback(message,object(),{'id':1},object()))
            save.assert_not_awaited()
            self.assertIn('не сохранён',message.answer.call_args.args[0])


class ReportLifecycleTests(unittest.IsolatedAsyncioTestCase):
    async def test_reports_are_owned_audited_and_only_card_defects_quarantine(self):
        async with temporary_database() as database:
            learner = await words.bootstrap_user(database,name='owner',chat_id=123)
            deck = await words.create_deck(database,learner['id'],'de','Core')
            proposed = await words.stage_cards(database,user_id=learner['id'],deck_id=deck['id'],cards=[dict(lemma='mager',kind='other',translation='постный',example='Das Fleisch ist mager.',pronunciation='x',sense='нежирный',usage_context='о мясе')],provenance={'source':'test','model':'test','source_request':'add mager'})
            committed = await words.commit_pending(database,learner['id'],proposed['pending_id'])
            word_id = committed['word_ids'][0]
            task = await scheduler.create_task(database,learner['id'],word_id=word_id,task_type='flashcard_ru_de')
            await scheduler.submit_answer(database,learner['id'],task['task_id'],'mager')
            self.assertIsNone(await issues.report(database,learner['id']+1,task['task_id'],'card'))
            issue = await issues.report(database,learner['id'],task['task_id'],'grading')
            repeated = await issues.report(database,learner['id'],task['task_id'],'card')
            self.assertEqual(issue['id'],repeated['id'])
            self.assertEqual(repeated['category'],'grading')
            await issues.add_note(database,learner['id'],issue['id'],'Ошибочная оценка')
            self.assertIsNone(await issues.add_note(database,learner['id']+1,issue['id'],'Чужая пометка'))
            async with database.connection() as conn:
                row = await db.fetch_one(conn,'SELECT * FROM words WHERE id=%s',(word_id,))
                before = await db.fetch_one(conn,'SELECT * FROM progress WHERE word_id=%s',(word_id,))
                self.assertEqual(row['card_status'],'active')
                version = await db.fetch_one(conn,'SELECT * FROM card_versions WHERE word_id=%s',(word_id,))
                self.assertEqual(version['provenance']['source_request'],'add mager')
            await issues.resolve(database,learner['id'],issue['id'],resolution='Оценка проверена',expected_card=row['card'],expected_reason='Ошибочная оценка')
            second = await issues.report(database,learner['id'],task['task_id'],'card')
            async with database.connection() as conn:
                self.assertEqual((await db.fetch_one(conn,'SELECT card_status FROM words WHERE id=%s',(word_id,)))['card_status'],'needs_fix')
            with self.assertRaisesRegex(ValueError,'changed'):
                await issues.resolve(database,learner['id'],second['id'],resolution='review',expected_card={})
            fields={k:v for k,v in row['card'].items() if k in words.WordCard.model_fields}
            fields['usage_context']='о низком содержании жира в мясе'
            await issues.resolve(database,learner['id'],second['id'],resolution='Уточнён контекст',fields=fields,expected_card=row['card'])
            self.assertEqual(await issues.list_open(database,learner['id']),[])
            async with database.connection() as conn:
                self.assertEqual((await db.fetch_one(conn,'SELECT * FROM progress WHERE word_id=%s',(word_id,))),before)
                self.assertEqual((await db.fetch_one(conn,'SELECT count(*) n FROM card_versions WHERE word_id=%s',(word_id,)))['n'],2)
                saved=await db.fetch_one(conn,'SELECT * FROM issue_reports WHERE id=%s',(issue['id'],))
                self.assertEqual(saved['reason'],'Ошибочная оценка')
                self.assertEqual(saved['task_snapshot']['id'],task['task_id'])

class ReviewedCorpusTests(unittest.IsolatedAsyncioTestCase):
    async def test_all_sixteen_reviewed_cases_have_generatable_material(self):
        cases=json.loads((Path(__file__).parent/'fixtures/card_review_cases.json').read_text())
        self.assertEqual(len(cases),16)
        for case in cases:
            with self.subTest(word_id=case['word_id']):
                raw={k:v for k,v in case['card'].items() if k in words.WordCard.model_fields}
                raw.update(case['patch'])
                card,_=words.validate_card('de',raw)
                checked=await preflight(card.to_word(),'de')
                self.assertTrue(checked['exercises'])
                if case['word_id']==225:
                    generated=checked['exercises'][0]
                    self.assertEqual(generated['expected']['lemma'],'sich vorstellen')
                    self.assertEqual(card.lemma,'sich etwas vorstellen')
                if case['word_id']==291:
                    generated=next(e for e in checked['exercises'] if e['type']=='cloze')
                    self.assertEqual(generated['expected']['answer'],'schweigt')
                    self.assertNotIn('____ schweigt',generated['payload']['prompt'])
                if case['word_id']==519:
                    generated=checked['exercises'][0]
                    self.assertEqual(generated['expected']['headword'],'die Ballaststoffe')
                if case['word_id'] in {505,517,526,568,574}:
                    self.assertIn('Ситуация:',checked['exercises'][0]['payload']['prompt'])


class GraderDisagreementTests(unittest.IsolatedAsyncioTestCase):
    async def test_disagreement_defers_without_false_acceptance(self):
        from bot.grader import TutorGraderService
        from bot.config import Settings
        from vocab.grading import AnswerGrade
        from pydantic import SecretStr
        answers=iter([AnswerGrade(decision='accepted',feedback_ru='Подходит.',target_reproduced=False),AnswerGrade(decision='rejected',feedback_ru='eng означает узкий, не постный.')])
        calls=[]
        async def runner(agent,payload,**kwargs):
            calls.append(json.loads(payload))
            grade=next(answers)
            return SimpleNamespace(final_output_as=lambda *a,**kw:grade,context_wrapper=SimpleNamespace(usage=SimpleNamespace(input_tokens=1,output_tokens=1)))
        service=TutorGraderService(Settings(TELEGRAM_BOT_TOKEN='test',DATABASE_URL='unused',OWNER_CHAT_ID=1,OPENAI_API_KEY=SecretStr('test-key')),runner=runner)
        with patch('bot.grader.llm.reserve',AsyncMock(return_value=1)),patch('bot.grader.llm.reconcile',AsyncMock()):
            result=await service.grade(object(),{'id':1},context={'language':'de','word':'mager','prompt':'Скажи по-немецки: худой; постный'},answer='eng')
        self.assertFalse(result.task_valid)
        self.assertIsNone(result.comparison_expression)
        self.assertNotIn('tracked_expression_for_progress_only',calls[1])
