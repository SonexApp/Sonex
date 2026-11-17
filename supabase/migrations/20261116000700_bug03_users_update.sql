-- BUG-03 (SNX-24, re-reported Nov 16): Edit Profile changes didn't save.
--
-- Cause: the update policy compared users.id (the Sonex id) with auth.uid()
-- (the auth id, stored in users.user_id), so it never matched and the update
-- silently changed 0 rows.
--
-- Fixing that alone would let a user set is_signature on themselves (D-32 /
-- CR-003: the signature entitlement is server-only). So clients may now update
-- only the editable profile columns.

drop policy if exists "users: update own row" on public.users;
create policy "users: update own row"
  on public.users for update to authenticated
  using      (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

revoke update on public.users from anon, authenticated;
grant update (username, display_name, avatar_url, bio, address) on public.users to authenticated;

-- Same id mix-up on insert; plus an "insert anything" policy. A new profile
-- must be your own and can't start with the signature entitlement.
drop policy if exists "Enable insert for authenticated users only" on public.users;
drop policy if exists "users: insert own row" on public.users;
create policy "users: insert own row"
  on public.users for insert to authenticated
  with check (user_id = (select auth.uid()) and is_signature = false);

-- One profile per sign-in (fetchCurrentUser uses .single()).
alter table public.users add constraint users_user_id_key unique (user_id);
