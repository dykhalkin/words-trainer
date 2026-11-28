ALTER TABLE pending_cards ADD COLUMN provenance JSONB NOT NULL DEFAULT '{}';
ALTER TABLE pending_cards ADD COLUMN validation JSONB NOT NULL DEFAULT '[]';

CREATE TABLE card_versions (
    id BIGSERIAL PRIMARY KEY,
    word_id BIGINT NOT NULL REFERENCES words(id) ON DELETE CASCADE,
    user_id BIGINT NOT NULL,
    before_card JSONB,
    after_card JSONB NOT NULL,
    provenance JSONB NOT NULL DEFAULT '{}',
    validation JSONB NOT NULL DEFAULT '[]',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    FOREIGN KEY (word_id, user_id) REFERENCES words(id, user_id)
);

CREATE TABLE issue_reports (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    word_id BIGINT NOT NULL,
    task_id TEXT,
    category TEXT NOT NULL CHECK (category IN ('card', 'exercise', 'grading', 'unclear')),
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
    reason TEXT NOT NULL DEFAULT '',
    card_snapshot JSONB NOT NULL,
    task_snapshot JSONB,
    resolution TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at TIMESTAMPTZ,
    FOREIGN KEY (word_id, user_id) REFERENCES words(id, user_id),
    FOREIGN KEY (task_id, user_id) REFERENCES tasks(id, user_id)
);
CREATE INDEX issue_reports_open ON issue_reports(user_id, status, word_id);
CREATE UNIQUE INDEX issue_reports_open_task ON issue_reports(user_id, task_id)
    WHERE status = 'open' AND task_id IS NOT NULL;
INSERT INTO issue_reports(user_id, word_id, task_id, category, reason, card_snapshot,
                          task_snapshot, created_at)
SELECT w.user_id, w.id, w.needs_fix_task_id, 'unclear', COALESCE(w.needs_fix_reason, ''),
       w.card, to_jsonb(t), COALESCE(w.needs_fix_at, now())
FROM words w LEFT JOIN tasks t ON t.id=w.needs_fix_task_id
WHERE w.card_status='needs_fix';

-- Preserve a migration-time baseline without inventing historical model provenance.
INSERT INTO card_versions(word_id,user_id,after_card,provenance)
SELECT id,user_id,card,'{"source":"legacy_snapshot","original_model":"unknown"}'::jsonb
FROM words;
