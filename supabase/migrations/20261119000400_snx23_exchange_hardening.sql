-- SNX-23 (WBS 1.7.6): exchange data hardening.
--   SCH-01  money as numeric(10,2), not float
--   SCH-02  statuses consolidated (D-24): offer, counter, accepted, completed,
--           rejected, cancelled. "confirmed" is gone: accept → complete at the
--           meetup. "cancelled" is for system closures only (record exchanged
--           elsewhere, account deleted); people decline (= rejected).
--   SCH-03  each row is one of the three D-24 kinds
--   REQ-34  completion captures the final terms for price history

-- 1. Money
alter table public.exchanges
  alter column offer_amt type numeric(10,2) using round(offer_amt::numeric, 2);

-- 2. Statuses. Confirmed-but-not-completed rows go back to accepted (no
--    records moved yet); swapped rows are completed.
alter table public.exchanges drop constraint if exists exchanges_status_check;
update public.exchanges set status = 'offer'     where status = 'pending';
update public.exchanges set status = 'accepted'  where status = 'confirmed';
update public.exchanges set status = 'completed' where status = 'swapped';
alter table public.exchanges
  add constraint exchanges_status_check
  check (status in ('offer', 'counter', 'accepted', 'completed', 'rejected', 'cancelled'));

-- 3. Kinds (D-24, Q-56): swap = record, no cash; swap + sweetener = record and
--    cash > 0; cash sale = no record and at least $2. Closed rows are exempt:
--    their records may since have been deleted (FK set null).
alter table public.exchanges drop constraint if exists exchanges_offer_kind_check;
alter table public.exchanges
  add constraint exchanges_offer_kind_check
  check (status in ('completed', 'rejected', 'cancelled')
         or (selling_id is not null
             and offer_amt is distinct from 0
             and (buying_id is not null or coalesce(offer_amt, 0) >= 2)));

-- 4. REQ-34 snapshot, written once by complete_swap.
alter table public.exchanges
  add column if not exists exchange_kind text
    check (exchange_kind in ('swap', 'swap_sweetener', 'cash_sale')),
  add column if not exists final_cash_amount      numeric(10,2),
  add column if not exists selling_release_id     text,
  add column if not exists selling_media_grade    text,
  add column if not exists selling_sleeve_grade   text,
  add column if not exists buying_release_id      text,
  add column if not exists buying_media_grade     text,
  add column if not exists buying_sleeve_grade    text;

-- 5. Functions -------------------------------------------------------------

create or replace function public.validate_exchange_terms(
  p_seller_id uuid, p_buyer_id uuid, p_selling_id uuid, p_buying_id uuid, p_offer_amt numeric)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_seller_id = p_buyer_id then raise exception 'you cannot make an offer on your own record'; end if;
  if p_selling_id is null then raise exception 'an exchange must include the seller''s record'; end if;
  if p_selling_id = p_buying_id then raise exception 'selling_id and buying_id must differ'; end if;
  if p_offer_amt is not null and (p_offer_amt < 0 or p_offer_amt > 100000) then
    raise exception 'cash amount must be between 0 and 100,000'; end if;
  if p_offer_amt is not null and p_offer_amt <> round(p_offer_amt, 2) then
    raise exception 'cash amount must be in whole cents'; end if;
  if p_buying_id is null and coalesce(p_offer_amt, 0) = 0 then
    raise exception 'an offer must include a record or a cash amount'; end if;
  if p_buying_id is null and p_offer_amt < 2 then
    raise exception 'a cash offer must be at least $2'; end if;
  if not exists (select 1 from public.vinyl_entries where id = p_selling_id and owner_id = p_seller_id) then
    raise exception 'the seller no longer owns that record'; end if;
  if p_buying_id is not null and not exists (
       select 1 from public.vinyl_entries where id = p_buying_id and owner_id = p_buyer_id) then
    raise exception 'the buyer no longer owns that record'; end if;
end;
$$;

create or replace function public.respond_to_exchange(p_exchange_id uuid, p_action text)
returns public.exchanges
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := public.require_sonex_user_id();
  v_exchange public.exchanges;
  v_new_status text;
  v_body text;
begin
  if p_action not in ('accept', 'reject') then
    raise exception 'invalid action';
  end if;

  select * into v_exchange from public.exchanges where id = p_exchange_id for update;
  if v_exchange.id is null or v_actor_id not in (v_exchange.seller_id, v_exchange.buyer_id) then
    raise exception 'exchange not found';
  end if;

  if p_action = 'reject' then
    if v_exchange.status in ('completed', 'rejected', 'cancelled') then
      raise exception 'this exchange is already closed';
    end if;
    v_new_status := 'rejected';
    v_body := 'Declined';
  else
    if v_exchange.last_actor_id = v_actor_id then
      raise exception 'it is not your turn';
    end if;
    if v_exchange.status not in ('offer', 'counter') then
      raise exception 'exchange is not awaiting acceptance';
    end if;
    perform public.validate_exchange_terms(v_exchange.seller_id, v_exchange.buyer_id,
      v_exchange.selling_id, v_exchange.buying_id, v_exchange.offer_amt);
    v_new_status := 'accepted';
    v_body := 'Accepted! Meet up to complete the exchange.';
  end if;

  update public.exchanges
     set status = v_new_status, last_actor_id = v_actor_id, updated_at = now(), updated_by = v_actor_id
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

create or replace function public.completed_swap_count(p_user_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer from public.exchanges
   where status = 'completed' and p_user_id in (seller_id, buyer_id);
$$;

create or replace function public.prevent_delete_of_record_in_active_exchange()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (select 1 from public.exchanges e
              where e.status in ('offer', 'counter', 'accepted')
                and old.id in (e.selling_id, e.buying_id)) then
    raise exception 'This record is part of an active exchange. Decline or finish the exchange first.'
      using errcode = 'P0001';
  end if;
  return old;
end;
$$;

-- Messages may be sent while an exchange is open or after it completes, not
-- once it's declined or closed.
drop policy if exists "messages: send as yourself to the other party" on public.messages;
create policy "messages: send as yourself to the other party"
  on public.messages for insert to authenticated
  with check (
    is_system = false
    and sender_id = (select public.current_sonex_user_id())
    and exists (select 1 from public.exchanges e
                 where e.id = messages.exchange_id
                   and e.status not in ('rejected', 'cancelled')
                   and ((e.seller_id = messages.sender_id and e.buyer_id = messages.reciever_id)
                     or (e.buyer_id = messages.sender_id and e.seller_id = messages.reciever_id))));
