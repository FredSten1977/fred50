-- Minnearkiv for taler: en tale som trekkes (av taleren, toastmaster eller verten, eller fordi
-- gjesten fjernes) legges i minnearkivet før den slettes, så verten ser den i minneboken.
-- Tabellen lages av 0021_minnearkiv på main; IF NOT EXISTS gjør at denne også kjører på
-- talegrenen alene, med samme oppsett som 0021.

CREATE TABLE IF NOT EXISTS memory_archive (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  source TEXT NOT NULL,
  source_id INTEGER,
  event TEXT NOT NULL,
  data TEXT NOT NULL,
  archived_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);
CREATE INDEX IF NOT EXISTS memory_archive_source ON memory_archive (source, archived_at);

CREATE TRIGGER memory_archive_speeches_delete BEFORE DELETE ON speeches
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('speeches', OLD.id, 'deleted', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'co_speakers', OLD.co_speakers, 'relation', OLD.relation, 'minutes', OLD.minutes, 'part', OLD.part, 'note', OLD.note, 'status', OLD.status, 'reply', OLD.reply, 'position', OLD.position, 'started_at', OLD.started_at, 'ended_at', OLD.ended_at, 'created_at', OLD.created_at, 'decided_at', OLD.decided_at, 'av_needs', OLD.av_needs, 'av_details', OLD.av_details));
END;
