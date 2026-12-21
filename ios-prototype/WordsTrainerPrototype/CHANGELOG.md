# Changelog

What changed in each version of AiLang, newest first. Versions follow [SemVer](https://semver.org).
`scripts/testflight.sh` sends the entry of the version it uploads to TestFlight as "What to Test".

## 0.2.0 — 2026-12-21

New
- The Tutor now gives real answers. Ask about grammar or a word, or request a new card.
- Cards the Tutor proposes are saved to your deck only after you tap Add.
- Explain, after an exercise, opens the Tutor with that exercise and your answer.

Better
- Free-text answers are checked faster, usually in 2–3 seconds.
- A one-letter typo in a longer word is recognised at once and shows which letter is wrong.
- A wrong or missing article is recognised at once, shows the right one, and always counts as "Not quite".

Fixed
- Tutor: the keyboard no longer blocks the tabs. Tap the conversation, drag it down, use the new hide-keyboard button, or send the message.

The Tutor and answer checking need the connection to your server.

## 0.1.0 — 2026-12-10

First TestFlight version (builds 1–4, shown as 0.1): practice and quick sessions, decks, progress, and sync with your own server.
