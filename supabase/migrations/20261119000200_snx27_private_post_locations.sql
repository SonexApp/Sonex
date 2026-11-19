-- SNX-27 (found Nov 17): hidden addresses were hidden only in the UI. The API
-- still returned the exact address and coordinates of crate drops, scouting
-- posts and not-yet-started collection sales to every signed-in user.
--
-- Now, for those types, the exact location lives in discover_post_locations,
-- which only the author can read (and everyone, once a collection sale has
-- started). The public discover_posts row keeps:
--   address    → NULL
--   lat / lng  → rounded to 3 decimals (≈ 110 m), enough to place a map pin
--                without pointing at someone's front door.
-- A trigger does this on every insert / update, so no client can skip it.

create table if not exists public.discover_post_locations (
  post_id   uuid primary key
            references public.discover_posts(id) on delete cascade
            deferrable initially deferred,
  address   text,
  latitude  double precision,
  longitude double precision
);

alter table public.discover_post_locations enable row level security;

create or replace function public.post_location_is_private(p_type text)
returns boolean
language sql
immutable
set search_path = ''
as $$ select p_type in ('crate_drop', 'scouting', 'collection_sale'); $$;

create policy "post locations: author, or once revealed"
  on public.discover_post_locations for select to authenticated
  using (exists (
    select 1 from public.discover_posts p
     where p.id = discover_post_locations.post_id
       and (p.author_id = (select public.current_sonex_user_id())
            -- Mirrors the app rule: a collection sale's address shows once it starts.
            or (p.type = 'collection_sale' and p.expires_at is not null and p.expires_at <= now()))));
-- No insert / update / delete policies: only the trigger below writes here.

create or replace function public.discover_posts_privatize_location()
returns trigger
language plpgsql
security definer           -- writes discover_post_locations, which has no write policies
set search_path = ''
as $$
begin
  if not public.post_location_is_private(new.type) then
    -- Became a public type: nothing private to keep.
    if tg_op = 'UPDATE' then
      delete from public.discover_post_locations where post_id = new.id;
    end if;
    return new;
  end if;

  -- Keep the precise copy whenever the client sends a location.
  if tg_op = 'INSERT'
     or new.address   is distinct from old.address
     or new.latitude  is distinct from old.latitude
     or new.longitude is distinct from old.longitude then
    insert into public.discover_post_locations (post_id, address, latitude, longitude)
    values (new.id, new.address, new.latitude, new.longitude)
    on conflict (post_id) do update
      set address   = coalesce(excluded.address, discover_post_locations.address),
          latitude  = excluded.latitude,
          longitude = excluded.longitude;
  end if;

  new.address   := null;
  new.latitude  := round(new.latitude::numeric, 3)::real;
  new.longitude := round(new.longitude::numeric, 3)::real;
  return new;
end;
$$;

revoke all on function public.discover_posts_privatize_location() from public, anon, authenticated;

drop trigger if exists discover_posts_privatize_location on public.discover_posts;
create trigger discover_posts_privatize_location
  before insert or update of type, address, latitude, longitude on public.discover_posts
  for each row execute function public.discover_posts_privatize_location();

-- Backfill existing private-type posts without the trigger (it would store
-- the already-coarsened values).
insert into public.discover_post_locations (post_id, address, latitude, longitude)
select id, address, latitude, longitude
  from public.discover_posts
 where public.post_location_is_private(type)
on conflict (post_id) do nothing;

alter table public.discover_posts disable trigger discover_posts_privatize_location;
update public.discover_posts
   set address   = null,
       latitude  = round(latitude::numeric, 3)::real,
       longitude = round(longitude::numeric, 3)::real
 where public.post_location_is_private(type);
alter table public.discover_posts enable trigger discover_posts_privatize_location;
