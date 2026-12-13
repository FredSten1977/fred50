-- Bilder og video i hilsenen til Fredrik. Filene ligger i MEDIA (R2), lastet opp med POST /media.
-- Rekkefølgen (position) er den gjesten valgte. Raden forsvinner sammen med hilsenen.
CREATE TABLE greeting_media (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  greeting_id INTEGER NOT NULL REFERENCES greetings(id) ON DELETE CASCADE,
  media_key TEXT NOT NULL,
  media_type TEXT NOT NULL,
  position INTEGER NOT NULL
);
CREATE INDEX greeting_media_greeting ON greeting_media (greeting_id, position);
