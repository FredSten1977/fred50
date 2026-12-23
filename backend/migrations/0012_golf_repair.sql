-- Golf-repair dagen etter festen: en hemmelig invitasjon til utvalgte gjester.
-- Verten velger gjester (selected), sender invitasjonen (invited), og gjesten svarer
-- bindende ja (accepted) eller nei (declined). Gjester uten rad her ser ingenting.
CREATE TABLE golf_invites (
  guest_id INTEGER PRIMARY KEY REFERENCES guests(id) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'selected', -- selected | invited | accepted | declined
  created_at TEXT NOT NULL,
  invited_at TEXT,
  responded_at TEXT
);

-- Det verten fyller ut selv. Én rad (id = 1). Bane, buss og program er vertens egne
-- notater til han slår på reveal_details; da ser de som har sagt ja dem i Golf-fanen.
CREATE TABLE golf_info (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  title TEXT NOT NULL,
  when_text TEXT NOT NULL,
  meet_text TEXT NOT NULL,
  invite_text TEXT NOT NULL,
  deadline TEXT NOT NULL DEFAULT '',
  -- Hva gjesten betaler selv. Står i invitasjonen før de sier bindende ja.
  cost_text TEXT NOT NULL DEFAULT 'Greenfee og drikke på bussen betaler du selv.',
  greenfee TEXT NOT NULL DEFAULT '',
  course TEXT NOT NULL DEFAULT '',
  bus_text TEXT NOT NULL DEFAULT '',
  program TEXT NOT NULL DEFAULT '',
  reveal_details INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL
);
INSERT INTO golf_info (id, title, when_text, meet_text, invite_text, updated_at) VALUES (
  1,
  'Golf-repair',
  'Søndag 25. april',
  'Oppmøte kl. 11:30 i Marstranderveien 18. Hjemme igjen ca. kl. 19.',
  'Innkalling til verksted. Diagnose: lørdagen. Behandling: golf og alkohol. Du skal ikke kjøre selv. Alt annet er en overraskelse. Påmeldingen er bindende, og hold det for deg selv!',
  '2026-12-22T00:00:00Z'
);
