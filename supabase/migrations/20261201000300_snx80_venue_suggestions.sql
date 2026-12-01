-- SNX-80 (proposed → built Dec 1 with the pre-R5 round): a user suggests a
-- missing record store, listening space or dancing bar. The Sonex team reviews
-- it (dashboard / service role) and publishes accepted ones as venues.
-- Location is the pin the user confirmed on a map, rounded to ~110 m; it is
-- never taken silently from the phone. Users see only their own suggestions.

create table if not exists public.venue_suggestions (
  id            uuid primary key default gen_random_uuid(),
  submitted_by  uuid not null references public.users(id) on delete cascade,
  name          text not null check (length(trim(name)) between 2 and 120),
  venue_type    text not null check (venue_type in ('record_store', 'listening_space', 'dancing_bar')),
  address       text check (address is null or length(address) <= 300),
  website       text check (website is null or (length(website) <= 300 and website ~* '^https?://')),
  note          text check (note is null or length(note) <= 1000),
  latitude      double precision not null check (latitude between -90 and 90),
  longitude     double precision not null check (longitude between -180 and 180),
  status        text not null default 'pending' check (status in ('pending', 'accepted', 'rejected')),
  created_at    timestamptz not null default now(),
  reviewed_at   timestamptz
);
create index if not exists venue_suggestions_user_idx on public.venue_suggestions (submitted_by, created_at);
create index if not exists venue_suggestions_status_idx on public.venue_suggestions (status) where status = 'pending';

alter table public.venue_suggestions enable row level security;
revoke all on public.venue_suggestions from anon, authenticated;
grant select on public.venue_suggestions to authenticated;
create policy "venue_suggestions: read own" on public.venue_suggestions
  for select to authenticated
  using (submitted_by = (select private.current_sonex_user_id()));

create or replace function private.suggest_venue(
  p_name text, p_venue_type text, p_latitude double precision, p_longitude double precision,
  p_address text default null, p_website text default null, p_note text default null)
returns public.venue_suggestions
language plpgsql security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_row public.venue_suggestions;
begin
  if (select count(*) from public.venue_suggestions
       where submitted_by = v_me and created_at > now() - interval '1 day') >= 5 then
    raise exception 'You can suggest up to 5 places a day.'; end if;
  insert into public.venue_suggestions (submitted_by, name, venue_type, address, website, note, latitude, longitude)
  values (v_me, trim(p_name), p_venue_type, nullif(trim(p_address), ''), nullif(trim(p_website), ''),
          nullif(trim(p_note), ''), round(p_latitude::numeric, 3), round(p_longitude::numeric, 3))
  returning * into v_row;
  return v_row;
end; $$;

create or replace function public.suggest_venue(
  p_name text, p_venue_type text, p_latitude double precision, p_longitude double precision,
  p_address text default null, p_website text default null, p_note text default null)
returns public.venue_suggestions language sql security invoker set search_path to ''
as $$ select * from private.suggest_venue(p_name, p_venue_type, p_latitude, p_longitude, p_address, p_website, p_note) $$;

revoke all on function public.suggest_venue(text, text, double precision, double precision, text, text, text) from public, anon;
revoke all on function private.suggest_venue(text, text, double precision, double precision, text, text, text) from public, anon;
grant execute on function public.suggest_venue(text, text, double precision, double precision, text, text, text) to authenticated;
grant execute on function private.suggest_venue(text, text, double precision, double precision, text, text, text) to authenticated;
