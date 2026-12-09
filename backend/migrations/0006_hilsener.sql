-- Hilsener til Fredrik: en skriftlig tale fra hver gjest som vil skrive.
-- Bare verten (is_host = 1) kan lese dem; en gjest ser bare sin egen.
CREATE TABLE greetings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL UNIQUE REFERENCES guests(id) ON DELETE CASCADE,
  text TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
