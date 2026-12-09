-- Verten kan svare på meldinger (og avmeldinger) fra gjestene.
-- Ett svar per melding; svarer verten på nytt, erstattes svaret.
ALTER TABLE messages ADD COLUMN reply TEXT;
ALTER TABLE messages ADD COLUMN replied_at TEXT;
-- 0 = gjesten har ikke sett svaret ennå.
ALTER TABLE messages ADD COLUMN reply_read INTEGER NOT NULL DEFAULT 0;
