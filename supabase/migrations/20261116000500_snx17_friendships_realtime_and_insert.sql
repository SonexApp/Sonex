-- SNX-17 / BUG-13: profile follower counts must update when someone follows you.
--
-- 1. Publish friendships to Realtime so the profile can react to a new follower
--    (INSERT/UPDATE filtered on addressee_id). Delete events can't be filtered
--    by Realtime, so unfollows are picked up by the profile's refresh on tab
--    selection / foreground instead.
-- 2. Security: the old insert policy let you create a row where you were the
--    *addressee*, i.e. make anyone "follow" you. You may now only follow as
--    yourself, and never yourself.

alter publication supabase_realtime add table public.friendships;

drop policy if exists "friendships: insert as requester" on public.friendships;

create policy "friendships: follow as yourself"
  on public.friendships for insert to authenticated
  with check (
    requester_id = (select public.current_sonex_user_id())
    and requester_id <> addressee_id
    and status = 'following'
  );

alter table public.friendships
  add constraint friendships_no_self_follow check (requester_id <> addressee_id);
