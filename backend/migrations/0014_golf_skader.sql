-- «Meld inn skade»: på festkvelden sender de som har sagt ja til golf-repair inn bilder av
-- hverandre. Bare de som har sagt ja, og verten, ser dem (styres i backend, se golf.ts).
-- Filene ligger i MEDIA (R2), lastet opp med POST /media.
CREATE TABLE golf_injuries (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  reporter_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  -- Hvem skaden gjelder. Valgfri; null om pasienten er ukjent eller slettet.
  patient_id INTEGER REFERENCES guests(id) ON DELETE SET NULL,
  media_key TEXT NOT NULL,
  media_type TEXT NOT NULL,
  caption TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);
CREATE INDEX golf_injuries_created ON golf_injuries (created_at);

-- Knappen er skjult til verten åpner legevakten (festkvelden).
ALTER TABLE golf_info ADD COLUMN injuries_open INTEGER NOT NULL DEFAULT 0;
