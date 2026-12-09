-- SNX-83 Quick Swap (CR-004, owner-approved Dec 1): a seller rings up one or
-- more For Sale records and sends them to the buyer standing in front of them
-- by scanning the buyer's short-lived profile code. v1 is cash only: the buyer
-- confirms, pays in person, then taps Complete. Apple Pay comes with SNX-42.
--
-- Status reuse (no new statuses): offer = sent, waiting for the buyer;
-- accepted = buyer confirmed, pay in person; completed; rejected = buyer
-- declined; cancelled = seller cancelled, expired, blocked, or a record was
-- sold elsewhere.
--
-- Security: the acting user always comes from auth.uid(); clients can't write
-- exchange_items or receive_tokens directly (RPCs only); each record is locked
-- FOR UPDATE so two carts can't sell the same record; totals are recomputed
-- on the server.

-- ── Schema ─────────────────────────────────────────────────────────────────
alter table public.exchanges
  add column if not exists kind text not null default 'offer'
    check (kind in ('offer', 'quick_swap')),
  add column if not exists expires_at timestamptz;

-- SNX-90 + Quick Swap: every cash part is ≥ $2; a Quick Swap has no selling_id.
alter table public.exchanges drop constraint if exists exchanges_offer_kind_check;
alter table public.exchanges add constraint exchanges_offer_kind_check check (
  status in ('completed', 'rejected', 'cancelled')
  or (kind = 'quick_swap' and selling_id is null and buying_id is null and offer_amt >= 2)
  or (kind = 'offer' and selling_id is not null
      and (offer_amt is null or offer_amt >= 2)
      and (buying_id is not null or offer_amt >= 2)));

create table if not exists public.exchange_items (
  id                uuid primary key default gen_random_uuid(),
  exchange_id       uuid not null references public.exchanges(id) on delete cascade,
  vinyl_entry_id    uuid references public.vinyl_entries(id) on delete set null,
  side              text not null default 'seller' check (side in ('seller', 'buyer')),
  price_cents       integer not null check (price_cents between 0 and 10000000),
  -- REQ-34 snapshot, written at completion
  release_id        text,
  media_grade       text,
  sleeve_grade      text,
  created_at        timestamptz not null default now(),
  unique (exchange_id, vinyl_entry_id)
);
create index if not exists exchange_items_vinyl_idx on public.exchange_items (vinyl_entry_id);

alter table public.exchange_items enable row level security;
revoke all on public.exchange_items from anon, authenticated;
grant select on public.exchange_items to authenticated;
create policy "exchange_items: read as participant" on public.exchange_items
  for select to authenticated
  using (exists (select 1 from public.exchanges e
                  where e.id = exchange_items.exchange_id
                    and (select private.current_sonex_user_id()) in (e.seller_id, e.buyer_id)));

create index if not exists exchanges_open_quick_swap_idx on public.exchanges (expires_at)
  where kind = 'quick_swap' and status in ('offer', 'accepted');

-- Profile codes (SNX-83c): random, single use, 5 minutes. Never the user id,
-- so a screenshot of someone's code can't be used later to push carts at them.
create table if not exists public.receive_tokens (
  token       text primary key check (token ~ '^[A-Za-z0-9_-]{22}$'),
  user_id     uuid not null references public.users(id) on delete cascade,
  expires_at  timestamptz not null,
  used_at     timestamptz
);
create index if not exists receive_tokens_user_idx on public.receive_tokens (user_id);
alter table public.receive_tokens enable row level security;
revoke all on public.receive_tokens from anon, authenticated;

-- ── Helpers (not callable by clients) ──────────────────────────────────────
create or replace function private.random_token() returns text
language sql volatile set search_path to '' as $$
  select translate(rtrim(encode(extensions.gen_random_bytes(16), 'base64'), '='), '+/', '-_');
$$;
revoke all on function private.random_token() from public, anon, authenticated;

-- A record is "on hold" while it's in an open, unexpired Quick Swap.
create or replace function private.record_on_hold(p_vinyl_id uuid, p_except uuid default null)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.exchange_items i
      join public.exchanges e on e.id = i.exchange_id
     where i.vinyl_entry_id = p_vinyl_id
       and e.kind = 'quick_swap'
       and e.status in ('offer', 'accepted')
       and e.expires_at > now()
       and e.id is distinct from p_except);
$$;
revoke all on function private.record_on_hold(uuid, uuid) from public, anon;
grant execute on function private.record_on_hold(uuid, uuid) to authenticated;

-- Expires the caller's lapsed Quick Swaps (frees their records). Called at the
-- start of every Quick Swap RPC and when the Exchanges tab loads.
create or replace function private.expire_quick_swaps(p_user uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare v record;
begin
  for v in
    update public.exchanges
       set status = 'cancelled', updated_at = now()
     where kind = 'quick_swap' and status in ('offer', 'accepted')
       and expires_at <= now()
       and p_user in (seller_id, buyer_id)
    returning id, seller_id, buyer_id
  loop
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v.seller_id, v.buyer_id, v.id, 'Quick Swap expired — the records are available again', true);
  end loop;
end; $$;
revoke all on function private.expire_quick_swaps(uuid) from public, anon, authenticated;

-- Offers can't be made, accepted or completed on a held record.
create or replace function public.validate_exchange_terms(
  p_seller_id uuid, p_buyer_id uuid, p_selling_id uuid, p_buying_id uuid, p_offer_amt numeric)
 returns void
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
begin
  if p_seller_id = p_buyer_id then raise exception 'you cannot make an offer on your own record'; end if;
  if public.is_blocked_between(p_seller_id, p_buyer_id) then
    raise exception 'you can''t exchange with this user'; end if;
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
  if p_buying_id is not null and coalesce(p_offer_amt, 0) > 0 and p_offer_amt < 2 then
    raise exception 'a cash sweetener must be at least $2'; end if;
  if not exists (select 1 from public.vinyl_entries where id = p_selling_id and owner_id = p_seller_id) then
    raise exception 'the seller no longer owns that record'; end if;
  if p_buying_id is not null and not exists (
       select 1 from public.vinyl_entries where id = p_buying_id and owner_id = p_buyer_id) then
    raise exception 'the buyer no longer owns that record'; end if;
  if private.record_on_hold(p_selling_id) or (p_buying_id is not null and private.record_on_hold(p_buying_id)) then
    raise exception 'that record is on hold in a Quick Swap'; end if;
end;
$function$;

-- A held record can't be deleted either.
create or replace function public.prevent_delete_of_record_in_active_exchange()
 returns trigger language plpgsql set search_path to '' as $function$
begin
  if exists (select 1 from public.exchanges e
              where e.status in ('offer', 'counter', 'accepted')
                and old.id in (e.selling_id, e.buying_id))
     or private.record_on_hold(old.id) then
    raise exception 'This record is part of an active exchange. Decline or finish the exchange first.'
      using errcode = 'P0001';
  end if;
  return old;
end; $function$;

-- ── RPCs ───────────────────────────────────────────────────────────────────

-- Buyer: a fresh code for My Code. Older codes of this user stop working.
create or replace function private.create_receive_token()
returns table (token text, expires_at timestamptz)
language plpgsql security definer set search_path to '' as $$
declare v_user uuid := public.require_sonex_user_id(); v_token text;
begin
  delete from public.receive_tokens r where r.user_id = v_user;
  v_token := private.random_token();
  insert into public.receive_tokens (token, user_id, expires_at)
  values (v_token, v_user, now() + interval '5 minutes');
  return query select v_token, now() + interval '5 minutes';
end; $$;

-- Seller: who does this code belong to? (shown before sending: "Send to @buyer?")
create or replace function private.peek_receive_token(p_token text)
returns table (user_id uuid, username text, display_name text, avatar_url text)
language plpgsql stable security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_user uuid;
begin
  select r.user_id into v_user from public.receive_tokens r
   where r.token = p_token and r.used_at is null and r.expires_at > now();
  if v_user is null then raise exception 'this code has expired — ask them to refresh My Code'; end if;
  if v_user = v_me then raise exception 'that''s your own code'; end if;
  if public.is_blocked_between(v_me, v_user) then raise exception 'you can''t exchange with this user'; end if;
  return query select u.id, u.username, u.display_name, u.avatar_url from public.users u where u.id = v_user;
end; $$;

-- Seller: send the cart. p_items = [{"vinyl_entry_id": uuid, "price_cents": int}, …]
create or replace function private.create_quick_swap(p_receive_token text, p_items jsonb, p_total_cents integer)
returns public.exchanges
language plpgsql security definer set search_path to '' as $$
declare
  v_seller uuid := public.require_sonex_user_id();
  v_buyer  uuid;
  v_item   jsonb;
  v_vinyl  public.vinyl_entries;
  v_total  bigint := 0;
  v_count  int;
  v_ex     public.exchanges;
  v_price  integer;
begin
  perform private.expire_quick_swaps(v_seller);

  select r.user_id into v_buyer from public.receive_tokens r
   where r.token = p_receive_token and r.used_at is null and r.expires_at > now()
   for update;
  if v_buyer is null then raise exception 'this code has expired — ask them to refresh My Code'; end if;
  if v_buyer = v_seller then raise exception 'you can''t sell to yourself'; end if;
  if public.is_blocked_between(v_seller, v_buyer) then raise exception 'you can''t exchange with this user'; end if;

  if jsonb_typeof(p_items) <> 'array' then raise exception 'invalid cart'; end if;
  v_count := jsonb_array_length(p_items);
  if v_count < 1 or v_count > 25 then raise exception 'a Quick Swap holds 1 to 25 records'; end if;
  if (select count(distinct x->>'vinyl_entry_id') from jsonb_array_elements(p_items) x) <> v_count then
    raise exception 'a record is in the cart twice'; end if;

  -- Lock in a stable order so two carts can't deadlock or double-sell.
  for v_item in select x from jsonb_array_elements(p_items) x order by x->>'vinyl_entry_id' loop
    v_price := (v_item->>'price_cents')::integer;
    if v_price is null or v_price < 0 or v_price > 10000000 then raise exception 'invalid price'; end if;
    select * into v_vinyl from public.vinyl_entries
     where id = (v_item->>'vinyl_entry_id')::uuid for update;
    if v_vinyl.id is null or v_vinyl.owner_id <> v_seller then
      raise exception 'you no longer own one of these records'; end if;
    if not coalesce(v_vinyl.for_sale, false) then
      raise exception '"%" isn''t listed for sale', v_vinyl.title; end if;
    if private.record_on_hold(v_vinyl.id) then
      raise exception '"%" is already in another Quick Swap', v_vinyl.title; end if;
    v_total := v_total + v_price;
  end loop;

  if v_total <> p_total_cents then raise exception 'the total changed — check the cart and try again'; end if;
  if v_total < 200 then raise exception 'a Quick Swap total must be at least $2'; end if;
  if v_total > 10000000 then raise exception 'a Quick Swap total can be at most $100,000'; end if;

  update public.receive_tokens set used_at = now() where token = p_receive_token;

  insert into public.exchanges (kind, seller_id, buyer_id, offer_amt, status, last_actor_id,
                                updated_at, updated_by, expires_at)
  values ('quick_swap', v_seller, v_buyer, v_total / 100.0, 'offer', v_seller,
          now(), v_seller, now() + interval '15 minutes')
  returning * into v_ex;

  insert into public.exchange_items (exchange_id, vinyl_entry_id, side, price_cents)
  select v_ex.id, (x->>'vinyl_entry_id')::uuid, 'seller', (x->>'price_cents')::integer
    from jsonb_array_elements(p_items) x;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_seller, v_buyer, v_ex.id,
          'Quick Swap: ' || v_count || case when v_count = 1 then ' record' else ' records' end
          || ' · $' || to_char(v_total / 100.0, 'FM999999990.00') || ' — open it to confirm', true);
  return v_ex;
end; $$;

-- Buyer: confirm (then pay in person) or decline.
create or replace function private.respond_quick_swap(p_exchange_id uuid, p_action text)
returns public.exchanges
language plpgsql security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_ex public.exchanges;
begin
  perform private.expire_quick_swaps(v_me);
  if p_action not in ('confirm', 'decline') then raise exception 'invalid action'; end if;
  select * into v_ex from public.exchanges where id = p_exchange_id and kind = 'quick_swap' for update;
  if v_ex.id is null or v_me <> v_ex.buyer_id then raise exception 'exchange not found'; end if;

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

-- Seller: cancel before the buyer confirms.
create or replace function private.cancel_quick_swap(p_exchange_id uuid)
returns public.exchanges
language plpgsql security definer set search_path to '' as $$
declare v_me uuid := public.require_sonex_user_id(); v_ex public.exchanges;
begin
  perform private.expire_quick_swaps(v_me);
  select * into v_ex from public.exchanges where id = p_exchange_id and kind = 'quick_swap' for update;
  if v_ex.id is null or v_me <> v_ex.seller_id then raise exception 'exchange not found'; end if;
  if v_ex.status <> 'offer' then
    raise exception 'the buyer already confirmed — ask them to decline, or let it expire'; end if;
  update public.exchanges set status = 'cancelled', last_actor_id = v_me, updated_at = now(), updated_by = v_me
   where id = p_exchange_id returning * into v_ex;
  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_me, v_ex.buyer_id, v_ex.id, 'Cancelled the Quick Swap', true);
  return v_ex;
end; $$;

-- Buyer: paid in person → records move to the buyer's Unsorted crate.
create or replace function private.complete_quick_swap(p_exchange_id uuid)
returns public.exchanges
language plpgsql security definer set search_path to '' as $$
declare
  v_me    uuid := public.require_sonex_user_id();
  v_ex    public.exchanges;
  v_item  record;
  v_vinyl public.vinyl_entries;
  v_ids   uuid[];
  v_other record;
begin
  perform private.expire_quick_swaps(v_me);
  select * into v_ex from public.exchanges where id = p_exchange_id and kind = 'quick_swap' for update;
  if v_ex.id is null or v_me not in (v_ex.seller_id, v_ex.buyer_id) then raise exception 'exchange not found'; end if;
  if v_me <> v_ex.buyer_id then raise exception 'only the buyer can complete this Quick Swap'; end if;
  if v_ex.status = 'cancelled' and v_ex.expires_at <= now() then raise exception 'this Quick Swap expired'; end if;
  if v_ex.status <> 'accepted' then raise exception 'confirm the Quick Swap before completing it'; end if;
  if public.is_blocked_between(v_ex.seller_id, v_ex.buyer_id) then raise exception 'you can''t exchange with this user'; end if;

  for v_item in select * from public.exchange_items where exchange_id = p_exchange_id order by vinyl_entry_id loop
    select * into v_vinyl from public.vinyl_entries where id = v_item.vinyl_entry_id for update;
    if v_vinyl.id is null or v_vinyl.owner_id <> v_ex.seller_id then
      raise exception 'the seller no longer owns one of these records'; end if;
    update public.exchange_items
       set release_id = v_vinyl.musicbrainz_release_id, media_grade = v_vinyl.media_grade,
           sleeve_grade = v_vinyl.sleeve_grade
     where id = v_item.id;
    perform public.transfer_vinyl_entry(v_vinyl.id, v_ex.buyer_id);
    v_ids := array_append(v_ids, v_vinyl.id);
  end loop;

  update public.exchanges
     set status = 'completed', completed_at = now(), last_actor_id = v_me, updated_at = now(),
         updated_by = v_me, expires_at = null, exchange_kind = 'cash_sale',
         final_cash_amount = v_ex.offer_amt
   where id = p_exchange_id returning * into v_ex;

  for v_item in select * from public.exchange_items where exchange_id = p_exchange_id loop
    perform private.add_sale_artifact(v_item.vinyl_entry_id, v_ex, v_ex.seller_id, v_ex.buyer_id,
                                      v_item.price_cents / 100.0);
  end loop;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_me, v_ex.seller_id, v_ex.id, 'Quick Swap complete — the records are in your Unsorted crate', true);

  -- Every other open offer on these records closes.
  for v_other in
    update public.exchanges
       set status = 'cancelled', last_actor_id = v_me, updated_at = now(), updated_by = v_me
     where id <> p_exchange_id and kind = 'offer'
       and status in ('offer', 'counter', 'accepted')
       and (selling_id = any(v_ids) or buying_id = any(v_ids))
    returning id, seller_id, buyer_id
  loop
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v_other.seller_id, v_other.buyer_id, v_other.id,
            'Closed automatically — a record in this offer was exchanged elsewhere', true);
  end loop;
  return v_ex;
end; $$;

create or replace function private.sweep_quick_swaps()
returns void language plpgsql security definer set search_path to '' as $$
begin perform private.expire_quick_swaps(public.require_sonex_user_id()); end; $$;

-- Offers on a record that is completed through complete_swap must also free
-- any Quick Swap that holds it (can't happen: held records can't be traded,
-- validate_exchange_terms refuses) — nothing to do.

-- ── public wrappers (NFR-03 pattern) ───────────────────────────────────────
create or replace function public.create_receive_token()
returns table (token text, expires_at timestamptz) language sql security invoker set search_path to ''
as $$ select * from private.create_receive_token() $$;
create or replace function public.peek_receive_token(p_token text)
returns table (user_id uuid, username text, display_name text, avatar_url text) language sql stable security invoker set search_path to ''
as $$ select * from private.peek_receive_token(p_token) $$;
create or replace function public.create_quick_swap(p_receive_token text, p_items jsonb, p_total_cents integer)
returns public.exchanges language sql security invoker set search_path to ''
as $$ select * from private.create_quick_swap(p_receive_token, p_items, p_total_cents) $$;
create or replace function public.respond_quick_swap(p_exchange_id uuid, p_action text)
returns public.exchanges language sql security invoker set search_path to ''
as $$ select * from private.respond_quick_swap(p_exchange_id, p_action) $$;
create or replace function public.cancel_quick_swap(p_exchange_id uuid)
returns public.exchanges language sql security invoker set search_path to ''
as $$ select * from private.cancel_quick_swap(p_exchange_id) $$;
create or replace function public.complete_quick_swap(p_exchange_id uuid)
returns public.exchanges language sql security invoker set search_path to ''
as $$ select * from private.complete_quick_swap(p_exchange_id) $$;
create or replace function public.sweep_quick_swaps()
returns void language sql security invoker set search_path to ''
as $$ select private.sweep_quick_swaps() $$;

do $$
declare f text;
begin
  foreach f in array array[
    'create_receive_token()', 'peek_receive_token(text)',
    'create_quick_swap(text, jsonb, integer)', 'respond_quick_swap(uuid, text)',
    'cancel_quick_swap(uuid)', 'complete_quick_swap(uuid)', 'sweep_quick_swaps()']
  loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
    execute format('revoke all on function private.%s from public, anon', f);
    execute format('grant execute on function private.%s to authenticated', f);
  end loop;
end $$;
