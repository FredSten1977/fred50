-- Minner kan nå lagres uten årstall (year = NULL). De vises bare under «Alle» i appen.
-- SQLite kan ikke fjerne NOT NULL fra en kolonne, så tabellen bygges på nytt.
-- Ingen andre tabeller peker på memories, så dette er trygt.
CREATE TABLE memories_new (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  year INTEGER,
  text TEXT NOT NULL DEFAULT '',
  media_key TEXT,
  media_type TEXT,
  created_at TEXT NOT NULL
);
INSERT INTO memories_new (id, guest_id, year, text, media_key, media_type, created_at)
  SELECT id, guest_id, year, text, media_key, media_type, created_at FROM memories;
DROP TABLE memories;
ALTER TABLE memories_new RENAME TO memories;
