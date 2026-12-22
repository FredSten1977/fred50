-- Profilbilde som gjesten laster opp selv (R2-nøkkel i MEDIA, f.eks. «<hex>.jpg»). NULL = ikke noe bilde.
ALTER TABLE guests ADD COLUMN photo_key TEXT;
