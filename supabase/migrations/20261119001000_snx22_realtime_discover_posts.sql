-- SNX-22 (WBS 1.2.5): Discover posts update live.
--
-- Posts can't go through postgres_changes: that would stream the full row,
-- and the location rules (SNX-27) and blocks (SNX-29) are enforced on read.
-- Instead each change broadcasts only {id, type, op} on the public
-- "discover-posts" topic, and the app re-runs nearby_discover_posts, which
-- applies every rule. Nothing private is in the payload.
create or replace function public.broadcast_discover_post_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_row public.discover_posts := coalesce(new, old);
begin
  perform realtime.send(
    jsonb_build_object('id', v_row.id, 'type', v_row.type, 'op', lower(tg_op)),
    'changed', 'discover-posts', false);
  return null;
exception when others then
  raise warning 'broadcast_discover_post_change failed: %', sqlerrm;
  return null;
end;
$$;
revoke all on function public.broadcast_discover_post_change() from public, anon, authenticated;

drop trigger if exists discover_posts_broadcast on public.discover_posts;
create trigger discover_posts_broadcast
  after insert or update or delete on public.discover_posts
  for each row execute function public.broadcast_discover_post_change();
