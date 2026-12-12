-- DJ-sett fra SoundCloud. Gjestene søker i SoundCloud når de har valgt DJ set,
-- og godkjente sett legges i Fredriks SoundCloud-spilleliste.

-- Hvor låten kommer fra. For SoundCloud ligger sporets URN (soundcloud:tracks:123)
-- i spotify_id, så duplikatsjekken virker på tvers av kildene.
ALTER TABLE songs ADD COLUMN source TEXT NOT NULL DEFAULT 'spotify';
-- Lenke til låten/settet (brukes til forhåndslytting av SoundCloud-sett).
ALTER TABLE songs ADD COLUMN url TEXT;

-- Fredriks SoundCloud-innlogging og spillelisten backenden har laget. Bare én rad (id = 1).
-- Refresh token gis aldri ut av API-et.
CREATE TABLE soundcloud_auth (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  refresh_token TEXT NOT NULL,
  access_token TEXT,
  expires_at INTEGER,
  soundcloud_user TEXT,
  playlist_urn TEXT,
  playlist_url TEXT,
  updated_at TEXT NOT NULL
);

-- Engangsnøkler for innloggingen (OAuth state + PKCE), gyldige i 10 minutter.
CREATE TABLE soundcloud_oauth_states (
  state TEXT PRIMARY KEY,
  verifier TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

-- App-tokenet for søk. SoundCloud gir bare 50 tokens per 12 timer, så det deles mellom Worker-instansene.
CREATE TABLE soundcloud_app_token (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  access_token TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
