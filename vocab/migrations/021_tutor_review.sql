-- Set when the learner allows reviews of their tutor conversations; only later ones are reviewed.
ALTER TABLE users ADD COLUMN tutor_review_since TIMESTAMPTZ;

-- Which instructions produced an answer, so that a pattern can be tied to a tutor version.
ALTER TABLE chat_messages ADD COLUMN prompt_version TEXT;

CREATE TABLE tutor_conversations (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    provider TEXT NOT NULL,
    external_id TEXT NOT NULL,
    prompt_version TEXT NOT NULL,
    started_at TIMESTAMPTZ NOT NULL,
    duration_seconds INTEGER NOT NULL CHECK (duration_seconds >= 0),
    transcript JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (provider, external_id)
);
CREATE INDEX tutor_conversations_user ON tutor_conversations(user_id, started_at DESC);

-- What reviews found. Findings outlive the conversations, so they must not quote learners.
CREATE TABLE tutor_findings (
    id BIGSERIAL PRIMARY KEY,
    pattern TEXT NOT NULL UNIQUE,
    description TEXT NOT NULL,
    seen_count INTEGER NOT NULL DEFAULT 1,
    first_version TEXT NOT NULL,
    last_version TEXT NOT NULL,
    fixed_in TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
