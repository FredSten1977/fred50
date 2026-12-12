-- Vertens korte beskrivelse (2–3 setninger) av hver gjest, vist i gjestelisten i appen.
ALTER TABLE guests ADD COLUMN bio TEXT NOT NULL DEFAULT '';
