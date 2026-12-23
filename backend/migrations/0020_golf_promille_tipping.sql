-- Tipping på bussen (golf-repair). Hver deltaker tipper hvem andre som får høyest måling ved
-- bussdøra. Riktig vinner gir 2 mulligans, riktig andreplass gir 1. Tipset kan settes når
-- verten har åpnet gjetningen, og låses når den første målingen er tastet inn. Ingen ser
-- tipsene før verten viser resultatene.
ALTER TABLE golf_blodprove ADD COLUMN bet_on INTEGER REFERENCES guests(id) ON DELETE SET NULL;
ALTER TABLE golf_blodprove ADD COLUMN bet_at TEXT;
