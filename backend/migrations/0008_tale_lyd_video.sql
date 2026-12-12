-- «Hold en tale»: taleren sier om de trenger lyd eller video (i stedet for lengde).
-- NULL = ikke oppgitt (påmeldt før dette kom), 0 = nei, 1 = ja.
ALTER TABLE speeches ADD COLUMN av_needs INTEGER;
ALTER TABLE speeches ADD COLUMN av_details TEXT NOT NULL DEFAULT '';
