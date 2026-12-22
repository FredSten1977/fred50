-- Minnefilm: når et bilde eller en video faktisk ble tatt, og hvor lang videoen er.
-- Appen leser opptakstiden fra filen (EXIF / videoens metadata) og sender den med
-- POST /media. Uten den vet vi bare når filen ble lastet opp, og bilder fra festen
-- som deles dagen etter havner da feil i filmen. Nøkkelen er filnavnet i R2.
-- Ingen fremmednøkkel: raden blir stående selv om innlegget slettes, slik filen
-- også blir stående når den ligger i minnearkivet.
CREATE TABLE media_meta (
  media_key TEXT PRIMARY KEY,
  taken_at TEXT,          -- ISO 8601 i UTC, eller null om filen ikke sa noe
  duration REAL,          -- sekunder, bare for video
  uploader_id INTEGER,
  created_at TEXT NOT NULL
);
