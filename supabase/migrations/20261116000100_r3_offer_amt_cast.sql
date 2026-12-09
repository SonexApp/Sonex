-- offer_amt is a real column; cast to numeric when validating (found in R3 test run).

create or replace function public.respond_to_exchange(p_exchange_id uuid, p_action text)
returns public.exchanges
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id   uuid := public.require_sonex_user_id();
  v_exchange   public.exchanges;
  v_new_status text;
  v_body       text;
begin
  if p_action not in ('accept', 'reject', 'confirm') then
    raise exception 'invalid action';
  end if;

  select * into v_exchange from public.exchanges where id = p_exchange_id for update;
  if v_exchange.id is null or v_actor_id not in (v_exchange.seller_id, v_exchange.buyer_id) then
    raise exception 'exchange not found';
  end if;

  if p_action = 'reject' then
    if v_exchange.status in ('swapped', 'rejected') then
      raise exception 'this exchange is already closed';
    end if;
    v_new_status := 'rejected';
    v_body := 'Declined the offer';
  else
    if v_exchange.last_actor_id = v_actor_id then
      raise exception 'it is not your turn';
    end if;
    if p_action = 'accept' then
      if v_exchange.status not in ('offer', 'counter') then
        raise exception 'exchange is not awaiting acceptance';
      end if;
      -- Terms must still be valid (records may have been traded away since).
      perform public.validate_exchange_terms(v_exchange.seller_id, v_exchange.buyer_id,
        v_exchange.selling_id, v_exchange.buying_id, v_exchange.offer_amt::numeric);
      v_new_status := 'accepted';
      v_body := 'Accepted — waiting on confirmation';
    else
      if v_exchange.status <> 'accepted' then
        raise exception 'exchange must be accepted before it can be confirmed';
      end if;
      v_new_status := 'confirmed';
      v_body := 'Confirmed! Meet up to complete the exchange.';
    end if;
  end if;

  update public.exchanges
     set status        = v_new_status,
         last_actor_id = v_actor_id,
         updated_at    = now(),
         updated_by    = v_actor_id
   where id = p_exchange_id
  returning * into v_exchange;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_actor_id,
          case when v_actor_id = v_exchange.seller_id then v_exchange.buyer_id else v_exchange.seller_id end,
          p_exchange_id, v_body, true);

  return v_exchange;
end;
$$;

create or replace function public.complete_swap(p_exchange_id uuid)
returns public.exchanges
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := public.require_sonex_user_id();
  v_exchange public.exchanges;
  v_other    record;
begin
  select * into v_exchange from public.exchanges where id = p_exchange_id for update;
  if v_exchange.id is null or v_actor_id not in (v_exchange.seller_id, v_exchange.buyer_id) then
    raise exception 'exchange not found';
  end if;
  if v_exchange.status <> 'confirmed' then
    raise exception 'exchange must be confirmed before it can be completed';
  end if;

  -- Lock both records and make sure neither changed hands since confirmation.
  perform 1 from public.vinyl_entries
   where id in (v_exchange.selling_id, v_exchange.buying_id) for update;
  perform public.validate_exchange_terms(v_exchange.seller_id, v_exchange.buyer_id,
    v_exchange.selling_id, v_exchange.buying_id, v_exchange.offer_amt::numeric);

  perform public.transfer_vinyl_entry(v_exchange.selling_id, v_exchange.buyer_id);
  if v_exchange.buying_id is not null then
    perform public.transfer_vinyl_entry(v_exchange.buying_id, v_exchange.seller_id);
  end if;

  update public.exchanges
     set status        = 'swapped',
         completed_at  = now(),
         last_actor_id = v_actor_id,
         updated_at    = now(),
         updated_by    = v_actor_id
   where id = p_exchange_id
  returning * into v_exchange;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_actor_id,
          case when v_actor_id = v_exchange.seller_id then v_exchange.buyer_id else v_exchange.seller_id end,
          p_exchange_id, 'Exchange complete — records moved to each owner''s Unsorted crate', true);

  -- Any other open exchange involving these records can no longer happen.
  for v_other in
    update public.exchanges
       set status = 'rejected', last_actor_id = v_actor_id, updated_at = now(), updated_by = v_actor_id
     where id <> p_exchange_id
       and status not in ('swapped', 'rejected')
       and (selling_id in (v_exchange.selling_id, v_exchange.buying_id)
            or buying_id in (v_exchange.selling_id, v_exchange.buying_id))
    returning id, seller_id, buyer_id
  loop
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v_other.seller_id, v_other.buyer_id, v_other.id,
            'Closed automatically — a record in this offer was exchanged elsewhere', true);
  end loop;

  return v_exchange;
end;
$$;
