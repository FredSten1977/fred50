-- «Hold en tale»: gjester melder seg på, toastmaster godkjenner og styrer kvelden.

-- Toastmaster styrer talene. Verten (Fredrik) ser bare navn og antall, så talene kan være en overraskelse.
ALTER TABLE guests ADD COLUMN is_toastmaster INTEGER NOT NULL DEFAULT 0;
UPDATE guests SET is_toastmaster = 1 WHERE code = '3816'; -- Christian Stenseng

CREATE TABLE speeches (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guest_id INTEGER NOT NULL REFERENCES guests(id) ON DELETE CASCADE,
  co_speakers TEXT NOT NULL DEFAULT '',   -- «og Kari»: andre som taler sammen med gjesten
  relation TEXT NOT NULL DEFAULT '',      -- hvem de er for Fredrik
  minutes INTEGER NOT NULL DEFAULT 3,
  part TEXT NOT NULL DEFAULT 'main',      -- starter | main | dessert | late (gjestens ønske)
  note TEXT NOT NULL DEFAULT '',          -- lapp til toastmaster (mikrofon, skjerm, musikk)
  status TEXT NOT NULL DEFAULT 'pending', -- pending | approved | declined
  reply TEXT NOT NULL DEFAULT '',         -- hilsen fra toastmaster når talen ikke blir med
  position INTEGER,                       -- rekkefølge i kjøreplanen (bare godkjente)
  started_at TEXT,
  ended_at TEXT,
  created_at TEXT NOT NULL,
  decided_at TEXT
);
CREATE INDEX speeches_status ON speeches(status, position);
