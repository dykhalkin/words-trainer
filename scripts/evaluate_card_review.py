#!/usr/bin/env python3
"""Small opt-in live grader eval on reviewed, non-identifying exercise examples.

Calls the configured grader API and accounts for both verification calls in a temporary
local test database. Does not write to the learner database or change SRS progress.
"""
from __future__ import annotations
import argparse
import asyncio
import json
import os
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from bot.config import load_settings
from bot.grader import TutorGraderService
from tests.support import temporary_database
from vocab import words

async def main(args):
    if not args.live:
        raise SystemExit('Pass --live to authorize calls to the configured model.')
    settings=load_settings()
    os.environ['TEST_DATABASE_URL']=settings.database_url
    cases=json.loads((Path(__file__).resolve().parents[1]/'tests/fixtures/card_review_cases.json').read_text())
    expected={225:{'rejected'},271:{'accepted'},272:{'rejected'},275:{'rejected'},278:{'partial'},284:{'accepted'},291:{'accepted'},505:{'accepted'},517:{'accepted'},519:{'accepted'},526:{'accepted'},548:{'partial','rejected'},567:{'accepted'},568:{'accepted'},572:{'partial'},574:{'rejected'}}
    results=[]
    async with temporary_database() as database:
        learner=await words.bootstrap_user(database,name='review-eval',chat_id=999)
        grader=TutorGraderService(settings)
        for case in cases:
            wid=case['word_id'];answer=case['answer'];prompt=case['prompt'];hint=case['hint'];objective='recall';constraints={}
            if case['exercise_type']=='phrase_context':
                objective='target_usage';constraints={'required_target':case['card']['lemma']}
                prompt+=' Напиши полное предложение; копирование фразы не считается ответом.'
                answer=case['card']['example'] if wid==271 else case['card']['lemma']
            if wid==291:
                prompt='Вставь пропущенное слово: Er ________ dazu.';answer='schweigt'
            context={'language':'de','answer_language':'de','exercise_type':case['exercise_type'],'prompt':prompt,'hint':hint,'word':case['card']['lemma'],'objective':objective,'visible_constraints':constraints}
            grade=await grader.grade(database,learner,context=context,answer=answer)
            passed=grade.task_valid and grade.decision in expected[wid]
            results.append({'word_id':wid,'passed':passed,'expected':sorted(expected[wid]),'grade':grade.model_dump()})
            print(json.dumps(results[-1],ensure_ascii=False),flush=True)
    args.output.write_text(json.dumps({'model':grader.model,'results':results},ensure_ascii=False,indent=2)+'\n')
    if not all(r['passed'] for r in results):
        raise SystemExit(1)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--live',action='store_true')
    parser.add_argument('--output',type=Path,required=True)
    asyncio.run(main(parser.parse_args()))
