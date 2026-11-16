-- =============================================================================
-- R3 Exchange: authorization, counters, completion
--   SNX-13 / RSK-02  Derive the acting user from auth.uid(); never trust a
--                    caller-supplied user id. Revoke EXECUTE from anon/PUBLIC.
--                    Remove the duplicate create_exchange overload.
--   SNX-12 / BUG-04  Offer messages are sent BY the buyer (the caller), not the
--                    seller, so they render on the correct side of the thread.
--   SNX-10           submit_counter takes the complete new terms.
--   SNX-11           complete_swap moves each record into the new owner's
--                    Unsorted crate and closes other open offers on it.
--   RLS              All exchange writes go through the functions above;
--                    messages can only be sent as yourself; vinyl_entries can
--                    only be updated by their owner.
--
-- NOTE: public.users.id (the "Sonex user id") is what every *_id column holds.
--       public.users.user_id is the auth.users id (= auth.uid()).
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- Helper: the calling user's Sonex id (null when not signed in)
-- -----------------------------------------------------------------------------
create or replace function public.current_sonex_user_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select u.id from public.users u where u.user_id = auth.uid() limit 1;
$$;

revoke all on function public.current_sonex_user_id() from public, anon;
grant execute on function public.current_sonex_user_id() to authenticated;

-- Raises unless the caller is signed in; returns their Sonex id.
create or replace function public.require_sonex_user_id()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid := public.current_sonex_user_id();
begin
  if v_id is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  return v_id;
end;
$$;

revoke all on function public.require_sonex_user_id() from public, anon;
grant execute on function public.require_sonex_user_id() to authenticated;

-- Shared validation of a set of exchange terms.
create or replace function public.validate_exchange_terms(
  p_seller_id  uuid,
  p_buyer_id   uuid,
  p_selling_id uuid,
  p_buying_id  uuid,
  p_offer_amt  numeric
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_seller_id = p_buyer_id then
    raise exception 'you cannot make an offer on your own record';
  end if;
  if p_selling_id is null then
    raise exception 'an exchange must include the seller''s record';
  end if;
  if p_selling_id = p_buying_id then
    raise exception 'selling_id and buying_id must differ';
  end if;
  if p_offer_amt is not null and (p_offer_amt < 0 or p_offer_amt > 100000) then
    raise exception 'cash amount must be between 0 and 100,000';
  end if;
  if p_buying_id is null and coalesce(p_offer_amt, 0) = 0 then
    raise exception 'an offer must include a record or a cash amount';
  end if;
  if not exists (select 1 from public.vinyl_entries
                 where id = p_selling_id and owner_id = p_seller_id) then
    raise exception 'the seller no longer owns that record';
  end if;
  if p_buying_id is not null and not exists (
       select 1 from public.vinyl_entries
       where id = p_buying_id and owner_id = p_buyer_id) then
    raise exception 'the buyer no longer owns that record';
  end if;
end;
$$;

revoke all on function public.validate_exchange_terms(uuid, uuid, uuid, uuid, numeric) from public, anon, authenticated;

-- Human-readable summary of terms, used for system messages.
create or replace function public.describe_exchange_terms(p_buying_id uuid, p_offer_amt numeric)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_buying_id is not null and coalesce(p_offer_amt, 0) > 0
      then format('a record + $%s cash', trim(to_char(p_offer_amt, 'FM999999990.00')))
    when p_buying_id is not null
      then 'a record'
    else format('$%s cash', trim(to_char(coalesce(p_offer_amt, 0), 'FM999999990.00')))
  end;
$$;

revoke all on function public.describe_exchange_terms(uuid, numeric) from public, anon, authenticated;

-- -----------------------------------------------------------------------------
-- create_exchange — caller is always the buyer (SNX-13, BUG-04)
-- -----------------------------------------------------------------------------
drop function if exists public.create_exchange(uuid, uuid, uuid, numeric, text, uuid);
drop function if exists public.create_exchange(uuid, uuid, uuid, uuid, numeric, text);

create function public.create_exchange(
  p_seller_id     uuid,
  p_selling_id    uuid,
  p_buying_id     uuid    default null,
  p_offer_amt     numeric default null,
  p_first_message text    default null
)
returns public.exchanges
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_buyer_id uuid := public.require_sonex_user_id();
  v_exchange public.exchanges;
  v_message  text := nullif(trim(p_first_message), '');
begin
  if v_message is not null and length(v_message) > 2000 then
    raise exception 'message is too long (2000 characters max)';
  end if;

  perform public.validate_exchange_terms(p_seller_id, v_buyer_id, p_selling_id, p_buying_id, p_offer_amt);

  insert into public.exchanges
    (seller_id, buyer_id, selling_id, buying_id, offer_amt, status, last_actor_id, updated_at, updated_by)
  values
    (p_seller_id, v_buyer_id, p_selling_id, p_buying_id, nullif(p_offer_amt, 0), 'offer', v_buyer_id, now(), v_buyer_id)
  returning * into v_exchange;

  -- BUG-04: the buyer sends these, the seller receives them.
  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_buyer_id, p_seller_id, v_exchange.id,
          'Offered ' || public.describe_exchange_terms(p_buying_id, p_offer_amt), true);

  if v_message is not null then
    insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
    values (v_buyer_id, p_seller_id, v_exchange.id, v_message, false);
  end if;

  return v_exchange;
end;
$$;

-- -----------------------------------------------------------------------------
-- submit_counter — replaces the full set of terms (SNX-10)
-- -----------------------------------------------------------------------------
drop function if exists public.submit_counter(uuid, uuid, uuid, uuid, numeric);

create function public.submit_counter(
  p_exchange_id uuid,
  p_selling_id  uuid,
  p_buying_id   uuid    default null,
  p_offer_amt   numeric default null
)
returns public.exchanges
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid := public.require_sonex_user_id();
  v_exchange public.exchanges;
begin
  select * into v_exchange from public.exchanges where id = p_exchange_id for update;
  if v_exchange.id is null or v_actor_id not in (v_exchange.seller_id, v_exchange.buyer_id) then
    raise exception 'exchange not found';
  end if;
  if v_exchange.status not in ('offer', 'counter') then
    raise exception 'this exchange can no longer be countered';
  end if;
  if v_exchange.last_actor_id = v_actor_id then
    raise exception 'it is not your turn';
  end if;
  if v_exchange.selling_id is not distinct from p_selling_id
     and v_exchange.buying_id is not distinct from p_buying_id
     and coalesce(v_exchange.offer_amt, 0) = coalesce(p_offer_amt, 0) then
    raise exception 'a counter must change at least one term';
  end if;

  perform public.validate_exchange_terms(
    v_exchange.seller_id, v_exchange.buyer_id, p_selling_id, p_buying_id, p_offer_amt);

  update public.exchanges
     set selling_id    = p_selling_id,
         buying_id     = p_buying_id,
         offer_amt     = nullif(p_offer_amt, 0),
         status        = 'counter',
         last_actor_id = v_actor_id,
         updated_at    = now(),
         updated_by    = v_actor_id
   where id = p_exchange_id
  returning * into v_exchange;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_actor_id,
          case when v_actor_id = v_exchange.seller_id then v_exchange.buyer_id else v_exchange.seller_id end,
          p_exchange_id,
          'Countered — record for ' || public.describe_exchange_terms(p_buying_id, p_offer_amt),
          true);

  return v_exchange;
end;
$$;

-- -----------------------------------------------------------------------------
-- respond_to_exchange — accept / reject / confirm
-- -----------------------------------------------------------------------------
drop function if exists public.respond_to_exchange(uuid, uuid, text);

create function public.respond_to_exchange(p_exchange_id uuid, p_action text)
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
        v_exchange.selling_id, v_exchange.buying_id, v_exchange.offer_amt);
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

-- -----------------------------------------------------------------------------
-- complete_swap — ownership transfer + Unsorted crate (SNX-11)
-- -----------------------------------------------------------------------------
drop function if exists public.complete_swap(uuid, uuid);

-- Moves one record to a new owner: clears listing/private fields, removes it
-- from the old owner's crates and files it in the new owner's Unsorted crate.
create or replace function public.transfer_vinyl_entry(p_vinyl_id uuid, p_new_owner uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_unsorted uuid;
begin
  update public.vinyl_entries
     set owner_id      = p_new_owner,
         for_sale      = false,
         asking_price  = null,
         location_note = ''      -- the previous owner's shelf note is private
   where id = p_vinyl_id;

  delete from public.vinyl_crates where vinyl_id = p_vinyl_id;

  select id into v_unsorted
    from public.crates
   where owner_id = p_new_owner and name = 'Unsorted'
   order by created_at
   limit 1;

  if v_unsorted is null then
    insert into public.crates (name, owner_id, sort_order)
    values ('Unsorted', p_new_owner, 0)
    returning id into v_unsorted;
  end if;

  insert into public.vinyl_crates (vinyl_id, crate_id, added_at)
  values (p_vinyl_id, v_unsorted, now());
end;
$$;

revoke all on function public.transfer_vinyl_entry(uuid, uuid) from public, anon, authenticated;

create function public.complete_swap(p_exchange_id uuid)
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
    v_exchange.selling_id, v_exchange.buying_id, v_exchange.offer_amt);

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

-- -----------------------------------------------------------------------------
-- create_discover_post — author must be the caller (RSK-02)
-- -----------------------------------------------------------------------------
create or replace function public.create_discover_post(
  p_author_id   text,
  p_type        text,
  p_latitude    double precision,
  p_longitude   double precision,
  p_title       text  default null,
  p_description text  default null,
  p_address     text  default null,
  p_metadata    jsonb default null,
  p_expires_at  text  default null
)
returns table(id text, author_id text, type text, title text, description text, location jsonb,
              address text, metadata jsonb, active boolean, expires_at text, created_at text)
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_author  uuid := public.require_sonex_user_id();
  v_post_id text := gen_random_uuid()::text;
begin
  if p_author_id is distinct from v_author::text then
    raise exception 'author must be the calling user' using errcode = '42501';
  end if;

  insert into public.discover_posts
    (id, author_id, type, title, description, location, address, metadata, active, expires_at, created_at)
  values
    (v_post_id, v_author::text, p_type, p_title, p_description, ST_Point(p_longitude, p_latitude),
     p_address, p_metadata, true, p_expires_at::timestamptz, now());

  return query
  select dp.id, dp.author_id, dp.type, dp.title, dp.description,
         ST_AsGeoJSON(dp.location)::jsonb, dp.address, dp.metadata, dp.active,
         dp.expires_at::text, dp.created_at::text
    from public.discover_posts dp
   where dp.id = v_post_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- EXECUTE grants: signed-in users only
-- -----------------------------------------------------------------------------
revoke all on function public.create_exchange(uuid, uuid, uuid, numeric, text)   from public, anon;
revoke all on function public.submit_counter(uuid, uuid, uuid, numeric)          from public, anon;
revoke all on function public.respond_to_exchange(uuid, text)                    from public, anon;
revoke all on function public.complete_swap(uuid)                                from public, anon;
revoke all on function public.create_discover_post(text, text, double precision, double precision, text, text, text, jsonb, text) from public, anon;

grant execute on function public.create_exchange(uuid, uuid, uuid, numeric, text) to authenticated;
grant execute on function public.submit_counter(uuid, uuid, uuid, numeric)        to authenticated;
grant execute on function public.respond_to_exchange(uuid, text)                  to authenticated;
grant execute on function public.complete_swap(uuid)                              to authenticated;
grant execute on function public.create_discover_post(text, text, double precision, double precision, text, text, text, jsonb, text) to authenticated;

-- -----------------------------------------------------------------------------
-- RLS: exchanges — read as a participant (or a friend's completed swap);
--      every write goes through the SECURITY DEFINER functions above.
-- -----------------------------------------------------------------------------
drop policy if exists "exchanges: authenticated read"     on public.exchanges;
drop policy if exists "exchanges: delete as seller"       on public.exchanges;
drop policy if exists "exchanges: insert as seller"       on public.exchanges;
drop policy if exists "exchanges: update as participant"  on public.exchanges;
drop policy if exists "exchanges_insert"                  on public.exchanges;
drop policy if exists "exchanges_update"                  on public.exchanges;
drop policy if exists "exchanges_select"                  on public.exchanges;

create policy "exchanges: read as participant or friend of a completed swap"
  on public.exchanges for select to authenticated
  using (
    (select public.current_sonex_user_id()) in (seller_id, buyer_id)
    or (
      status = 'swapped'
      and exists (
        select 1 from public.friendships f
         where f.status in ('following', 'accepted')
           and (
             (f.requester_id = (select public.current_sonex_user_id()) and f.addressee_id in (seller_id, buyer_id))
             or (f.addressee_id = (select public.current_sonex_user_id()) and f.requester_id in (seller_id, buyer_id))
           )
      )
    )
  );

-- -----------------------------------------------------------------------------
-- RLS: messages — participants read; you can only send as yourself, to the
--      other party, and never as a system message.
-- -----------------------------------------------------------------------------
drop policy if exists "messages: insert own"                    on public.messages;
drop policy if exists "messages: read as exchange participant" on public.messages;
drop policy if exists "messages_insert"                         on public.messages;
drop policy if exists "messages_select"                         on public.messages;

create policy "messages: read as exchange participant"
  on public.messages for select to authenticated
  using (
    exists (select 1 from public.exchanges e
             where e.id = messages.exchange_id
               and (select public.current_sonex_user_id()) in (e.seller_id, e.buyer_id))
  );

create policy "messages: send as yourself to the other party"
  on public.messages for insert to authenticated
  with check (
    is_system = false
    and sender_id = (select public.current_sonex_user_id())
    and exists (select 1 from public.exchanges e
                 where e.id = messages.exchange_id
                   and e.status <> 'rejected'
                   and (   (e.seller_id = sender_id and e.buyer_id  = reciever_id)
                        or (e.buyer_id  = sender_id and e.seller_id = reciever_id)))
  );

alter table public.messages
  add constraint messages_body_length check (body is null or length(body) <= 2000);

-- -----------------------------------------------------------------------------
-- RLS: vinyl_entries — only the owner can update, and cannot hand the record
--      to someone else (ownership changes only through complete_swap).
-- -----------------------------------------------------------------------------
drop policy if exists "vinyl_entries: update own" on public.vinyl_entries;

create policy "vinyl_entries: update own"
  on public.vinyl_entries for update to authenticated
  using      (owner_id = (select public.current_sonex_user_id()))
  with check (owner_id = (select public.current_sonex_user_id()));

commit;
