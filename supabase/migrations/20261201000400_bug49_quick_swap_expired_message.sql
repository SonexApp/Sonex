-- BUG-49 (found Dec 1 in the database checks): confirming or cancelling a
-- Quick Swap that had just expired said "isn't waiting for you"; it now says
-- it expired.

create or replace function private.respond_quick_swap(p_exchange_id uuid, p_action text)
returns public.exchanges
language plpgsql security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_ex public.exchanges;
begin
  perform private.expire_quick_swaps(v_me);
  if p_action not in ('confirm', 'decline') then raise exception 'invalid action'; end if;
  select * into v_ex from public.exchanges where id = p_exchange_id and kind = 'quick_swap' for update;
  if v_ex.id is null or v_me <> v_ex.buyer_id then raise exception 'exchange not found'; end if;
  if v_ex.status = 'cancelled' and v_ex.expires_at <= now() then raise exception 'this Quick Swap expired'; end if;

  if p_action = 'decline' then
    if v_ex.status not in ('offer', 'accepted') then raise exception 'this Quick Swap is already closed'; end if;
    update public.exchanges set status = 'rejected', last_actor_id = v_me, updated_at = now(), updated_by = v_me
     where id = p_exchange_id returning * into v_ex;
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v_me, v_ex.seller_id, v_ex.id, 'Declined the Quick Swap', true);
  else
    if v_ex.status <> 'offer' then raise exception 'this Quick Swap isn''t waiting for you'; end if;
    -- Confirmed: an hour to pay in person and tap Complete.
    update public.exchanges set status = 'accepted', last_actor_id = v_me, updated_at = now(), updated_by = v_me,
           expires_at = now() + interval '1 hour'
     where id = p_exchange_id returning * into v_ex;
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v_me, v_ex.seller_id, v_ex.id,
            'Confirmed — paying $' || to_char(v_ex.offer_amt, 'FM999999990.00') || ' in person', true);
  end if;
  return v_ex;
end; $$;

create or replace function private.cancel_quick_swap(p_exchange_id uuid)
returns public.exchanges
language plpgsql security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_ex public.exchanges;
begin
  perform private.expire_quick_swaps(v_me);
  select * into v_ex from public.exchanges where id = p_exchange_id and kind = 'quick_swap' for update;
  if v_ex.id is null or v_me <> v_ex.seller_id then raise exception 'exchange not found'; end if;
  if v_ex.status = 'cancelled' and v_ex.expires_at <= now() then raise exception 'this Quick Swap already expired'; end if;
  if v_ex.status <> 'offer' then
    raise exception 'the buyer already confirmed — ask them to decline, or let it expire'; end if;
  update public.exchanges set status = 'cancelled', last_actor_id = v_me, updated_at = now(), updated_by = v_me
   where id = p_exchange_id returning * into v_ex;
  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_me, v_ex.buyer_id, v_ex.id, 'Cancelled the Quick Swap', true);
  return v_ex;
end; $$;
