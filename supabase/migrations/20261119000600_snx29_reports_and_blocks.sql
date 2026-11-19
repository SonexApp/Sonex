-- SNX-29 (WBS 1.6.4, REQ-26, CR-001, App Review 1.2): report and block.
--
-- reports: a user reports a Discover post, a profile or an exchange message.
--   Private: you can file and see only your own. The Sonex team works the
--   queue with the service role (moderation_queue view). Venue "permanently
--   closed" reports (SNX-62) are folded in as reason 'closed_permanently'.
-- blocks: either side of a block stops seeing the other's Discover posts and
--   can't follow, message or make offers to the other. Blocking also removes
--   follows both ways and closes open exchanges between the two.

-- 1. Reports ----------------------------------------------------------------
create table if not exists public.reports (
  id           uuid primary key default gen_random_uuid(),
  reporter_id  uuid not null references public.users(id) on delete cascade,
  target_type  text not null check (target_type in ('post', 'user', 'message')),
  target_id    uuid not null,
  reason       text not null check (reason in
                 ('spam', 'harassment', 'inappropriate', 'scam', 'other', 'closed_permanently')),
  details      text check (details is null or char_length(details) <= 500),
  status       text not null default 'open' check (status in ('open', 'reviewed', 'actioned', 'dismissed')),
  created_at   timestamptz not null default now(),
  reviewed_at  timestamptz,
  unique (reporter_id, target_type, target_id, reason)
);
create index if not exists reports_open_idx on public.reports (created_at) where status = 'open';
alter table public.reports enable row level security;

-- Can the current user see the thing they're reporting?
create or replace function public.can_report(p_target_type text, p_target_id uuid, p_reason text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case p_target_type
    when 'post' then exists (
      select 1 from public.discover_posts p where p.id = p_target_id
         and (p_reason <> 'closed_permanently'
              or p.type in ('record_store', 'listening_bar', 'dancing_bar')))
    when 'user' then p_reason <> 'closed_permanently'
      and p_target_id <> public.current_sonex_user_id()
      and exists (select 1 from public.users u where u.id = p_target_id)
    when 'message' then p_reason <> 'closed_permanently' and exists (
      select 1 from public.messages m join public.exchanges e on e.id = m.exchange_id
       where m.id = p_target_id
         and m.sender_id <> public.current_sonex_user_id()
         and public.current_sonex_user_id() in (e.seller_id, e.buyer_id))
    else false end;
$$;
revoke all on function public.can_report(text, uuid, text) from public, anon;
grant execute on function public.can_report(text, uuid, text) to authenticated;

create policy "reports: file your own"
  on public.reports for insert to authenticated
  with check (reporter_id = (select public.current_sonex_user_id())
              and status = 'open' and reviewed_at is null
              and public.can_report(target_type, target_id, reason));
create policy "reports: see your own"
  on public.reports for select to authenticated
  using (reporter_id = (select public.current_sonex_user_id()));
revoke all on public.reports from anon;
revoke update, delete on public.reports from authenticated;

-- Move the SNX-62 venue reports over.
insert into public.reports (reporter_id, target_type, target_id, reason, created_at)
select reporter_id, 'post', post_id, reason, created_at from public.discover_post_reports
on conflict do nothing;
drop table if exists public.discover_post_reports;

-- Moderator queue: open reports, oldest first, with what was reported.
-- Service role only (the Sonex team), not exposed to app users.
create or replace view public.moderation_queue
with (security_invoker = true)
as
select r.id, r.created_at, r.reason, r.details, r.target_type, r.target_id,
       ru.username as reporter,
       case r.target_type
         when 'post'    then (select coalesce(p.title, p.type) from public.discover_posts p where p.id = r.target_id)
         when 'user'    then (select u.username from public.users u where u.id = r.target_id)
         when 'message' then (select m.body from public.messages m where m.id = r.target_id)
       end as target_summary,
       now() - r.created_at as age
  from public.reports r
  join public.users ru on ru.id = r.reporter_id
 where r.status = 'open'
 order by r.created_at;
revoke all on public.moderation_queue from public, anon, authenticated;
grant select on public.moderation_queue to service_role;

-- 2. Blocks -----------------------------------------------------------------
create table if not exists public.blocks (
  blocker_id uuid not null references public.users(id) on delete cascade,
  blocked_id uuid not null references public.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index if not exists blocks_blocked_id_idx on public.blocks (blocked_id);
alter table public.blocks enable row level security;

create policy "blocks: see your own" on public.blocks for select to authenticated
  using (blocker_id = (select public.current_sonex_user_id()));
create policy "blocks: block as yourself" on public.blocks for insert to authenticated
  with check (blocker_id = (select public.current_sonex_user_id()));
create policy "blocks: unblock your own" on public.blocks for delete to authenticated
  using (blocker_id = (select public.current_sonex_user_id()));
revoke all on public.blocks from anon;

-- True when either user has blocked the other. Definer so it can see the
-- other side's block row, which RLS hides from you.
create or replace function public.is_blocked_between(p_a uuid, p_b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.blocks
                  where (blocker_id = p_a and blocked_id = p_b)
                     or (blocker_id = p_b and blocked_id = p_a));
$$;
revoke all on function public.is_blocked_between(uuid, uuid) from public, anon;
grant execute on function public.is_blocked_between(uuid, uuid) to authenticated;

-- Users who blocked me or whom I blocked (hide their content in the app).
create or replace function public.my_hidden_user_ids()
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select case when blocker_id = public.current_sonex_user_id() then blocked_id else blocker_id end
    from public.blocks
   where public.current_sonex_user_id() in (blocker_id, blocked_id);
$$;
revoke all on function public.my_hidden_user_ids() from public, anon;
grant execute on function public.my_hidden_user_ids() to authenticated;

-- On block: drop follows both ways, close open exchanges between the two.
create or replace function public.blocks_after_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.friendships
   where (requester_id = new.blocker_id and addressee_id = new.blocked_id)
      or (requester_id = new.blocked_id and addressee_id = new.blocker_id);

  update public.exchanges
     set status = 'cancelled', last_actor_id = new.blocker_id,
         updated_at = now(), updated_by = new.blocker_id
   where status in ('offer', 'counter', 'accepted')
     and ((seller_id = new.blocker_id and buyer_id = new.blocked_id)
       or (seller_id = new.blocked_id and buyer_id = new.blocker_id));
  return new;
end;
$$;
revoke all on function public.blocks_after_insert() from public, anon, authenticated;
drop trigger if exists blocks_after_insert on public.blocks;
create trigger blocks_after_insert after insert on public.blocks
  for each row execute function public.blocks_after_insert();

-- 3. Enforce blocks ---------------------------------------------------------
-- Discover: hide posts by anyone on either side of a block.
drop policy if exists "discover_posts: authenticated read" on public.discover_posts;
create policy "discover_posts: authenticated read"
  on public.discover_posts for select to authenticated
  using (author_id is null
         or not public.is_blocked_between((select public.current_sonex_user_id()), author_id));

-- Follows
drop policy if exists "friendships: follow as yourself" on public.friendships;
create policy "friendships: follow as yourself"
  on public.friendships for insert to authenticated
  with check (requester_id = (select public.current_sonex_user_id())
              and requester_id <> addressee_id
              and status = 'following'
              and not public.is_blocked_between(requester_id, addressee_id));

-- Messages
drop policy if exists "messages: send as yourself to the other party" on public.messages;
create policy "messages: send as yourself to the other party"
  on public.messages for insert to authenticated
  with check (
    is_system = false
    and sender_id = (select public.current_sonex_user_id())
    and not public.is_blocked_between(sender_id, reciever_id)
    and exists (select 1 from public.exchanges e
                 where e.id = messages.exchange_id
                   and e.status not in ('rejected', 'cancelled')
                   and ((e.seller_id = messages.sender_id and e.buyer_id = messages.reciever_id)
                     or (e.buyer_id = messages.sender_id and e.seller_id = messages.reciever_id))));

-- Offers and counters both go through validate_exchange_terms.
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
  if not exists (select 1 from public.vinyl_entries where id = p_selling_id and owner_id = p_seller_id) then
    raise exception 'the seller no longer owns that record'; end if;
  if p_buying_id is not null and not exists (
       select 1 from public.vinyl_entries where id = p_buying_id and owner_id = p_buyer_id) then
    raise exception 'the buyer no longer owns that record'; end if;
end;
$$;
