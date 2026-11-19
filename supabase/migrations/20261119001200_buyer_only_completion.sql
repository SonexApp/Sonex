-- Owner decision (Nov 19, device test of SNX-23): only the buyer completes an
-- accepted exchange, to prevent seller fraud (marking a sale complete without
-- handing over the record). Same function as 20261119000400, now in the
-- private schema (20261119001100), plus the buyer check.
create or replace function private.complete_swap(p_exchange_id uuid)
returns public.exchanges
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := public.require_sonex_user_id();
  v_exchange public.exchanges;
  v_sold     public.vinyl_entries;
  v_bought   public.vinyl_entries;
  v_other    record;
begin
  select * into v_exchange from public.exchanges where id = p_exchange_id for update;
  if v_exchange.id is null or v_actor_id not in (v_exchange.seller_id, v_exchange.buyer_id) then
    raise exception 'exchange not found';
  end if;
  if v_exchange.status <> 'accepted' then
    raise exception 'exchange must be accepted before it can be completed';
  end if;
  -- Only the buyer confirms the hand-off: they're the one receiving the
  -- record (and, for a sale, paying), so a seller can't mark a sale complete
  -- without delivering (owner, Nov 19).
  if v_actor_id <> v_exchange.buyer_id then
    raise exception 'only the buyer can complete this exchange';
  end if;

  -- Lock both records and make sure neither changed hands since acceptance.
  select * into v_sold   from public.vinyl_entries where id = v_exchange.selling_id for update;
  select * into v_bought from public.vinyl_entries where id = v_exchange.buying_id  for update;
  perform public.validate_exchange_terms(v_exchange.seller_id, v_exchange.buyer_id,
    v_exchange.selling_id, v_exchange.buying_id, v_exchange.offer_amt);

  perform public.transfer_vinyl_entry(v_exchange.selling_id, v_exchange.buyer_id);
  if v_exchange.buying_id is not null then
    perform public.transfer_vinyl_entry(v_exchange.buying_id, v_exchange.seller_id);
  end if;

  update public.exchanges
     set status               = 'completed',
         completed_at         = now(),
         last_actor_id        = v_actor_id,
         updated_at           = now(),
         updated_by           = v_actor_id,
         -- REQ-34 snapshot (the records' grades / IDs at the moment of sale)
         exchange_kind        = case
                                  when v_exchange.buying_id is null then 'cash_sale'
                                  when coalesce(v_exchange.offer_amt, 0) > 0 then 'swap_sweetener'
                                  else 'swap' end,
         final_cash_amount    = coalesce(v_exchange.offer_amt, 0),
         selling_release_id   = v_sold.musicbrainz_release_id,
         selling_media_grade  = v_sold.media_grade,
         selling_sleeve_grade = v_sold.sleeve_grade,
         buying_release_id    = v_bought.musicbrainz_release_id,
         buying_media_grade   = v_bought.media_grade,
         buying_sleeve_grade  = v_bought.sleeve_grade
   where id = p_exchange_id
  returning * into v_exchange;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_actor_id,
          case when v_actor_id = v_exchange.seller_id then v_exchange.buyer_id else v_exchange.seller_id end,
          p_exchange_id, 'Exchange complete — records moved to each owner''s Unsorted crate', true);

  -- Any other open exchange involving these records can no longer happen.
  for v_other in
    update public.exchanges
       set status = 'cancelled', last_actor_id = v_actor_id, updated_at = now(), updated_by = v_actor_id
     where id <> p_exchange_id
       and status in ('offer', 'counter', 'accepted')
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
