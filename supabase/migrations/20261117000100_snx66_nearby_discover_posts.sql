-- SNX-66: load Discover posts by proximity, with tier limits set by the server.
--
-- Before this, the app fetched the newest 50 / 200 posts in the whole table and
-- filtered by distance on the phone, so a burst of new posts elsewhere (e.g. the
-- NJ venue import) could push nearby posts out of the result entirely.
--
-- nearby_discover_posts(lat, lng, types) returns the nearest active,
-- unexpired posts, closest first:
--   free users       within 10 km, at most  50 posts, type filter ignored
--   Signature users  within 50 km, at most 150 posts, optional type filter
-- The tier comes from users.is_signature for the caller, so a modified client
-- can't widen its own limits.

-- Great-circle distance in metres.
create or replace function public.distance_m(
  lat1 double precision, lng1 double precision,
  lat2 double precision, lng2 double precision)
returns double precision
language sql
immutable
parallel safe
set search_path = ''
as $$
  select 2 * 6371000 * asin(sqrt(
           power(sin(radians(lat2 - lat1) / 2), 2)
         + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)));
$$;

create or replace function public.nearby_discover_posts(
  p_latitude  double precision,
  p_longitude double precision,
  p_types     text[] default null
)
returns setof public.discover_posts
language plpgsql
stable
security invoker          -- normal RLS on discover_posts applies
set search_path = ''
as $$
declare
  v_signature boolean := coalesce(
    (select u.is_signature from public.users u where u.id = public.current_sonex_user_id()), false);
  v_radius_m  double precision := case when v_signature then 50000 else 10000 end;
  v_limit     integer          := case when v_signature then 150   else 50    end;
  v_dlat      double precision;
  v_dlng      double precision;
begin
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'a valid location is required';
  end if;

  -- Bounding box first (uses the index), exact distance second.
  v_dlat := v_radius_m / 111320.0;
  v_dlng := v_radius_m / (111320.0 * greatest(cos(radians(p_latitude)), 0.01));

  return query
  select p.*
    from public.discover_posts p
   where p.active
     and p.latitude  between p_latitude  - v_dlat and p_latitude  + v_dlat
     and p.longitude between p_longitude - v_dlng and p_longitude + v_dlng
     and (p.expires_at is null or p.expires_at > now())
     and (not v_signature or p_types is null or p.type = any (p_types))
     and public.distance_m(p_latitude, p_longitude, p.latitude, p.longitude) <= v_radius_m
   order by public.distance_m(p_latitude, p_longitude, p.latitude, p.longitude)
   limit v_limit;
end;
$$;

revoke all on function public.nearby_discover_posts(double precision, double precision, text[]) from public, anon;
grant execute on function public.nearby_discover_posts(double precision, double precision, text[]) to authenticated;

create index if not exists discover_posts_active_lat_lng_idx
  on public.discover_posts (latitude, longitude) where active;
