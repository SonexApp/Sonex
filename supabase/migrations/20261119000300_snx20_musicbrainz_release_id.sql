-- SNX-20 / SCH-04 / D-01 / D-27: Discogs is removed from v1.0. Records now
-- carry a MusicBrainz release ID (the identifier REQ-34, REQ-25b and REQ-39
-- match on). Existing records are backfilled separately (data, not schema).
alter table public.vinyl_entries
  add column if not exists musicbrainz_release_id text
  check (musicbrainz_release_id is null
         or musicbrainz_release_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

create index if not exists vinyl_entries_musicbrainz_release_id_idx
  on public.vinyl_entries (musicbrainz_release_id)
  where musicbrainz_release_id is not null;

comment on column public.vinyl_entries.discogs_id is
  'Deprecated (D-01): no longer written by the app. Kept for history; drop after v1.0.';
