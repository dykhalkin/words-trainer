#!/usr/bin/env python3
"""Apply an explicitly reviewed manifest, with optimistic checks and immutable history.

Default is validation only. The snapshot and manifest contain private learner data and
belong in ignored backups/, not in source control. Existing SRS history is preserved.
"""
from __future__ import annotations

from contextlib import asynccontextmanager
import argparse
import asyncio
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bot.config import load_settings
from vocab import db, issues, words
from vocab.quality import preflight


async def main(args):
    original = {row['id']:row for row in json.loads(args.snapshot.read_text())}
    plan = json.loads(args.manifest.read_text())
    if len({item['word_id'] for item in plan}) != len(plan):
        raise ValueError('duplicate review entries')
    prepared = []
    for item in plan:
        row = original[item['word_id']]
        if row['user_id'] != item['user_id'] or row['needs_fix_task_id'] != item['task_id']:
            raise ValueError('review identity mismatch')
        fields = None
        if item['patch']:
            fields = {key:value for key,value in row['card'].items() if key in words.WordCard.model_fields}
            fields.update(item['patch'])
            card, _ = words.validate_card(row['language'],fields)
            await preflight(card.to_word(),row['language'])
        prepared.append((item,row,fields))
    if not args.apply:
        print(json.dumps({'validated':len(prepared),'resolve':sum(i['resolve'] for i,_,_ in prepared)},ensure_ascii=False))
        return
    database = db.Database(load_settings().database_url)
    await database.open(migrate=False)
    try:
        await database.migrate()
        done=[]
        async with database.connection() as conn:
            async with conn.transaction():
                class BoundDatabase:
                    @asynccontextmanager
                    async def connection(self):
                        yield conn
                scoped = BoundDatabase()
                # All rows are locked in word-id order before any report is resolved.
                for item,row,_ in sorted(prepared,key=lambda entry:entry[1]['id']):
                    live = await db.fetch_one(conn,'SELECT * FROM words WHERE id=%s AND user_id=%s FOR UPDATE',(row['id'],row['user_id']))
                    if not live or live['card'] != row['card'] or live['needs_fix_reason'] != row['needs_fix_reason'] or live['needs_fix_task_id'] != row['needs_fix_task_id'] or live['card_status'] != 'needs_fix':
                        raise ValueError(f"card/report changed since snapshot: {row['id']}")
                for item,row,fields in prepared:
                    if not item['resolve']:
                        continue
                    report = await db.fetch_one(conn,"SELECT id FROM issue_reports WHERE user_id=%s AND word_id=%s AND task_id=%s AND status='open'",(row['user_id'],row['id'],item['task_id']))
                    if not report:
                        raise ValueError(f"missing open report: {row['id']}")
                    done.append(await issues.resolve(scoped,row['user_id'],report['id'],resolution=item['resolution'],category=item['category'],fields=fields,expected_card=row['card'],expected_reason=row['needs_fix_reason'] or ''))
        print(json.dumps({'resolved':done,'left_open':[i['word_id'] for i,_,_ in prepared if not i['resolve']]},ensure_ascii=False))
    finally:
        await database.close()


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--snapshot',type=Path,required=True)
    parser.add_argument('--manifest',type=Path,required=True)
    parser.add_argument('--apply',action='store_true')
    asyncio.run(main(parser.parse_args()))
