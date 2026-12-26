"""Durable, learner-owned reports and reviewed card revisions."""
from __future__ import annotations

from psycopg.types.json import Jsonb
from . import choices, db, words
from .languages import normalize_lemma
from .quality import preflight

# Tasks whose question may come from a prepared set; the app reports without naming the task.
CHOICE_TASKS = {'choice', 'gap_choice', 'recognition', 'ios_report'}


async def report(database, user_id: int, task_id: str, category: str):
    if category not in {'card', 'exercise', 'grading'}:
        raise ValueError('unknown report category')
    async with database.connection() as conn:
        async with conn.transaction():
            row = await db.fetch_one(conn, '''SELECT t.*, w.card, w.language, w.kind, w.deck_id FROM tasks t
                JOIN words w ON w.id=t.word_id WHERE t.id=%s AND t.user_id=%s
                AND t.status='answered' FOR UPDATE OF w''', (task_id, user_id))
            if not row:
                return None
            # Let PostgreSQL serialize timestamps in the immutable task snapshot.
            result = await conn.execute('''INSERT INTO issue_reports
                (user_id,word_id,task_id,category,card_snapshot,task_snapshot)
                SELECT %s,%s,t.id,%s,%s,to_jsonb(t) FROM tasks t WHERE t.id=%s
                ON CONFLICT (user_id,task_id) WHERE status='open' AND task_id IS NOT NULL
                DO UPDATE SET category=issue_reports.category RETURNING *''',
                (user_id,row['word_id'],category,Jsonb(row['card']),task_id))
            issue = await result.fetchone()
            if category == 'exercise' and row['type'] in CHOICE_TASKS:
                await choices.discard(conn, row['language'], db.word_from_row({**row, 'id': row['word_id']}))
            if issue['category'] == 'card':
                await conn.execute('''UPDATE words SET card_status='needs_fix',needs_fix_at=now(),
                    needs_fix_task_id=%s,needs_fix_reason=%s
                    WHERE id=%s AND user_id=%s''', (task_id,issue['reason'] or 'Ожидается комментарий пользователя',row['word_id'],user_id))
                await conn.execute("UPDATE tasks SET status='voided',voided_at=now() WHERE word_id=%s AND user_id=%s AND status='open'", (row['word_id'],user_id))
                await conn.execute("UPDATE answer_evaluations SET status='discarded',finished_at=now() WHERE task_id IN (SELECT id FROM tasks WHERE word_id=%s AND user_id=%s) AND status='pending'", (row['word_id'],user_id))
            return issue

async def add_note(database, user_id: int, issue_id: int, reason: str):
    if not 3 <= len(reason.strip()) <= 2000:
        raise ValueError('comment must contain 3 to 2000 characters')
    async with database.connection() as conn:
        async with conn.transaction():
            owned = await db.fetch_one(conn, "SELECT word_id FROM issue_reports WHERE id=%s AND user_id=%s AND status='open'", (issue_id,user_id))
            if not owned:
                return None
            await conn.execute('SELECT id FROM words WHERE id=%s FOR UPDATE', (owned['word_id'],))
            result = await conn.execute("UPDATE issue_reports SET reason=%s WHERE id=%s AND user_id=%s AND status='open' RETURNING *", (reason.strip(),issue_id,user_id))
            issue = await result.fetchone()
            if issue and issue['category']=='card':
                await conn.execute("UPDATE words SET needs_fix_reason=%s WHERE id=%s AND user_id=%s AND needs_fix_task_id=%s AND card_status='needs_fix'", (reason.strip(),issue['word_id'],user_id,issue['task_id']))
            return issue

async def list_open(database, user_id: int, *, limit=100, offset=0, deck_id=None):
    async with database.connection() as conn:
        return await db.fetch_all(conn, '''SELECT i.*,w.lemma,d.name deck_name FROM issue_reports i
            JOIN words w ON w.id=i.word_id JOIN decks d ON d.id=w.deck_id
            WHERE i.user_id=%s AND i.status='open' AND (%s::bigint IS NULL OR w.deck_id=%s) ORDER BY i.created_at DESC,i.id
            LIMIT %s OFFSET %s''', (user_id,deck_id,deck_id,limit,offset))

async def resolve(database, user_id: int, issue_id: int, *, resolution: str,
                  fields=None, category=None, expected_card=None, expected_reason=None):
    if not resolution.strip():
        raise ValueError('review resolution is required')
    if category is not None and category not in {'card','exercise','grading','unclear'}:
        raise ValueError('invalid category')
    async with database.connection() as conn:
        async with conn.transaction():
            owned = await db.fetch_one(conn, "SELECT word_id FROM issue_reports WHERE id=%s AND user_id=%s AND status='open'", (issue_id,user_id))
            if not owned:
                raise LookupError('open report not found')
            await conn.execute('SELECT id FROM words WHERE id=%s FOR UPDATE', (owned['word_id'],))
            issue = await db.fetch_one(conn, "SELECT * FROM issue_reports WHERE id=%s AND user_id=%s AND status='open' FOR UPDATE", (issue_id,user_id))
            if not issue:
                raise LookupError('open report not found')
            row = await db.fetch_one(conn, 'SELECT * FROM words WHERE id=%s AND user_id=%s FOR UPDATE', (issue['word_id'],user_id))
            if expected_card is not None and row['card'] != expected_card:
                raise ValueError('card changed since review')
            if expected_reason is not None and issue['reason'] != expected_reason:
                raise ValueError('report changed since review')
            if fields is not None:
                card, warnings = words.validate_card(row['language'],fields)
                word = card.to_word(source_file='review')
                check = await preflight(word,row['language'])
                after = db.word_to_card(word)
                await conn.execute('''INSERT INTO card_versions(word_id,user_id,before_card,after_card,provenance,validation)
                    VALUES (%s,%s,%s,%s,%s,%s)''', (row['id'],user_id,Jsonb(row['card']),Jsonb(after),Jsonb({'source':'review','issue_id':issue_id,'resolution':resolution}),Jsonb({'warnings':warnings,'preflight':check})))
                await conn.execute('UPDATE words SET lemma=%s,lemma_key=%s,kind=%s,card=%s,modified_at=now() WHERE id=%s', (word.lemma,normalize_lemma(row['language'],word.lemma),word.kind,Jsonb(after),row['id']))
            await conn.execute("UPDATE issue_reports SET status='resolved',resolution=%s,category=COALESCE(%s,category),resolved_at=now() WHERE id=%s", (resolution,category,issue_id))
            # Other unresolved card reports still quarantine the word.
            await conn.execute('''UPDATE words SET card_status='active',needs_fix_at=NULL,
                needs_fix_reason=NULL,needs_fix_task_id=NULL WHERE id=%s AND NOT EXISTS
                (SELECT 1 FROM issue_reports WHERE word_id=%s AND status='open' AND category IN ('card','unclear'))''', (row['id'],row['id']))
            return {'issue_id':issue_id,'word_id':row['id'],'resolved':True}
