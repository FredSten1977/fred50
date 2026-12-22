-- Blodprøven søndag (golf-repair). Når legevakten har åpnet, svarer hver pasient på noen
-- spørsmål om formen. Ved bussdøra åpner verten promille-gjetningen (guess_open_at): de gjetter,
-- blåser, og verten taster inn målingen. Før det nevner appen verken promille eller måling, så
-- ingen drikker for å vinne. Resultatene og resepten er skjult til verten viser dem.
-- Ren moro: appen sier aldri noe om hvem som kan kjøre.

-- Promille lagres i hundredeler (0,85 ‰ = 85), så vi slipper flyttall.
CREATE TABLE golf_blodprove (
  guest_id INTEGER PRIMARY KEY REFERENCES guests(id) ON DELETE CASCADE,
  guess INTEGER CHECK (guess IS NULL OR guess BETWEEN 0 AND 500),
  sleep_hours INTEGER CHECK (sleep_hours IS NULL OR sleep_hours BETWEEN 0 AND 14),
  headache INTEGER CHECK (headache IS NULL OR headache BETWEEN 1 AND 5),
  way_home TEXT,
  last_drink TEXT,
  answered_at TEXT,
  measured INTEGER CHECK (measured IS NULL OR measured BETWEEN 0 AND 500),
  measured_at TEXT
);

-- Én rad (id = 1). guess_open_at settes når verten åpner gjetningen ved bussdøra. revealed_at settes når verten viser resultatene på bussen.
-- prize_1..3 er «resepten» til de tre med høyest måling. Verten kan endre teksten.
CREATE TABLE golf_blodprove_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  guess_open_at TEXT,
  revealed_at TEXT,
  prize_1 TEXT NOT NULL,
  prize_2 TEXT NOT NULL,
  prize_3 TEXT NOT NULL
);
INSERT INTO golf_blodprove_state (id, prize_1, prize_2, prize_3)
VALUES (1, '3 mulligans', '2 mulligans', '1 mulligan');
