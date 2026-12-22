-- Lagene til golf-repair. Fredrik setter lagene selv i vertsdelen, og de er skjult for
-- deltakerne til han kunngjør dem på bussen (teams_announced). Banen avsløres på samme måte
-- (course_revealed), uavhengig av reveal_details som nå bare gjelder buss og program.
-- Lag-id er lagnummeret (1-8) og er stabil når folk flyttes. Verten kan stå på et lag
-- selv om han ikke har en rad i golf_invites.
CREATE TABLE golf_teams (
  id INTEGER PRIMARY KEY CHECK (id BETWEEN 1 AND 8),
  name TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL
);

CREATE TABLE golf_team_members (
  guest_id INTEGER PRIMARY KEY REFERENCES guests(id) ON DELETE CASCADE,
  team_id INTEGER NOT NULL REFERENCES golf_teams(id) ON DELETE CASCADE,
  updated_at TEXT NOT NULL
);

ALTER TABLE golf_info ADD COLUMN teams_announced INTEGER NOT NULL DEFAULT 0;
ALTER TABLE golf_info ADD COLUMN course_revealed INTEGER NOT NULL DEFAULT 0;
