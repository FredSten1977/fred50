-- Minnearkiv: ingenting gjestene har fylt inn skal forsvinne for godt.
-- Når noe slettes (av gjesten selv, av verten, eller fordi en gjest fjernes og alt
-- hans slettes med ON DELETE CASCADE), legges en kopi av raden her først. Gjestene
-- ser ingen forskjell; arkivet vises bare i vertens minnebok.
-- Bildene og videoene som raden pekte på, slettes ikke lenger fra R2 så lenge de
-- står i arkivet (se deleteUnused i src/greetings.ts).
--
-- Triggerne lister kolonnene slik de er på main. En trigger som peker på en kolonne
-- som ikke finnes, stopper selve slettingen, så nye kolonner legges til med en ny
-- migrering som lager triggeren på nytt.

CREATE TABLE memory_archive (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  source TEXT NOT NULL,           -- tabellen raden kom fra
  source_id INTEGER,              -- radens id (guest_id/team_id der det er nøkkelen)
  event TEXT NOT NULL,            -- deleted | replaced
  data TEXT NOT NULL,             -- hele raden som JSON
  archived_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);
CREATE INDEX memory_archive_source ON memory_archive (source, archived_at);

CREATE TRIGGER memory_archive_guests_delete BEFORE DELETE ON guests
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('guests', OLD.id, 'deleted', json_object('id', OLD.id, 'code', OLD.code, 'name', OLD.name, 'plus_one', OLD.plus_one, 'is_host', OLD.is_host, 'rsvp', OLD.rsvp, 'created_at', OLD.created_at, 'bio', OLD.bio, 'photo_key', OLD.photo_key));
END;

CREATE TRIGGER memory_archive_posts_delete BEFORE DELETE ON posts
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('posts', OLD.id, 'deleted', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'text', OLD.text, 'media_key', OLD.media_key, 'media_type', OLD.media_type, 'pinned', OLD.pinned, 'created_at', OLD.created_at));
END;

CREATE TRIGGER memory_archive_post_comments_delete BEFORE DELETE ON post_comments
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('post_comments', OLD.id, 'deleted', json_object('id', OLD.id, 'post_id', OLD.post_id, 'guest_id', OLD.guest_id, 'text', OLD.text, 'created_at', OLD.created_at));
END;

CREATE TRIGGER memory_archive_memories_delete BEFORE DELETE ON memories
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('memories', OLD.id, 'deleted', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'year', OLD.year, 'text', OLD.text, 'media_key', OLD.media_key, 'media_type', OLD.media_type, 'created_at', OLD.created_at));
END;

CREATE TRIGGER memory_archive_messages_delete BEFORE DELETE ON messages
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('messages', OLD.id, 'deleted', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'kind', OLD.kind, 'text', OLD.text, 'is_read', OLD.is_read, 'created_at', OLD.created_at, 'reply', OLD.reply, 'replied_at', OLD.replied_at, 'reply_read', OLD.reply_read));
END;

CREATE TRIGGER memory_archive_songs_delete BEFORE DELETE ON songs
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('songs', OLD.id, 'deleted', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'spotify_id', OLD.spotify_id, 'title', OLD.title, 'artist', OLD.artist, 'image_url', OLD.image_url, 'status', OLD.status, 'list', OLD.list, 'created_at', OLD.created_at, 'decided_at', OLD.decided_at, 'playlist_synced', OLD.playlist_synced));
END;

CREATE TRIGGER memory_archive_greetings_delete BEFORE DELETE ON greetings
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('greetings', OLD.id, 'deleted', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'text', OLD.text, 'created_at', OLD.created_at, 'updated_at', OLD.updated_at,
    'media', json((SELECT json_group_array(json_object('media_key', media_key, 'media_type', media_type)) FROM greeting_media WHERE greeting_id = OLD.id))));
END;

CREATE TRIGGER memory_archive_golf_invites_delete BEFORE DELETE ON golf_invites
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_invites', OLD.guest_id, 'deleted', json_object('guest_id', OLD.guest_id, 'status', OLD.status, 'created_at', OLD.created_at, 'invited_at', OLD.invited_at, 'responded_at', OLD.responded_at));
END;

CREATE TRIGGER memory_archive_golf_journals_delete BEFORE DELETE ON golf_journals
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_journals', OLD.guest_id, 'deleted', json_object('guest_id', OLD.guest_id, 'diagnosis', OLD.diagnosis, 'prognosis', OLD.prognosis, 'treatment', OLD.treatment, 'updated_at', OLD.updated_at));
END;

CREATE TRIGGER memory_archive_golf_injuries_delete BEFORE DELETE ON golf_injuries
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_injuries', OLD.id, 'deleted', json_object('id', OLD.id, 'reporter_id', OLD.reporter_id, 'patient_id', OLD.patient_id, 'media_key', OLD.media_key, 'media_type', OLD.media_type, 'caption', OLD.caption, 'created_at', OLD.created_at));
END;

CREATE TRIGGER memory_archive_golf_condition_delete BEFORE DELETE ON golf_condition
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_condition', OLD.guest_id, 'deleted', json_object('guest_id', OLD.guest_id, 'score', OLD.score, 'updated_at', OLD.updated_at));
END;

CREATE TRIGGER memory_archive_golf_discharges_delete BEFORE DELETE ON golf_discharges
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_discharges', OLD.guest_id, 'deleted', json_object('guest_id', OLD.guest_id, 'title', OLD.title, 'note', OLD.note, 'updated_at', OLD.updated_at));
END;

CREATE TRIGGER memory_archive_golf_team_photos_delete BEFORE DELETE ON golf_team_photos
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_team_photos', OLD.team_id, 'deleted', json_object('team_id', OLD.team_id, 'photo_key', OLD.photo_key, 'updated_at', OLD.updated_at));
END;

CREATE TRIGGER memory_archive_golf_blodprove_delete BEFORE DELETE ON golf_blodprove
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_blodprove', OLD.guest_id, 'deleted', json_object('guest_id', OLD.guest_id, 'guess', OLD.guess, 'sleep_hours', OLD.sleep_hours, 'headache', OLD.headache, 'way_home', OLD.way_home, 'last_drink', OLD.last_drink, 'answered_at', OLD.answered_at, 'measured', OLD.measured, 'measured_at', OLD.measured_at));
END;

-- Nytt profilbilde: det gamle tas vare på.
CREATE TRIGGER memory_archive_guests_photo BEFORE UPDATE OF photo_key ON guests
WHEN OLD.photo_key IS NOT NULL AND OLD.photo_key IS NOT NEW.photo_key
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('guests', OLD.id, 'replaced', json_object('id', OLD.id, 'name', OLD.name, 'photo_key', OLD.photo_key));
END;

-- Nytt lagbilde: det gamle tas vare på.
CREATE TRIGGER memory_archive_golf_team_photos_update BEFORE UPDATE OF photo_key ON golf_team_photos
WHEN OLD.photo_key IS NOT NEW.photo_key
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('golf_team_photos', OLD.team_id, 'replaced', json_object('team_id', OLD.team_id, 'photo_key', OLD.photo_key, 'updated_at', OLD.updated_at));
END;

-- Hilsen som skrives om: forrige versjon tas vare på.
CREATE TRIGGER memory_archive_greetings_update BEFORE UPDATE OF text ON greetings
WHEN OLD.text IS NOT NEW.text
BEGIN
  INSERT INTO memory_archive (source, source_id, event, data)
  VALUES ('greetings', OLD.id, 'replaced', json_object('id', OLD.id, 'guest_id', OLD.guest_id, 'text', OLD.text, 'created_at', OLD.created_at, 'updated_at', OLD.updated_at));
END;
