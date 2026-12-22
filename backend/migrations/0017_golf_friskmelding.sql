-- Friskmelding etter golf-repair: verten skriver en tittel (og en kort tekst) til hver deltaker,
-- og laster opp ett lagbilde per lag. Ingen ser noe før verten sender friskmeldingene
-- (golf_info.discharged_at). Tilgangen styres i backend, se golf_discharge.ts.
CREATE TABLE golf_discharges (
  guest_id INTEGER PRIMARY KEY REFERENCES guests(id) ON DELETE CASCADE,
  title TEXT NOT NULL DEFAULT '',
  note TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL
);

-- Lagbildet. team_id er lagnummeret i golf_teams (0016), uten FK, så bildet blir
-- liggende om verten midlertidig fjerner et lag.
CREATE TABLE golf_team_photos (
  team_id INTEGER PRIMARY KEY,
  photo_key TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

ALTER TABLE golf_info ADD COLUMN discharged_at TEXT;
