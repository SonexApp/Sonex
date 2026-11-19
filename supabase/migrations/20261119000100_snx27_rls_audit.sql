-- SNX-27 (WBS 1.2.6): RLS and security audit. NFR-03, REQ-24, SCH-09.
--
-- Every *_id column holds public.users.id, so policies compare against
-- current_sonex_user_id(), never auth.uid() directly.

-- 1. Remove permissive "anyone may insert" policies. Permissive policies are
--    OR'd, so each of these cancelled out the owner check next to it.
drop policy if exists "Enable insert for authenticated users only" on public.crates;
drop policy if exists "Enable insert for authenticated users only" on public.vinyl_crates;
drop policy if exists "Enable insert for authenticated users only" on public.vinyl_entries;
drop policy if exists "Enable insert for authenticated users only" on public.users;

-- 2. Signed-out (anon) reads. The app signs in before any query, so the anon
--    role has no reason to read profiles, crates or records.
drop policy if exists "Enable read access for all users" on public.crates;
drop policy if exists "Enable read access for all users" on public.vinyl_entries;
drop policy if exists "enable_read_access" on public.users;

-- 3. Owner checks that compared a users.id with auth.uid() and never matched.
drop policy if exists "vinyl_entries: insert own" on public.vinyl_entries;
create policy "vinyl_entries: insert own"
  on public.vinyl_entries for insert to authenticated
  with check (owner_id = (select public.current_sonex_user_id()));

drop policy if exists "vinyl_crates: insert into own crate" on public.vinyl_crates;
create policy "vinyl_crates: insert into own crate"
  on public.vinyl_crates for insert to authenticated
  with check (
    exists (select 1 from public.crates c
             where c.id = vinyl_crates.crate_id
               and c.owner_id = (select public.current_sonex_user_id()))
    and exists (select 1 from public.vinyl_entries v
                 where v.id = vinyl_crates.vinyl_id
                   and v.owner_id = (select public.current_sonex_user_id())));

drop policy if exists "crates: insert own" on public.crates;
create policy "crates: insert own"
  on public.crates for insert to authenticated
  with check (owner_id = (select public.current_sonex_user_id()));

-- Account deletion goes through the delete-account Edge Function (SNX-31);
-- clients don't delete their users row directly.
drop policy if exists "users: delete own row" on public.users;

-- 4. Update policies without a WITH CHECK let the owner hand the row to
--    someone else (e.g. change author_id / owner_id). Pin the owner.
drop policy if exists "crates: update own" on public.crates;
create policy "crates: update own"
  on public.crates for update to authenticated
  using (owner_id = (select public.current_sonex_user_id()))
  with check (owner_id = (select public.current_sonex_user_id()));

drop policy if exists "crates: delete when owner_id matches users.user_id" on public.crates;
create policy "crates: delete own"
  on public.crates for delete to authenticated
  using (owner_id = (select public.current_sonex_user_id()));

drop policy if exists "discover_posts: update own" on public.discover_posts;
create policy "discover_posts: update own"
  on public.discover_posts for update to authenticated
  using (author_id = (select public.current_sonex_user_id()))
  with check (author_id = (select public.current_sonex_user_id()));

drop policy if exists "discover_posts: insert own" on public.discover_posts;
create policy "discover_posts: insert own"
  on public.discover_posts for insert to authenticated
  with check (author_id = (select public.current_sonex_user_id()));

drop policy if exists "discover_posts: delete own" on public.discover_posts;
create policy "discover_posts: delete own"
  on public.discover_posts for delete to authenticated
  using (author_id = (select public.current_sonex_user_id()));

drop policy if exists "event_rsvps: update own" on public.event_rsvps;
create policy "event_rsvps: update own"
  on public.event_rsvps for update to authenticated
  using (user_id = (select public.current_sonex_user_id()))
  with check (user_id = (select public.current_sonex_user_id()));

drop policy if exists "event_rsvps: insert own" on public.event_rsvps;
create policy "event_rsvps: insert own"
  on public.event_rsvps for insert to authenticated
  with check (user_id = (select public.current_sonex_user_id()));

drop policy if exists "event_rsvps: delete own" on public.event_rsvps;
create policy "event_rsvps: delete own"
  on public.event_rsvps for delete to authenticated
  using (user_id = (select public.current_sonex_user_id()));

-- A follow is a fact about the follower; there's nothing to edit. Unfollow is
-- a delete, which either side may do (removing a follower).
drop policy if exists "friendships: update as participant" on public.friendships;
drop policy if exists "friendships: delete as participant" on public.friendships;
create policy "friendships: delete as participant"
  on public.friendships for delete to authenticated
  using ((select public.current_sonex_user_id()) in (requester_id, addressee_id));

-- 5. Tables with RLS on and no policies (advisor 0008).
-- device_tokens: each user manages only their own push tokens (SNX-25).
create policy "device_tokens: read own"
  on public.device_tokens for select to authenticated
  using (user_id = (select public.current_sonex_user_id()));
create policy "device_tokens: insert own"
  on public.device_tokens for insert to authenticated
  with check (user_id = (select public.current_sonex_user_id()));
create policy "device_tokens: update own"
  on public.device_tokens for update to authenticated
  using (user_id = (select public.current_sonex_user_id()))
  with check (user_id = (select public.current_sonex_user_id()));
create policy "device_tokens: delete own"
  on public.device_tokens for delete to authenticated
  using (user_id = (select public.current_sonex_user_id()));

-- artifacts (REQ-31, v1.1): only the record's owner can see or change them.
create policy "artifacts: owner all"
  on public.artifacts for all to authenticated
  using (exists (select 1 from public.vinyl_entries v
                  where v.id = artifacts.vinyl_entry_id
                    and v.owner_id = (select public.current_sonex_user_id())))
  with check (exists (select 1 from public.vinyl_entries v
                       where v.id = artifacts.vinyl_entry_id
                         and v.owner_id = (select public.current_sonex_user_id())));

-- 6. Advisor 0011: fixed search_path.
alter function public.set_updated_at() set search_path = '';

-- 7. create_discover_post wrote a `location` column that no longer exists and
--    the app doesn't call it.
drop function if exists public.create_discover_post(text, text, double precision, double precision, text, text, text, jsonb, text);
