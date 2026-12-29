# Changelog

What changed in each version of AiLang, newest first. Versions follow [SemVer](https://semver.org).
`scripts/testflight.sh` sends the entry of the version it uploads to TestFlight as "What to Test".

## 0.5.1 — 2026-12-29

Fixed
- Talk: if a call can't be checked, you can continue without its result instead of being stuck.
- Talk: your next lesson always builds on your latest call, also when the app was closed during it.
- Talk: after a failed connection the app no longer says that today's minutes are used up.
- Talk: closing the screen while it connects no longer leaves a call open.
- Lock Screen quiz: a word with the same meaning is never counted as a wrong answer.
- Planning the Lock Screen quiz is faster with many words.

## 0.5.0 — 2026-12-26

New
- Talk: speak live with the tutor in German. You repair your mistakes from last time, practise three words, then use them in one clear situation, 10 minutes a day.
- After each call you see which words you used without help, fix your own sentences and can turn missing words into cards.
- Choosing is much harder. You get a real sentence with a gap and four words that all look possible. Only one is right, because of how the word is really used.
- After each choice the app says why your option is right or wrong.
- These questions come in Practice, Quick and the Lock Screen quiz. They are prepared over the next nights, so at first most words still have simpler ones.
- Account & Sync: you can allow reviews of your tutor conversations, to help us find the tutor's mistakes. It is off unless you turn it on.

Changed
- "What does this mean?" now offers the meanings of words that are easy to confuse.
- Words without a prepared question get options that look alike, not the same three every time.
- Verbs with a preposition: the same preposition with the other case is now among the options.

## 0.4.1 — 2026-12-25

Changed
- Answers open with the keyboard of the language you are learning, such as German. If iOS does not have that keyboard yet, the app tells you where to add it.
- No word suggestions, autocorrect or spell check while you answer.

Fixed
- “Pick the article” no longer disappears when you press Return right after typing a noun.

## 0.4.0 — 2026-12-22

New
- Lock Screen quiz: a few questions a day from your words, as silent notifications. Press and hold one and tap your answer, without opening the app. Turn it on with the bell on the Train tab.
- Lock Screen widget: a question under the clock that changes every 20 minutes. Tap it to answer.
- Missed words come back sooner. A right tap is light practice and does not move the word's next review.
- While the quiz is on, the Telegram bot stops sending you reminders.

## 0.3.0 — 2026-12-21

New
- No more typing articles. Type the noun and tap der, die or das above the text field, before or after typing.
- If you send a noun without an article, the app asks for it instead of marking the answer wrong.
- Plurals: "die" is filled in for you. Type only the noun.

You can still type the article yourself.

- Connect with Telegram: send /app to the bot and enter the code it gives you. No server address or token to type. You can disconnect a device in the same place.
- Explanations of your answers and the Tutor's replies are now in English. Translations on your cards stay in Russian.

Fixed
- Verb forms, such as Präteritum, no longer end with "Could not grade confidently" because the check did not know the tense and person.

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
