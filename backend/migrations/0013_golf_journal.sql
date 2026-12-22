-- Pasientjournal for golf-repair: verten skriver en diagnose for hver deltaker.
-- Egen tabell, så journalen ikke forsvinner om verten fjerner og velger en gjest på nytt.
-- Bare de som har sagt ja ser journalene (styres i backend, se golf.ts).
CREATE TABLE golf_journals (
  guest_id INTEGER PRIMARY KEY REFERENCES guests(id) ON DELETE CASCADE,
  diagnosis TEXT NOT NULL DEFAULT '',
  prognosis TEXT NOT NULL DEFAULT '',
  treatment TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL
);
