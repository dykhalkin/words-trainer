# Wordsbot operations

## Startup

1. Enable colima at login (`brew services start colima`) and verify
   `docker compose up -d` starts PostgreSQL.
2. Keep the Mac awake: `sudo pmset -a sleep 0`; auto-login is required for a
   LaunchAgent and must be checked in System Settings.
3. Run `scripts/install_launchd.sh`, then `scripts/ops_check.sh`.
4. Inspect with `launchctl print gui/$UID/com.wordsbot.bot` and `launchctl print gui/$UID/com.wordsbot.api`, and logs in
   `~/Library/Logs/wordsbot/`.

## Backups

`com.wordsbot.backup` runs a custom-format `pg_dump` daily at 03:15 and retains
14 days in `~/Library/Application Support/wordsbot/backups`. This is application
data rather than configuration, so it stays outside `~/.config/wordsbot`.
Override with `WORDSBOT_BACKUP_DIR` in the protected env file. Run
`scripts/backup_postgres.sh` manually after important imports.

## Restore drill

Stop the bot LaunchAgent, choose a non-empty dump, and run
`scripts/restore_postgres.sh BACKUP.dump`. Type the explicit confirmation. Then
run migrations, `cli.py stats`, and restart the bot. Test restores on a spare
database/container before relying on the backup schedule.

## Manager jobs

Inspect and control bot-owned jobs without executing Telegram or OpenAI work in
the CLI process:

```bash
uv run python cli.py job list
uv run python cli.py job disable weekly_digest
uv run python cli.py job run push
uv run python cli.py job runs --name push
```

Run-now requests remain in PostgreSQL until the bot claims them. Use `--force`
to enqueue a disabled job. After deploying schema changes, create a backup,
run `cli.py migrate`, restart the bot, then verify `cli.py health`, `job list`,
and `scripts/ops_check.sh`.

Migration 004 backfills old review rows from each word's deck at migration
time. That is an approximation; new reviews retain the exact answer-time deck.

Migration 006 voids open legacy `flashcard_de_ru` tasks, adds the two-phase
answer-evaluation audit trail, translates existing quiet hours into a `smart`
reminder policy, and adds persistent reminder plans/deliveries. Existing users
with equal quiet-hour bounds migrate to `off`; newly bootstrapped users also
start `off` and must opt in through `/reminders`.

Migration 008 is a forward-only compatibility repair for databases that had an
earlier draft of migration 006 applied. It completes the evaluation snapshot,
reminder refresh queue, pending-action constraint, and curator generation index;
fresh databases receive the same final schema through migrations 006–008.

Migration 019 adds `app_devices.quiz_on`. The app reports it with each sync. While a
device used in the last 3 days has its Lock Screen quiz on, the bot neither plans nor
sends that learner's reminders; `/reminders` says so.

## OpenAI roles and pricing

Tutor, answer grader, and curator are separate roles. Configure the actual
rollout models with `TUTOR_MODEL`, optional `GRADER_MODEL`, and `CURATOR_MODEL`.
Set the matching role-specific input/output prices in the protected env file;
the built-in model-aware defaults cover the current GPT-6 family (`gpt-6-luna` $0.10/$0.50,
`gpt-6.1-terra` $1/$5, `gpt-6.2-sol` $2/$10, `gpt-6.2-astra` $8/$40) as well as
`gpt-5-mini`/`gpt-5-nano` and legacy 5.6 models, while generic `LLM_*_USD_PER_MILLION`
values remain the fallback for unknown models (and local `OPENAI_BASE_URL` endpoints
like Ollama default to $0/$0). After changing a model or price, restart the bot/API and
verify reconciled `llm_usage` rows. The grader has no tools or chat history and never writes
reviews or progress; core does so only after validating its structured verdict.

### Tutor reviews

See [tutor-review.md](tutor-review.md).

### Hard choice questions (Codex)

The `choice_sets` job writes and checks questions with the Codex CLI on the owner's ChatGPT
subscription. Set `CODEX_PATH` (for example `/opt/homebrew/bin/codex`) to switch it on; without it
nothing is prepared. It runs between midnight and 7:00, 10 cards per request pair, 50 cards a night.
After a failure it waits until the next night. If `cli.py job runs --name choice_sets` shows that
Codex did not answer, run `codex logout` and `codex login`. Before adding more customers, check that
the subscription's terms allow this use.

### Voice lessons (Talk)

Talk runs on ElevenLabs and needs `ELEVENLABS_API_KEY` (with access to agents) and
`ELEVENLABS_AGENT_ID` in the env file, plus `ANTHROPIC_API_KEY` for the result after each call. The
app hides Talk without them. Each lesson sends its own instructions, so the agent holds only the
voice and call settings from `agent_config()` in `bot/talk.py`.

```bash
uv run python cli.py tutor talk-agent                          # create the agent or update its settings
uv run python cli.py --user NAME user settings --talk-minutes 20   # live minutes a day; 0 switches Talk off
```

A new agent id has to be added to the env file by hand; restart the API afterwards. Only calls cost
ElevenLabs credits, about $0.09 a minute. The result costs about $0.01 to $0.03 from the learner's
monthly AI budget.

### Claude tutor chat

`TUTOR_PROVIDER=anthropic` plus `ANTHROPIC_API_KEY` moves only the tutor chat, in both Telegram
and the app (`/api/v1/tutor/*`), to Claude
(`CLAUDE_TUTOR_MODEL`, default `claude-sonnet-5-6`). Context generation and curation keep
using the OpenAI settings, including `TUTOR_MODEL`. Claude prices, with cache writes and reads, are
built in (`CLAUDE_PRICES` in `bot/config.py`); `TUTOR_*_USD_PER_MILLION` and a local
`OPENAI_BASE_URL` do not affect them. To roll back, set `TUTOR_PROVIDER=openai` and restart the bot and the API.

`GRADER_PROVIDER=anthropic` does the same for answer grading (`CLAUDE_GRADER_MODEL`, default
`claude-sonnet-5-6`, low effort). The grader and the verifier run at the same time. If either Claude
call fails or takes over 6 seconds, both are repeated on the OpenAI grader when it is configured;
`answer_evaluations.model` shows which model graded. Punctuation differences, single-letter typos
and article errors never reach a model: `vocab/quick_check.py` settles them. To roll back, set
`GRADER_PROVIDER=openai` and restart both services.

## Reminder delivery

`job_controls` enables or disables global infrastructure only. `/reminders`
mutates a learner-owned `reminder_policies` row and enqueues a refresh request;
the live bot is the sole OpenAI and Telegram executor. A policy change cancels
all unclaimed deliveries from the old revision. A manual replan preserves the
15-minute freeze window. At claim time the bot rechecks policy revision, local
window, execution grace, minimum gap, active long sessions, recent practice,
and due words.

Useful read-only diagnostics:

```sql
-- Answers waiting for or failed by the semantic grader.
SELECT e.id, e.user_id, e.task_id, e.status, e.model, e.error,
       e.created_at, e.finished_at
FROM answer_evaluations e
WHERE e.status IN ('pending', 'failed')
ORDER BY e.created_at DESC;

-- Reviews and their deterministic/tutor/learner provenance.
SELECT id, user_id, task_id, quality, grading_source,
       answer_evaluation_id, grader_feedback, created_at
FROM reviews
ORDER BY created_at DESC
LIMIT 100;

-- Current learner policy and outstanding curator refreshes.
SELECT rp.*, rr.requested_revision, rr.requested_generation, rr.requested_at
FROM reminder_policies rp
LEFT JOIN reminder_refresh_requests rr USING (user_id)
ORDER BY rp.user_id;

-- Planned, claimed, sent, skipped, cancelled, or failed reminders.
SELECT id, user_id, status, source, reminder_revision, scheduled_for,
       claimed_at, sent_at, skip_reason, error
FROM deliveries
WHERE kind = 'push'
ORDER BY coalesce(scheduled_for, claimed_at) DESC
LIMIT 200;
```

## Failure posture

- PostgreSQL unavailable: the bot drops grading and reports storage outage; it
  never guesses or queues progress in memory.
- OpenAI unavailable/over budget: tutor chat fails closed; a free-text mismatch
  remains an open task with no review/SRS mutation and exposes retry/mark-wrong
  controls; curator scheduling falls back to validated due-only planning.
- Ambiguous Telegram send timeout: delivery remains claimed, preferring one
  missed reminder over a duplicate family notification.
- Spouse onboarding: add `SPOUSE_CHAT_ID`, rerun `user bootstrap`, and restart;
  all decks and progress remain independent.
