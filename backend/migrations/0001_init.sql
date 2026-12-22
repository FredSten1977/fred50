-- Gjester logger inn med en firesifret kode. Verten (Fredrik) er is_host = 1.
CREATE TABLE guests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  plus_one INTEGER NOT NULL DEFAULT 0,
  is_host INTEGER NOT NULL DEFAULT 0,
  rsvp TEXT NOT NULL DEFAULT 'pending', -- pending | coming | maybe | declined
  created_at TEXT NOT NULL
);

CREATE TABLE sessions (
  token TEXT PRIMARY KEY,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL
);

CREATE TABLE device_tokens (
  token TEXT PRIMARY KEY,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  environment TEXT NOT NULL DEFAULT 'production',
  updated_at TEXT NOT NULL
);

-- Låtforslag. Verten godkjenner hver låt inn i én liste: early | late | dj.
CREATE TABLE songs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  spotify_id TEXT NOT NULL,
  title TEXT NOT NULL,
  artist TEXT NOT NULL,
  image_url TEXT,
  status TEXT NOT NULL DEFAULT 'pending', -- pending | approved | rejected
  list TEXT,
  created_at TEXT NOT NULL,
  decided_at TEXT
);
CREATE INDEX songs_status ON songs(status);

CREATE TABLE posts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  text TEXT NOT NULL DEFAULT '',
  media_key TEXT,
  media_type TEXT, -- image | video
  pinned INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE post_likes (
  post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  PRIMARY KEY (post_id, guest_id)
);

CREATE TABLE memories (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  year INTEGER NOT NULL,
  text TEXT NOT NULL DEFAULT '',
  media_key TEXT,
  media_type TEXT,
  created_at TEXT NOT NULL
);

-- Meldinger fra gjest til vert. kind = decline (avmelding) | message.
CREATE TABLE messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  kind TEXT NOT NULL DEFAULT 'message',
  text TEXT NOT NULL,
  is_read INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

-- Beskjeder fra verten til alle gjestene (sendes også som push).
CREATE TABLE broadcasts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  important INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

-- Verten og de første testerne. Flere gjester legger verten inn i appen.
INSERT INTO guests (code, name, plus_one, is_host, rsvp, created_at) VALUES
  ('5050', 'Fredrik', 0, 1, 'coming', '2026-12-09T00:00:00Z'),
  ('4763', 'Veronica Falch', 0, 0, 'pending', '2026-12-09T00:00:00Z'),
  ('3816', 'Christian Stenseng', 0, 0, 'pending', '2026-12-09T00:00:00Z');
