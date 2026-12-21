-- A device that shows Lock Screen quizzes replaces the chat reminders.
ALTER TABLE app_devices ADD COLUMN quiz_on BOOLEAN NOT NULL DEFAULT FALSE;
