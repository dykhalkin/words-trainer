-- Live voice lessons: one goal each, a daily limit per learner, and a result for the next lesson.
ALTER TABLE users ADD COLUMN talk_minutes_per_day integer NOT NULL DEFAULT 10
    CHECK (talk_minutes_per_day BETWEEN 0 AND 60);

CREATE TABLE talk_lessons (
    id text PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    language text NOT NULL,
    status text NOT NULL DEFAULT 'prepared'
        CHECK (status IN ('prepared', 'started', 'ended', 'finished', 'failed')),
    plan jsonb NOT NULL,
    provider text,
    external_id text,
    prompt_version text,
    reserved_seconds integer NOT NULL DEFAULT 0,
    duration_seconds integer,
    result jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    started_at timestamptz,
    UNIQUE (provider, external_id)
);
CREATE INDEX talk_lessons_user_idx ON talk_lessons(user_id, created_at DESC);
