-- Lagscore etter golf-repair. Selve scoren føres i en annen app; her taster verten inn én
-- sluttscore per lag for å kåre vinneren i bursdagsappen. Høyest poengsum vinner, og lag med
-- lik poengsum deler plassen. Ingen deltaker ser noe før verten kårer vinneren
-- (golf_info.winner_announced_at). team_id er lagnummeret i golf_teams (0016), uten FK, som
-- lagbildet i 0017, så scoren blir liggende om verten midlertidig fjerner et lag.
CREATE TABLE golf_team_scores (
  team_id INTEGER PRIMARY KEY CHECK (team_id BETWEEN 1 AND 8),
  score INTEGER NOT NULL,
  updated_at TEXT NOT NULL
);

ALTER TABLE golf_info ADD COLUMN winner_announced_at TEXT;
