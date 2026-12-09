-- SNX-85 / SNX-86: Spin Tag registry and https tag links.
--
-- Tags now hold https://sonex-app.com/tag/<tagId>. <tagId> is 22 base64url
-- characters from 128 random bits, created by the server (never the phone,
-- never the chip UID, never a vinyl id). Supplier batches are imported as
-- `unlinked`; the app asks the server for a new id for a blank tag.
--
-- vinyl_entries.nfc_tag_hash stays the link the app reads, but it can only be
-- set to a tag that is in the registry and free (or already this record's), so
-- a client can't invent ids or take someone else's tag. Existing tags
-- (sonex://album/<id>, sonex://tag/<id>) are imported as `legacy` and keep working.

create table if not exists public.spin_tags (
  tag_id          text primary key check (length(tag_id) between 8 and 100),
  batch           text not null default 'app',
  status          text not null default 'unlinked' check (status in ('unlinked', 'linked', 'retired')),
  vinyl_entry_id  uuid unique references public.vinyl_entries(id) on delete set null,
  -- App-issued ids can only be linked by the user they were issued to.
  issued_to       uuid references public.users(id) on delete cascade,
  linked_at       timestamptz,
  created_at      timestamptz not null default now()
);
alter table public.spin_tags enable row level security;
revoke all on public.spin_tags from anon, authenticated;

insert into public.spin_tags (tag_id, batch, status, vinyl_entry_id, linked_at)
select v.nfc_tag_hash, 'legacy', 'linked', v.id, now()
  from public.vinyl_entries v
 where v.nfc_tag_hash is not null and length(v.nfc_tag_hash) between 8 and 100
on conflict (tag_id) do nothing;

-- Keeps the registry in step with nfc_tag_hash and refuses unknown or taken tags.
create or replace function private.sync_spin_tag()
returns trigger language plpgsql security definer set search_path to '' as $$
declare v_tag public.spin_tags; v_me uuid := private.current_sonex_user_id();
begin
  if tg_op = 'DELETE' then
    update public.spin_tags set status = 'unlinked', vinyl_entry_id = null, linked_at = null
     where tag_id = old.nfc_tag_hash;
    return old;
  end if;

  if tg_op = 'UPDATE' and new.nfc_tag_hash is not distinct from old.nfc_tag_hash then return new; end if;

  if tg_op = 'UPDATE' and old.nfc_tag_hash is not null then
    update public.spin_tags set status = 'unlinked', vinyl_entry_id = null, linked_at = null
     where tag_id = old.nfc_tag_hash and vinyl_entry_id = old.id;
  end if;

  if new.nfc_tag_hash is not null then
    select * into v_tag from public.spin_tags where tag_id = new.nfc_tag_hash for update;
    if v_tag.tag_id is null then
      raise exception 'This isn''t a Sonex Spin Tag. Try again to set it up as a new tag.' using errcode = 'P0001'; end if;
    if v_tag.status = 'retired' then
      raise exception 'This Spin Tag has been retired.' using errcode = 'P0001'; end if;
    if v_tag.vinyl_entry_id is not null and v_tag.vinyl_entry_id <> new.id then
      raise exception 'This Spin Tag is already linked to another record.' using errcode = '23505'; end if;
    if v_tag.issued_to is not null and v_tag.issued_to is distinct from v_me and v_tag.vinyl_entry_id is null then
      raise exception 'This Spin Tag was set up on another account.' using errcode = 'P0001'; end if;
    update public.spin_tags set status = 'linked', vinyl_entry_id = new.id, linked_at = now()
     where tag_id = new.nfc_tag_hash;
  end if;
  return new;
end; $$;
revoke all on function private.sync_spin_tag() from public, anon, authenticated;

drop trigger if exists vinyl_entries_spin_tag on public.vinyl_entries;
create trigger vinyl_entries_spin_tag
  before insert or update of nfc_tag_hash or delete on public.vinyl_entries
  for each row execute function private.sync_spin_tag();

-- App: a fresh id for a blank tag. At most 20 unused ids per user per day.
create or replace function private.issue_spin_tag()
returns text language plpgsql security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_id text;
begin
  if (select count(*) from public.spin_tags
       where issued_to = v_me and status = 'unlinked' and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Too many new tags today. Try again tomorrow.'; end if;
  v_id := private.random_token();
  insert into public.spin_tags (tag_id, batch, status, issued_to) values (v_id, 'app', 'unlinked', v_me);
  return v_id;
end; $$;

-- What a tag shows (app, and later the website WEB-02). Cover, title,
-- artist, and the price if listed; never the owner, location or notes.
create or replace function private.lookup_spin_tag(p_tag_id text)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select jsonb_build_object(
              'status', t.status,
              'vinyl_entry_id', case when auth.uid() is not null then v.id end,
              'title', v.title, 'artist', v.artist, 'year', v.year,
              'cover_art_url', v.cover_art_url,
              'asking_price', case when v.for_sale then v.asking_price end)
       from public.spin_tags t left join public.vinyl_entries v on v.id = t.vinyl_entry_id
      where t.tag_id = p_tag_id and length(p_tag_id) <= 100),
    jsonb_build_object('status', 'unknown'));
$$;

create or replace function public.issue_spin_tag()
returns text language sql security invoker set search_path to ''
as $$ select private.issue_spin_tag() $$;
create or replace function public.lookup_spin_tag(p_tag_id text)
returns jsonb language sql stable security invoker set search_path to ''
as $$ select private.lookup_spin_tag(p_tag_id) $$;

revoke all on function public.issue_spin_tag() from public, anon;
revoke all on function private.issue_spin_tag() from public, anon;
grant execute on function public.issue_spin_tag() to authenticated;
grant execute on function private.issue_spin_tag() to authenticated;
-- Signed-in app only. The website's /tag page (WEB-02) will call this from an
-- Edge Function with the service role, which is also where the per-IP rate
-- limit goes (SNX-86); anon gets no access to the private schema.
revoke all on function public.lookup_spin_tag(text) from public, anon;
revoke all on function private.lookup_spin_tag(text) from public, anon;
grant execute on function public.lookup_spin_tag(text) to authenticated, service_role;
grant execute on function private.lookup_spin_tag(text) to authenticated, service_role;
