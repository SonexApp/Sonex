-- Nov 20 owner visual-bug list: event start times, one push per new offer,
-- and unread exchange indicators (SNX-69).

-- 1. Event start time (also resolves BUG-23) --------------------------------
-- Events used expires_at as their *start*, so they left the map (and the
-- profile) the moment they began, and a collection sale's address was revealed
-- only as it disappeared. Now starts_at is the start and expires_at the end.
alter table public.discover_posts add column if not exists starts_at timestamptz;

-- Existing event posts: their expires_at was the start; give them 3 hours.
update public.discover_posts
   set starts_at  = expires_at,
       expires_at = expires_at + interval '3 hours'
 where type in ('record_swap', 'collection_sale', 'dj_set', 'event')
   and starts_at is null
   and expires_at is not null;

alter table public.discover_posts drop constraint if exists discover_posts_starts_before_end;
alter table public.discover_posts add constraint discover_posts_starts_before_end
  check (starts_at is null or expires_at is null or starts_at < expires_at);

-- A collection sale's exact address shows once it starts (was: once its
-- expires_at passed, which was also when it disappeared).
drop policy if exists "post locations: author, or once revealed" on public.discover_post_locations;
create policy "post locations: author, or once revealed"
  on public.discover_post_locations for select to authenticated
  using (exists (
    select 1 from public.discover_posts p
     where p.id = discover_post_locations.post_id
       and (p.author_id = (select public.current_sonex_user_id())
            or (p.type = 'collection_sale'
                and coalesce(p.starts_at, p.expires_at) is not null
                and coalesce(p.starts_at, p.expires_at) <= now()))));

-- 2. One notification for "new offer + first message" ----------------------
-- create_exchange inserts the "Offered …" system message and the buyer's first
-- message in one transaction (same created_at). The offer push now carries the
-- message text (send-push), so the second push is skipped.
create or replace function public.push_on_message()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not new.is_system and exists (
       select 1 from public.messages m
        where m.exchange_id = new.exchange_id
          and m.sender_id   = new.sender_id
          and m.is_system
          and m.created_at  = new.created_at
          and m.id <> new.id) then
    return new;
  end if;
  perform public.enqueue_push('message', new.id);
  return new;
end;
$$;

-- 3. Unread indicators (SNX-69) ----------------------------------------------
create table if not exists public.exchange_reads (
  user_id      uuid not null references public.users(id) on delete cascade,
  exchange_id  uuid not null references public.exchanges(id) on delete cascade,
  last_read_at timestamptz not null default now(),
  primary key (user_id, exchange_id)
);
create index if not exists exchange_reads_exchange_id_idx on public.exchange_reads (exchange_id);
alter table public.exchange_reads enable row level security;

drop policy if exists "exchange reads: own" on public.exchange_reads;
create policy "exchange reads: own"
  on public.exchange_reads for select to authenticated
  using (user_id = (select public.current_sonex_user_id()));

drop policy if exists "exchange reads: own, my exchanges" on public.exchange_reads;
create policy "exchange reads: own, my exchanges"
  on public.exchange_reads for insert to authenticated
  with check (user_id = (select public.current_sonex_user_id())
              and exists (select 1 from public.exchanges e
                           where e.id = exchange_id
                             and (select public.current_sonex_user_id()) in (e.seller_id, e.buyer_id)));

drop policy if exists "exchange reads: update own" on public.exchange_reads;
create policy "exchange reads: update own"
  on public.exchange_reads for update to authenticated
  using (user_id = (select public.current_sonex_user_id()))
  with check (user_id = (select public.current_sonex_user_id()));

-- Mark an exchange read now (opening it, or a message arriving while open).
create or replace function public.mark_exchange_read(p_exchange_id uuid)
returns void
language sql
security invoker
set search_path = ''
as $$
  insert into public.exchange_reads (user_id, exchange_id, last_read_at)
  values (public.current_sonex_user_id(), p_exchange_id, now())
  on conflict (user_id, exchange_id) do update set last_read_at = excluded.last_read_at;
$$;

-- Unread = messages from the other person (offer updates included, they're
-- system messages sent by the other party) since I last opened the exchange.
create or replace function public.my_unread_exchange_counts()
returns table (exchange_id uuid, unread integer)
language sql
stable
security invoker
set search_path = ''
as $$
  select m.exchange_id, count(*)::integer
    from public.messages m
    join public.exchanges e on e.id = m.exchange_id
    left join public.exchange_reads r
           on r.exchange_id = m.exchange_id and r.user_id = (select public.current_sonex_user_id())
   where (select public.current_sonex_user_id()) in (e.seller_id, e.buyer_id)
     and e.status in ('offer', 'counter', 'accepted')
     and m.sender_id <> (select public.current_sonex_user_id())
     and m.created_at > coalesce(r.last_read_at, '-infinity'::timestamptz)
   group by m.exchange_id;
$$;

revoke all on function public.mark_exchange_read(uuid) from public, anon;
revoke all on function public.my_unread_exchange_counts() from public, anon;
grant execute on function public.mark_exchange_read(uuid) to authenticated;
grant execute on function public.my_unread_exchange_counts() to authenticated;
grant select, insert, update on public.exchange_reads to authenticated;

-- Start everyone at "read" for exchanges that already exist, so the first
-- build with indicators doesn't light up every old thread.
insert into public.exchange_reads (user_id, exchange_id, last_read_at)
select u.user_id, e.id, now()
  from public.exchanges e
  cross join lateral (values (e.seller_id), (e.buyer_id)) as u(user_id)
 where u.user_id is not null
on conflict do nothing;
