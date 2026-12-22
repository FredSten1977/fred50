-- Fredriks Spotify-innlogging, så backenden kan legge godkjente låter i spillelistene.
-- Bare én rad (id = 1). Refresh token gis aldri ut av API-et.
CREATE TABLE spotify_auth (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  refresh_token TEXT NOT NULL,
  access_token TEXT,
  expires_at INTEGER,
  spotify_user TEXT,
  updated_at TEXT NOT NULL
);

-- Engangsnøkler for innloggingen (OAuth state), gyldige i 10 minutter.
CREATE TABLE spotify_oauth_states (
  state TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL
);

-- Hvilken Spotify-liste låten faktisk ligger i (null = ikke lagt inn ennå).
ALTER TABLE songs ADD COLUMN playlist_synced TEXT;
