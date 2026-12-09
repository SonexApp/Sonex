-- SNX-93 (owner, Dec 2): Signature members get a tighter Discover area, 5 km
-- (was 50 km), around wherever they take the map, so other neighborhoods are
-- there to discover. Free members keep 10 km around them. Nothing else changes.

create or replace function public.nearby_discover_posts(
  p_latitude double precision, p_longitude double precision, p_types text[] default null::text[])
 returns setof discover_posts
 language plpgsql
 stable
 set search_path to ''
as $function$declare
  v_signature boolean := coalesce(
    (select u.is_signature from public.users u where u.id = public.current_sonex_user_id()), false);
  v_radius_m  double precision := case when v_signature then 5000 else 10000 end;
  v_limit     integer          := case when v_signature then 50   else 20    end;
  v_dlat      double precision;
  v_dlng      double precision;
begin
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'a valid location is required';
  end if;
  v_dlat := v_radius_m / 111320.0;
  v_dlng := v_radius_m / (111320.0 * greatest(cos(radians(p_latitude)), 0.01));
  return query
  select p.* from public.discover_posts p
   where p.active
     and p.latitude  between p_latitude  - v_dlat and p_latitude  + v_dlat
     and p.longitude between p_longitude - v_dlng and p_longitude + v_dlng
     and (p.expires_at is null or p.expires_at > now())
     and (not v_signature or p_types is null or p.type = any (p_types))
     and public.distance_m(p_latitude, p_longitude, p.latitude, p.longitude) <= v_radius_m
   order by public.distance_m(p_latitude, p_longitude, p.latitude, p.longitude)
   limit v_limit;
end;$function$;
