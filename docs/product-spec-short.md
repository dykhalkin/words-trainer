# Vocabulary Trainer — Short Product Spec for UX Experiments

A condensed version of `product-spec.md`. It fixes **what the learner can do and what
they must be shown**, and leaves open **how**. The full spec stays authoritative for
exact rules.

- **Open for experiment:** platform, navigation, layout, visual design, input method,
  wording, how much fits on one screen, how sessions are entered and left.
- **Fixed:** the principles in section 1 and every rule stated below.

## 1. Product

A personal trainer that makes a learner *actively recall* foreign-language vocabulary
at the right moments, in sessions of a few minutes, and treats the learner fairly
when they answer with a different but valid word.

Reference configuration: a Russian-speaking learner studying German. Card
translations and situations are in the learner's native language; an app's interface,
explanations and tutor replies are in English by default; everything the learner types as an answer
is in the target language.

Principles:

1. **Recall beats recognition.** A card advances only when the learner produces the
   word themselves. Multiple choice is for new and forgotten cards.
2. **Fair grading.** A natural answer that fits the visible task is correct, even if
   it is not the word the card tracks.
3. **Honest progress.** Only an unaided reproduction of the studied word moves its
   review date. Synonyms, skips, practice modes and grading failures never help or
   hurt it.
4. **When unsure, do no harm.** If an answer cannot be graded reliably, the task ends
   with no grade and no change in progress.
5. **The learner controls the content.** AI may propose cards; only the learner's
   confirmation saves them. Any card can be reported or archived after answering.
6. **Short and unobtrusive.** Sessions take minutes; reminders come less often rather
   than more.
7. **Core training works without AI.** Choice answers and exact typed answers always
   work.

## 2. What the learner has

**Decks.** Named sets of cards. Wherever a scope is needed (training, statistics) the
learner picks one deck or **all decks**. Each language also has an **Archive** deck
that cannot be trained. The learner lists and picks decks but does not create or
rename them.

**Cards.** One learning unit with one meaning: a noun, a verb, a verb with government,
a phrase, or another word. A card carries a translation, one example sentence, a
pronunciation note, a precise sense, a short usage situation, and where relevant its
government (preposition and case). Verbs carry three tenses.

How a card is always written:

- a noun with its article (`die Praxis`); a noun learned in the plural in its plural
  form (`die Ballaststoffe`);
- a verb with government compactly (`denken an Akk`);
- a reflexive verb with its pronoun (`sich verstehen`);
- a phrase whole.

**Stages.** Every card is in one of five stages, which decides its exercise:

| Stage | Meaning | Exercise |
|---|---|---|
| New | never practised | choose the translation |
| Relearning | just answered wrong | choose the translation; back in 10 minutes |
| Familiarisation | 1–2 successes in a row | type the word |
| Consolidation | 3–4 successes | type the word, fill a gap, verb forms |
| Mastered | 5+ successes or an interval of 3 weeks | gap, grammar or recall, rarely |

With correct answers a card returns after 1 day, 3 days, about 8 days, about 3 weeks,
then months. One wrong answer at any stage sends it back to Relearning.

## 3. Exercises

| Exercise | The learner sees | The learner does |
|---|---|---|
| Recognition, target → native | "What does «word» mean?" | picks 1 of 4 translations |
| Recognition, native → target | "How do you say «translation»?" | picks 1 of 4 words |
| Recall | the sense, the usage situation, the required shape | types the word |
| Gap in a sentence | the card's example with the word or phrase blanked, plus the sense | types the missing part |
| Noun article | "Choose the correct full form" | picks der / die / das + noun |
| Noun plural | "What is the plural of «noun»?" | types the full plural |
| Verb form | verb, sense, tense and person | types the form |
| Government | "Which preposition and case?" | picks 1 of up to 4 pairs |

- Every task makes clear which language the answer is in.
- The learner picks der / die / das instead of typing it; for a plural, "die" is implied.
- Recall states the required shape: with article, with preposition and case, as a
  whole phrase, in the plural.
- Every typed task offers **Show answer and skip**.

## 4. Training modes

| Mode | Purpose | Length | Changes progress |
|---|---|---|---|
| Practice | main review of due and new cards | until nothing is left, or Stop | yes |
| Review from reminder | answer a reminder | 5 exercises | yes |
| Quick | fast warm-up, choice answers only | exactly 5 minutes | only for new and due cards |
| Context | free production in fresh situations | until Stop | no |
| Contrast | when to use which of two close words | 3 exercises | no |

Rules for all modes:

- One session and one exercise are open at a time. Starting a session ends the
  previous one.
- **Stop** is always available and shows a summary: *correct / assessed*.
- The next exercise comes automatically after each answer, except where the learner
  must tap **Next** (section 5).
- A session closes itself after 30 minutes without activity.
- A card whose answer did not count for progress is not shown again in that session.

Mode specifics:

- **Practice:** mostly due cards; every fourth exercise is a new card. A card
  answered wrong can return in the same session after 10 minutes. Ends with "nothing
  more to review right now".
- **Quick:** the direction alternates each exercise (target → native, native →
  target). At five minutes it ends with a summary; a later answer is not counted.
- **Context:** each exercise is a short situation and task written on demand, so the
  learner waits a few seconds ("creating a new context…"). Any wording that fits the
  situation is accepted. The result shows an explanation and one natural reference
  answer.
- **Contrast:** starts from two expressions the learner names, or from an accepted
  synonym. Opens with a short lesson on both expressions. Each exercise is a concrete
  situation with a gap; the options are **only the first**, **only the second**,
  **both fit**. After answering, the learner sees why each fits or not, with example
  sentences.

## 5. Answer and result

A choice answer, an exactly matching typed answer, a one-letter typo or a wrong article is graded instantly. Any other
answer shows **"Checking…"** for a few seconds. A second submission during the check
is answered with "already being checked".

| Status | When | Effect |
|---|---|---|
| **Correct** | the studied word was produced | progress advances |
| **Fits** | a valid different word (`verfügbar` for a `zugänglich` card) | counted as correct; the studied word keeps its review date |
| **Almost correct** | the studied word with a small error (`gründsätzlich`) | progress advances less |
| **Not quite** | wrong | the card returns in 10 minutes as a choice task |
| **Skipped** | the learner used Show answer | no change |
| **Could not grade** | grading was unreliable | no change, no penalty |

The result must contain:

1. the status;
2. the answer: correct as given; wrong or almost correct as *learner's answer →
   correct form*; after a skip, the correct answer; for **Fits**, also
   "Also: «studied word»";
3. the translation, when it adds information;
4. a short explanation; for a one-letter error it names the letter;
5. for **Fits**: a line saying the answer counted and the studied word keeps its date;
6. the card's government, when it has one;
7. for verbs: the third-person singular in the three tenses;
8. the card's example sentence.

Actions on every result:

- **Hear it in real speech** — opens real-speech clips containing the word;
- **Explain** — the tutor explains this result;
- **Archive** — after confirmation, removes the card from training;
- **Report a problem** — section 6.

After **Fits** the learner also gets **Differences · 3 exercises** (starts Contrast)
and **Next**; after **Could not grade**, only **Next**. In both cases the next
exercise waits for the tap.

**When grading is unavailable** the exercise stays open and the learner can **check
again**, send a **different answer**, or **continue without a grade**. This is never
presented as the learner's mistake.

## 6. Other flows

**Tutor.** A free-text conversation with a concise, friendly teacher who answers in
the native language. It can look up the learner's cards, statistics, recent results
and due cards. It never reveals the answer to an open exercise. While an exercise is
open, typed text is the answer to that exercise, not a message to the tutor.

**Adding cards.** The tutor proposes complete cards for one of the learner's decks.
The learner sees a preview — deck, each card's form and translation, usage situation,
government, any warnings — with **Add** and **Reject**. Nothing is saved before
**Add**. The outcome reads like "added 2, already existed 1".

**Report a problem.** After any answered exercise:

1. the learner chooses *error in the card*, *unclear question* or *I disagree with
   the grade*;
2. the report is saved at once. Only *error in the card* removes the card from
   training, and the learner is told which applies;
3. an optional comment (3–2000 characters) is requested. It must be given
   unmistakably as a comment to this report, so that an answer meant for the next
   exercise is never captured. The learner can skip it;
4. training resumes where it stopped.

A list of open reports shows card, category and comment.

**Reminders.**

| Setting | Values | Default |
|---|---|---|
| Mode | Smart, Off | Off |
| Active days | any set of weekdays | every day |
| Time window | start and end, may cross midnight | 09:00–21:00 |
| Frequency | once a day; every 2, 3, 4 or 6 hours; custom 1–24 hours | every 3 hours |

- Frequency is a minimum gap, not a promise; there are never more than 6 reminders
  a day.
- Every change is shown as a summary and applied only after confirmation.
- The settings view also shows the upcoming planned times, the last reminder's
  outcome with its reason (for example "skipped: you reviewed 10 minutes earlier"),
  and **Replan**.
- A reminder is a short personal message with one action, **Review 5 words**.
- Once a week, on Monday, the learner gets a short written summary of the week's
  repeated errors and weak exercise types.

**Statistics**, for all decks or one deck:

- active cards, new, started, due now;
- today: reviews and distinct cards;
- last 7 days: answers, correct answers, accuracy, and activity per day;
- cards per stage;
- overall view only: cards needing a fix and archived cards.

**Guidance.** An overview of everything the learner can start, and a "how learning
works" guide: spaced repetition, the stages and what each asks for, how answers
count, and that skips and grading failures are not errors.

## 7. States every design must cover

- Nothing to review right now.
- An answer being checked; a context exercise being created.
- AI unavailable: grading (section 5), tutor, context and contrast each say so
  clearly, and remind the learner that ordinary training still works.
- An action on an exercise that is no longer current: "this exercise is no longer
  active".
- Quick session time is up.
- Waiting for a report comment, with a way to cancel.
- Confirmations: archive, reminder changes, adding cards.
- Long lists (decks, reports) are paged.

## 8. Not covered here

Scheduling arithmetic, grading and verification rules, card validation, reminder
planning, AI roles and budget, administration, and acceptance scenarios are in
`product-spec.md`.
