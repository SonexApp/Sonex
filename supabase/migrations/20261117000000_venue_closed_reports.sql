-- SNX-62: let users report a permanent venue (record store, listening space,
-- dancing bar) as permanently closed. The Sonex team reviews reports; nothing
-- is hidden automatically, so a single bad report can't remove a business.
--
-- Reports are private: users can insert their own and see only their own
-- (so the app can show "Reported"); the team reads them with the service role.

create table public.discover_post_reports (
  id          uuid primary key default gen_random_uuid(),
  post_id     uuid not null references public.discover_posts(id) on delete cascade,
  reporter_id uuid not null references public.users(id) on delete cascade,
  reason      text not null check (reason in ('closed_permanently')),
  created_at  timestamptz not null default now(),
  unique (post_id, reporter_id, reason)
);

create index discover_post_reports_post_id_idx on public.discover_post_reports (post_id);

alter table public.discover_post_reports enable row level security;

create policy "post reports: file your own on a venue"
  on public.discover_post_reports for insert to authenticated
  with check (
    reporter_id = (select public.current_sonex_user_id())
    and exists (select 1 from public.discover_posts p
                 where p.id = post_id
                   and p.type in ('record_store', 'listening_bar', 'dancing_bar'))
  );

create policy "post reports: see your own"
  on public.discover_post_reports for select to authenticated
  using (reporter_id = (select public.current_sonex_user_id()));

revoke all on public.discover_post_reports from anon;
grant select, insert on public.discover_post_reports to authenticated;
