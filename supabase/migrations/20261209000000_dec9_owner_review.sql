-- Dec 9 owner usage review (CR-006): business accounts + venue claims (SNX-95,
-- SNX-97), admin moderation (SNX-105, SNX-106), seller-initiated offers
-- (SNX-99), back covers (SNX-102), hyper-local radius + following filter
-- (SNX-103, SNX-104).
--
-- Rules kept from earlier rounds: every *_id is public.users.id; callers are
-- identified with current_sonex_user_id() / require_sonex_user_id(), never a
-- parameter; logic lives in private.* (security definer) behind thin public
-- wrappers.

-- 1. Users: account type (client-chosen) and admin flag (server-only) -------
alter table public.users
  add column if not exists account_type text not null default 'collector'
    check (account_type in ('collector', 'business')),
  add column if not exists is_admin boolean not null default false;

grant insert (account_type) on public.users to authenticated;
grant update (account_type) on public.users to authenticated;
-- is_admin is never granted to clients (insert or update), like is_signature.
drop policy if exists "users: insert own row" on public.users;
create policy "users: insert own row"
  on public.users for insert to authenticated
  with check (user_id = (select auth.uid()) and is_signature = false and is_admin = false);

-- Owner decision (Dec 9): the team account only.
update public.users set is_admin = true where username = 'admin';

create or replace function private.require_admin()
returns uuid language plpgsql stable security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id();
begin
  if not exists (select 1 from public.users where id = v_me and is_admin) then
    raise exception 'admins only' using errcode = '42501';
  end if;
  return v_me;
end; $$;
revoke all on function private.require_admin() from public, anon, authenticated;

-- 2. Back covers (SNX-102). Only our own Storage, so no outside tracking URLs.
alter table public.vinyl_entries
  add column if not exists back_cover_url text
    constraint vinyl_entries_back_cover_own_storage check (
      back_cover_url is null
      or back_cover_url like 'https://bbjtznnxrreuzurgtuyz.supabase.co/storage/v1/object/public/album-covers/%');
-- vinyl_entries has table-level insert/update grants, so the new column is covered.

-- 3. Venue claims (SNX-95 / SNX-97). An approved claim only links the venue to
--    the business (claimed_by); the post stays team-owned (owner: "link only").
alter table public.discover_posts
  add column if not exists claimed_by uuid references public.users(id) on delete set null;
create index if not exists discover_posts_claimed_by_idx on public.discover_posts (claimed_by) where claimed_by is not null;
-- claimed_by is set only by admin_review_claim (security definer, runs as the
-- owner). discover_posts has table-level grants, so a column revoke wouldn't
-- hold: a trigger refuses the change from app roles instead.
create or replace function private.guard_claimed_by()
returns trigger language plpgsql set search_path to '' as $$
begin
  if current_user in ('authenticated', 'anon')
     and new.claimed_by is distinct from (case when tg_op = 'UPDATE' then old.claimed_by else null end) then
    raise exception 'claimed_by is set by the Sonex team only' using errcode = '42501';
  end if;
  return new;
end; $$;
drop trigger if exists discover_posts_guard_claimed_by on public.discover_posts;
create trigger discover_posts_guard_claimed_by before insert or update on public.discover_posts
  for each row execute function private.guard_claimed_by();

create table if not exists public.business_claims (
  id             uuid primary key default gen_random_uuid(),
  claimant_id    uuid not null references public.users(id) on delete cascade,
  post_id        uuid not null references public.discover_posts(id) on delete cascade,
  business_phone text not null check (business_phone ~ '^[0-9+()\-. ]{7,20}$'),
  full_name      text not null check (char_length(trim(full_name)) between 2 and 100),
  status         text not null default 'pending' check (status in ('pending', 'approved', 'denied')),
  created_at     timestamptz not null default now(),
  reviewed_at    timestamptz,
  reviewed_by    uuid references public.users(id) on delete set null
);
create unique index if not exists business_claims_one_pending
  on public.business_claims (claimant_id, post_id) where status = 'pending';
create index if not exists business_claims_pending_idx
  on public.business_claims (created_at) where status = 'pending';
alter table public.business_claims enable row level security;
create policy "business_claims: see your own" on public.business_claims
  for select to authenticated using (claimant_id = (select public.current_sonex_user_id()));
revoke all on public.business_claims from anon;
revoke insert, update, delete on public.business_claims from authenticated;  -- RPC only

create or replace function private.submit_business_claim(p_post_id uuid, p_business_phone text, p_full_name text)
returns public.business_claims language plpgsql security definer set search_path to '' as $$
declare
  v_me uuid := public.require_sonex_user_id();
  v_post public.discover_posts;
  v_claim public.business_claims;
begin
  if not exists (select 1 from public.users where id = v_me and account_type = 'business') then
    raise exception 'switch your profile to a Business account to claim a venue'; end if;
  select * into v_post from public.discover_posts where id = p_post_id for update;
  if v_post.id is null or v_post.type not in ('record_store', 'listening_bar', 'dancing_bar') then
    raise exception 'only record stores, listening spaces and dancing bars can be claimed'; end if;
  if v_post.claimed_by is not null then raise exception 'this venue has already been claimed'; end if;
  if exists (select 1 from public.business_claims where claimant_id = v_me and post_id = p_post_id and status = 'pending') then
    raise exception 'you already have a claim waiting for review on this venue'; end if;
  if (select count(*) from public.business_claims where claimant_id = v_me and status = 'pending') >= 3 then
    raise exception 'you have 3 claims waiting for review; wait for those first'; end if;
  insert into public.business_claims (claimant_id, post_id, business_phone, full_name)
  values (v_me, p_post_id, trim(p_business_phone), trim(p_full_name))
  returning * into v_claim;
  return v_claim;
end; $$;
revoke all on function private.submit_business_claim(uuid, text, text) from public, anon;
create or replace function public.submit_business_claim(p_post_id uuid, p_business_phone text, p_full_name text)
returns public.business_claims language sql set search_path to '' as
$$ select * from private.submit_business_claim(p_post_id, p_business_phone, p_full_name) $$;
revoke all on function public.submit_business_claim(uuid, text, text) from public, anon;
grant execute on function public.submit_business_claim(uuid, text, text) to authenticated;
grant usage on schema private to authenticated;
grant execute on function private.submit_business_claim(uuid, text, text) to authenticated;

-- 4. Admin audit log ---------------------------------------------------------
create table if not exists public.admin_actions (
  id          uuid primary key default gen_random_uuid(),
  admin_id    uuid references public.users(id) on delete set null,
  action      text not null check (action in
                ('delete_user', 'delete_post', 'dismiss_report', 'action_report',
                 'approve_claim', 'deny_claim', 'grant_signature', 'revoke_signature')),
  target_type text not null check (target_type in ('user', 'post', 'report', 'claim')),
  target_id   uuid not null,
  detail      text,
  created_at  timestamptz not null default now()
);
alter table public.admin_actions enable row level security;
revoke all on public.admin_actions from anon, authenticated;  -- read via admin RPCs only

create or replace function private.log_admin(p_admin uuid, p_action text, p_type text, p_target uuid, p_detail text)
returns void language sql security definer set search_path to '' as $$
  insert into public.admin_actions (admin_id, action, target_type, target_id, detail)
  values (p_admin, p_action, p_type, p_target, left(p_detail, 500));
$$;
revoke all on function private.log_admin(uuid, text, text, uuid, text) from public, anon, authenticated;

-- 5. Admin RPCs (SNX-106). Each checks is_admin and runs as one transaction.
create or replace function private.admin_reports()
returns table (id uuid, created_at timestamptz, reason text, details text, target_type text,
               target_id uuid, reporter text, target_summary text, target_user_id uuid, report_count bigint)
language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return query
  select r.id, r.created_at, r.reason, r.details, r.target_type, r.target_id, ru.username,
         case r.target_type
           when 'post'    then (select coalesce(p.title, p.type) from public.discover_posts p where p.id = r.target_id)
           when 'user'    then (select u.username from public.users u where u.id = r.target_id)
           when 'message' then (select m.body from public.messages m where m.id = r.target_id)
         end,
         case r.target_type
           when 'post'    then (select p.author_id from public.discover_posts p where p.id = r.target_id)
           when 'user'    then r.target_id
           when 'message' then (select m.sender_id from public.messages m where m.id = r.target_id)
         end,
         (select count(*) from public.reports r2
           where r2.target_type = r.target_type and r2.target_id = r.target_id and r2.status = 'open')
    from public.reports r join public.users ru on ru.id = r.reporter_id
   where r.status = 'open'
   order by r.created_at;
end; $$;

create or replace function private.admin_pending_claims()
returns table (id uuid, created_at timestamptz, claimant_id uuid, claimant_username text,
               post_id uuid, venue_title text, venue_address text, business_phone text, full_name text)
language plpgsql stable security definer set search_path to '' as $$
begin
  perform private.require_admin();
  return query
  select c.id, c.created_at, c.claimant_id, u.username, c.post_id, p.title, p.address, c.business_phone, c.full_name
    from public.business_claims c
    join public.users u on u.id = c.claimant_id
    join public.discover_posts p on p.id = c.post_id
   where c.status = 'pending'
   order by c.created_at;
end; $$;

create or replace function private.admin_resolve_report(p_report_id uuid, p_status text)
returns void language plpgsql security definer set search_path to '' as $$
declare v_admin uuid := private.require_admin(); v_r public.reports;
begin
  if p_status not in ('dismissed', 'actioned') then raise exception 'invalid status'; end if;
  update public.reports set status = p_status, reviewed_at = now()
   where id = p_report_id and status = 'open' returning * into v_r;
  if v_r.id is null then raise exception 'report not found or already reviewed'; end if;
  -- Every other open report on the same target is resolved with it.
  update public.reports set status = p_status, reviewed_at = now()
   where target_type = v_r.target_type and target_id = v_r.target_id and status = 'open';
  perform private.log_admin(v_admin, case p_status when 'dismissed' then 'dismiss_report' else 'action_report' end,
                            'report', p_report_id, v_r.target_type || ' ' || v_r.target_id);
end; $$;

create or replace function private.admin_delete_post(p_post_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare v_admin uuid := private.require_admin(); v_title text;
begin
  delete from public.discover_posts where id = p_post_id returning coalesce(title, type) into v_title;
  if v_title is null then raise exception 'post not found'; end if;
  update public.reports set status = 'actioned', reviewed_at = now()
   where target_type = 'post' and target_id = p_post_id and status = 'open';
  perform private.log_admin(v_admin, 'delete_post', 'post', p_post_id, v_title);
end; $$;

create or replace function private.admin_review_claim(p_claim_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path to '' as $$
declare v_admin uuid := private.require_admin(); v_c public.business_claims;
begin
  select * into v_c from public.business_claims where id = p_claim_id and status = 'pending' for update;
  if v_c.id is null then raise exception 'claim not found or already reviewed'; end if;
  if p_approve then
    if exists (select 1 from public.discover_posts where id = v_c.post_id and claimed_by is not null) then
      raise exception 'this venue has already been claimed'; end if;
    update public.discover_posts set claimed_by = v_c.claimant_id where id = v_c.post_id;
    -- Other pending claims on the same venue are denied.
    update public.business_claims set status = 'denied', reviewed_at = now(), reviewed_by = v_admin
     where post_id = v_c.post_id and status = 'pending' and id <> v_c.id;
  end if;
  update public.business_claims
     set status = case when p_approve then 'approved' else 'denied' end, reviewed_at = now(), reviewed_by = v_admin
   where id = p_claim_id;
  perform private.log_admin(v_admin, case when p_approve then 'approve_claim' else 'deny_claim' end,
                            'claim', p_claim_id, v_c.post_id::text);
end; $$;

create or replace function private.admin_set_signature(p_user_id uuid, p_on boolean)
returns void language plpgsql security definer set search_path to '' as $$
declare v_admin uuid := private.require_admin(); v_name text;
begin
  update public.users set is_signature = p_on where id = p_user_id returning username into v_name;
  if v_name is null then raise exception 'user not found'; end if;
  perform private.log_admin(v_admin, case when p_on then 'grant_signature' else 'revoke_signature' end,
                            'user', p_user_id, v_name);
end; $$;

-- Called by the admin-delete-user Edge Function (service role) before it
-- deletes the account: checks the caller is an admin, refuses admins and
-- self, writes the audit row and resolves the reports. Returns the auth id.
create or replace function private.admin_prepare_user_deletion(p_admin_auth_id uuid, p_target_user_id uuid)
returns uuid language plpgsql security definer set search_path to '' as $$
declare v_admin uuid; v_target public.users;
begin
  select id into v_admin from public.users where user_id = p_admin_auth_id and is_admin;
  if v_admin is null then raise exception 'admins only' using errcode = '42501'; end if;
  select * into v_target from public.users where id = p_target_user_id;
  if v_target.id is null then raise exception 'user not found'; end if;
  if v_target.id = v_admin or v_target.is_admin then raise exception 'admin accounts can''t be deleted here'; end if;
  update public.reports set status = 'actioned', reviewed_at = now()
   where target_type = 'user' and target_id = p_target_user_id and status = 'open';
  perform private.log_admin(v_admin, 'delete_user', 'user', p_target_user_id, v_target.username);
  return v_target.user_id;
end; $$;
revoke all on function private.admin_prepare_user_deletion(uuid, uuid) from public, anon, authenticated;
grant execute on function private.admin_prepare_user_deletion(uuid, uuid) to service_role;
create or replace function public.admin_prepare_user_deletion(p_admin_auth_id uuid, p_target_user_id uuid)
returns uuid language sql set search_path to '' as
$$ select private.admin_prepare_user_deletion(p_admin_auth_id, p_target_user_id) $$;
revoke all on function public.admin_prepare_user_deletion(uuid, uuid) from public, anon, authenticated;
grant execute on function public.admin_prepare_user_deletion(uuid, uuid) to service_role;

-- Public wrappers (the private functions enforce is_admin).
create or replace function public.admin_reports()
returns table (id uuid, created_at timestamptz, reason text, details text, target_type text,
               target_id uuid, reporter text, target_summary text, target_user_id uuid, report_count bigint)
language sql set search_path to '' as $$ select * from private.admin_reports() $$;
create or replace function public.admin_pending_claims()
returns table (id uuid, created_at timestamptz, claimant_id uuid, claimant_username text,
               post_id uuid, venue_title text, venue_address text, business_phone text, full_name text)
language sql set search_path to '' as $$ select * from private.admin_pending_claims() $$;
create or replace function public.admin_resolve_report(p_report_id uuid, p_status text)
returns void language sql set search_path to '' as $$ select private.admin_resolve_report(p_report_id, p_status) $$;
create or replace function public.admin_delete_post(p_post_id uuid)
returns void language sql set search_path to '' as $$ select private.admin_delete_post(p_post_id) $$;
create or replace function public.admin_review_claim(p_claim_id uuid, p_approve boolean)
returns void language sql set search_path to '' as $$ select private.admin_review_claim(p_claim_id, p_approve) $$;
create or replace function public.admin_set_signature(p_user_id uuid, p_on boolean)
returns void language sql set search_path to '' as $$ select private.admin_set_signature(p_user_id, p_on) $$;

do $$
declare f text;
begin
  foreach f in array array[
    'admin_reports()', 'admin_pending_claims()', 'admin_resolve_report(uuid, text)',
    'admin_delete_post(uuid)', 'admin_review_claim(uuid, boolean)', 'admin_set_signature(uuid, boolean)']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
    execute format('revoke all on function private.%s from public, anon', f);
    execute format('grant execute on function private.%s to authenticated', f);
  end loop;
end $$;

-- 6. Seller-initiated offer (SNX-99) -----------------------------------------
-- The owner of a record offers it to someone who has it on their Wishlist.
-- A normal exchange (seller_id = caller, buyer = wishlist owner); the seller
-- made the last move, so it's the buyer's turn to accept, counter or decline.
create or replace function private.create_seller_offer(
  p_buyer_id uuid, p_selling_id uuid, p_offer_amt numeric, p_first_message text default null)
returns public.exchanges language plpgsql security definer set search_path to '' as $$
declare
  v_seller   uuid := public.require_sonex_user_id();
  v_record   public.vinyl_entries;
  v_exchange public.exchanges;
  v_message  text := nullif(trim(p_first_message), '');
begin
  if v_message is not null and length(v_message) > 2000 then
    raise exception 'message is too long (2000 characters max)'; end if;
  if p_offer_amt is null or p_offer_amt < 2 then
    raise exception 'an offer to sell needs a price of at least $2'; end if;
  select * into v_record from public.vinyl_entries where id = p_selling_id;
  if v_record.id is null or v_record.owner_id <> v_seller then
    raise exception 'you can only offer a record you own'; end if;
  if not exists (
    select 1 from public.vinyl_entries w
      join public.vinyl_crates vc on vc.vinyl_id = w.id
      join public.crates c on c.id = vc.crate_id
     where w.owner_id = p_buyer_id and c.owner_id = p_buyer_id and c.name = 'Wishlist'
       and ((w.musicbrainz_release_id is not null and w.musicbrainz_release_id = v_record.musicbrainz_release_id)
            or (lower(trim(w.title)) = lower(trim(v_record.title)) and lower(trim(w.artist)) = lower(trim(v_record.artist)))))
  then raise exception 'this record isn''t on their Wishlist any more'; end if;
  if exists (select 1 from public.exchanges e
              where e.seller_id = v_seller and e.buyer_id = p_buyer_id and e.selling_id = p_selling_id
                and e.status in ('offer', 'counter', 'accepted')) then
    raise exception 'you already have an open offer to them for this record'; end if;
  perform public.validate_exchange_terms(v_seller, p_buyer_id, p_selling_id, null, p_offer_amt);

  insert into public.exchanges
    (seller_id, buyer_id, selling_id, buying_id, offer_amt, status, last_actor_id, updated_at, updated_by)
  values (v_seller, p_buyer_id, p_selling_id, null, p_offer_amt, 'offer', v_seller, now(), v_seller)
  returning * into v_exchange;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_seller, p_buyer_id, v_exchange.id,
          'Offered to sell a record from your Wishlist for ' || public.describe_exchange_terms(null, p_offer_amt), true);
  if v_message is not null then
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v_seller, p_buyer_id, v_exchange.id, v_message, false);
  end if;
  return v_exchange;
end; $$;
revoke all on function private.create_seller_offer(uuid, uuid, numeric, text) from public, anon;
grant execute on function private.create_seller_offer(uuid, uuid, numeric, text) to authenticated;
create or replace function public.create_seller_offer(
  p_buyer_id uuid, p_selling_id uuid, p_offer_amt numeric, p_first_message text default null)
returns public.exchanges language sql set search_path to '' as
$$ select * from private.create_seller_offer(p_buyer_id, p_selling_id, p_offer_amt, p_first_message) $$;
revoke all on function public.create_seller_offer(uuid, uuid, numeric, text) from public, anon;
grant execute on function public.create_seller_offer(uuid, uuid, numeric, text) to authenticated;

-- 7. Discover: chosen radius (capped by tier) and following-only (SNX-103/104)
drop function if exists public.nearby_discover_posts(double precision, double precision, text[]);
create or replace function public.nearby_discover_posts(
  p_latitude double precision, p_longitude double precision, p_types text[] default null::text[],
  p_radius_m double precision default null, p_following_only boolean default false)
 returns setof discover_posts
 language plpgsql
 stable
 set search_path to ''
as $function$declare
  v_me        uuid := public.current_sonex_user_id();
  v_signature boolean := coalesce((select u.is_signature from public.users u where u.id = v_me), false);
  v_cap_m     double precision := case when v_signature then 5000 else 10000 end;
  v_radius_m  double precision := least(greatest(coalesce(p_radius_m, v_cap_m), 250), v_cap_m);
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
     and (not coalesce(p_following_only, false) or exists (
           select 1 from public.friendships f
            where f.requester_id = v_me and f.addressee_id = p.author_id and f.status = 'following'))
     and public.distance_m(p_latitude, p_longitude, p.latitude, p.longitude) <= v_radius_m
   order by public.distance_m(p_latitude, p_longitude, p.latitude, p.longitude)
   limit v_limit;
end;$function$;
revoke all on function public.nearby_discover_posts(double precision, double precision, text[], double precision, boolean) from public, anon;
grant execute on function public.nearby_discover_posts(double precision, double precision, text[], double precision, boolean) to authenticated;
