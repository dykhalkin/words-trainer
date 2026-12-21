-- A blocked learner loses the bot, the app and reminders, but keeps all data.
ALTER TABLE users ADD COLUMN blocked_at TIMESTAMPTZ;

-- One-time codes the learner gets in the chat and types into the app.
CREATE TABLE app_pairing_codes (
    user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    code_hash TEXT NOT NULL UNIQUE,
    expires_at TIMESTAMPTZ NOT NULL
);

-- One token per connected device. Only its hash is stored.
CREATE TABLE app_devices (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    token_hash TEXT NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_used_at TIMESTAMPTZ
);
CREATE INDEX app_devices_user ON app_devices(user_id);

-- People who pressed Start and wait for the owner's approval. They are not learners yet.
CREATE TABLE access_requests (
    chat_id BIGINT PRIMARY KEY,
    name TEXT NOT NULL,
    username TEXT,
    requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    declined_at TIMESTAMPTZ
);
