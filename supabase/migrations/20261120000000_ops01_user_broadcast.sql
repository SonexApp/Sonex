-- OPS-01: Disk IO budget. Live updates move from Postgres Changes to Broadcast.
--
-- Diagnosis (Nov 20, pg_stat_statements over 4 days): Realtime's WAL poller
-- (realtime.list_changes) ran ~229k times while any client held a Postgres
-- Changes subscription, and ~73k subscription rows were created by channel
-- joins / rejoins (each one a publication check that wrote WAL, ~86 MB). The
-- app's own queries were a small fraction of the load.
--
-- Now: each change to exchanges, messages or friendships sends a small
-- ids-only broadcast to a private topic per user, `user:<users.id>`, for both
-- people involved. The app holds one channel per session and re-fetches
-- through RLS, so nothing private is in the payload (same pattern as the
-- Discover feed, SNX-22). With the three tables out of the supabase_realtime
-- publication the WAL poller has nothing left to watch.

-- 1. Trigger: notify both parties ------------------------------------------
create or replace function private.broadcast_user_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row     jsonb := to_jsonb(coalesce(new, old));
  v_users   uuid[];
  v_payload jsonb;
  v_user    uuid;
begin
  case tg_table_name
    when 'exchanges' then
      v_users   := array[(v_row->>'seller_id')::uuid, (v_row->>'buyer_id')::uuid];
      v_payload := jsonb_build_object('exchange_id', v_row->>'id', 'status', v_row->>'status');
    when 'messages' then
      v_users   := array[(v_row->>'sender_id')::uuid, (v_row->>'reciever_id')::uuid];
      v_payload := jsonb_build_object('exchange_id', v_row->>'exchange_id', 'message_id', v_row->>'id');
    when 'friendships' then
      v_users   := array[(v_row->>'requester_id')::uuid, (v_row->>'addressee_id')::uuid];
      v_payload := jsonb_build_object('requester_id', v_row->>'requester_id', 'addressee_id', v_row->>'addressee_id');
  end case;
  v_payload := v_payload || jsonb_build_object('table', tg_table_name, 'op', lower(tg_op));

  foreach v_user in array v_users loop
    if v_user is not null then
      perform realtime.send(v_payload, 'changed', 'user:' || v_user::text, true);
    end if;
  end loop;
  return null;
exception when others then
  -- A live-update failure must never block the write itself.
  raise warning 'broadcast_user_change failed: %', sqlerrm;
  return null;
end;
$$;
revoke all on function private.broadcast_user_change() from public, anon, authenticated;

drop trigger if exists exchanges_broadcast on public.exchanges;
create trigger exchanges_broadcast
  after insert or update on public.exchanges
  for each row execute function private.broadcast_user_change();

drop trigger if exists messages_broadcast on public.messages;
create trigger messages_broadcast
  after insert on public.messages
  for each row execute function private.broadcast_user_change();

drop trigger if exists friendships_broadcast on public.friendships;
create trigger friendships_broadcast
  after insert or update or delete on public.friendships
  for each row execute function private.broadcast_user_change();

-- 2. Only you can listen on your topic (and nobody can send to it) ---------
drop policy if exists "user topic: read own" on realtime.messages;
create policy "user topic: read own"
  on realtime.messages for select to authenticated
  using (
    realtime.messages.extension = 'broadcast'
    and (select realtime.topic()) = 'user:' || (select public.current_sonex_user_id())::text
  );

-- 3. Stop Postgres Changes for these tables --------------------------------
alter publication supabase_realtime drop table public.exchanges, public.messages, public.friendships;

-- 4. Foreign-key indexes flagged by the performance advisor ---------------
create index if not exists artifacts_vinyl_entry_id_idx      on public.artifacts (vinyl_entry_id);
create index if not exists discover_posts_author_id_idx      on public.discover_posts (author_id);
create index if not exists discover_posts_crate_id_idx       on public.discover_posts (crate_id);
create index if not exists discover_posts_record_id_idx      on public.discover_posts (record_id);
create index if not exists exchanges_buyer_id_idx            on public.exchanges (buyer_id);
create index if not exists exchanges_buying_id_idx           on public.exchanges (buying_id);
create index if not exists exchanges_last_actor_id_idx       on public.exchanges (last_actor_id);
create index if not exists exchanges_selling_id_idx          on public.exchanges (selling_id);
create index if not exists exchanges_updated_by_idx          on public.exchanges (updated_by);
create index if not exists friendships_addressee_id_idx      on public.friendships (addressee_id);
create index if not exists messages_reciever_id_idx          on public.messages (reciever_id);
create index if not exists messages_sender_id_idx            on public.messages (sender_id);
