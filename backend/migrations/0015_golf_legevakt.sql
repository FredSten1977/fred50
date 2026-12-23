-- Legevakten søndag morgen (golf-repair): kl. 09:00 norsk tid 25. april 2027 får de som har
-- sagt ja varselet «Legevakten er åpen». De melder dagsformen fra 1 til 10, og de dårligste
-- havner øverst på akuttlisten. Bare de som har sagt ja (og verten) ser listen (golf.ts).

-- Én rad (id = 1). opens_at er i UTC (09:00 sommertid = 07:00Z). notified_at settes når
-- varselet er sendt, så cron-jobben bare sender det én gang.
CREATE TABLE golf_legevakt (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  opens_at TEXT NOT NULL,
  notified_at TEXT
);
INSERT INTO golf_legevakt (id, opens_at) VALUES (1, '2027-04-25T07:00:00Z');

-- Dagsformen hver pasient har meldt. Kan endres utover morgenen.
CREATE TABLE golf_condition (
  guest_id INTEGER PRIMARY KEY REFERENCES guests(id) ON DELETE CASCADE,
  score INTEGER NOT NULL CHECK (score BETWEEN 1 AND 10),
  updated_at TEXT NOT NULL
);
