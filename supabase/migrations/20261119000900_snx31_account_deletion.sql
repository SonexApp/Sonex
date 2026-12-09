-- SNX-31 (WBS 1.3.3, REQ-03, Q-37, App Review 5.1.1(v)): full account deletion.
--
-- The delete-account Edge Function verifies the caller's JWT, then:
--   1. delete_account_data(auth id)   — this function (service role only)
--   2. removes the user's Storage folder (album-covers/<auth id>/)
--   3. deletes the auth user
--
-- What happens to shared data:
--   • Completed exchanges stay for the other person's history and price data
--     (REQ-34), with the deleted user's id set to NULL. Their messages go.
--   • Open exchanges are deleted along with their messages; the other side
--     just sees the offer disappear (the other user's records never moved).
--   • Everything the user owns is deleted: records, crates, posts (and RSVPs
--     on them), RSVPs, follows, blocks, reports they filed, device tokens.

create or replace function public.delete_account_data(p_auth_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_uid uuid;
begin
  select id into v_uid from public.users where user_id = p_auth_id;
  if v_uid is null then return; end if;

  -- Exchanges and messages
  delete from public.messages
   where sender_id = v_uid or reciever_id = v_uid
      or exchange_id in (select id from public.exchanges
                          where v_uid in (seller_id, buyer_id) and status <> 'completed');
  delete from public.exchanges
   where v_uid in (seller_id, buyer_id) and status <> 'completed';
  update public.exchanges set seller_id = null where seller_id = v_uid;
  update public.exchanges set buyer_id  = null where buyer_id  = v_uid;
  update public.exchanges set last_actor_id = null where last_actor_id = v_uid;
  update public.exchanges set updated_by    = null where updated_by    = v_uid;

  -- Discover
  delete from public.event_rsvps
   where user_id = v_uid
      or event_id in (select id from public.discover_posts where author_id = v_uid);
  delete from public.reports
   where target_type = 'post' and target_id in (select id from public.discover_posts where author_id = v_uid);
  delete from public.discover_posts where author_id = v_uid;

  -- Collection (crate links cascade)
  delete from public.vinyl_entries where owner_id = v_uid;
  delete from public.crates where owner_id = v_uid;

  -- Social and devices (blocks and filed reports cascade with the user row)
  delete from public.friendships where v_uid in (requester_id, addressee_id);
  delete from public.reports where target_type = 'user' and target_id = v_uid;
  delete from public.device_tokens where user_id = v_uid;

  delete from public.users where id = v_uid;
end;
$$;
revoke all on function public.delete_account_data(uuid) from public, anon, authenticated;
grant execute on function public.delete_account_data(uuid) to service_role;
