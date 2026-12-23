-- «Du må oppdatere»: verten setter eldste tillatte app-bygg. Ingen rad = ingen grense,
-- så ingen gjester sperres før verten selv setter den.
CREATE TABLE IF NOT EXISTS app_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

-- Hvilket bygg hver gjest sist brukte (appen sender X-App-Build fra bygg 35).
-- NULL = eldre bygg eller ikke åpnet appen ennå.
ALTER TABLE guests ADD COLUMN app_build INTEGER;
ALTER TABLE guests ADD COLUMN app_seen_at TEXT;
