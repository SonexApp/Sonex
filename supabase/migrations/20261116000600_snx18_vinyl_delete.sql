-- SNX-18 / BUG-14: deleting an album didn't remove it from its crate.
--
-- Cause: the delete policy compared auth.uid() (the auth id) with owner_id
-- (a users.id), so it never matched. Postgres deleted 0 rows without an error
-- and the app treated that as success.
--
-- Once deletes work, other tables' foreign keys would block them, so each
-- reference now has an explicit rule:
--   vinyl_crates   → CASCADE   (already)
--   artifacts      → CASCADE   (they belong to the record)
--   discover_posts → SET NULL  (the post stays, without the record link)
--   exchanges      → SET NULL  for history; a record in an *active* exchange
--                    can't be deleted at all (trigger below).

-- 1. Owner-only delete
drop policy if exists "Enable delete for users based on user_id" on public.vinyl_entries;
create policy "vinyl_entries: delete own"
  on public.vinyl_entries for delete to authenticated
  using (owner_id = (select public.current_sonex_user_id()));

-- Same bug class: this policy wasn't tied to the row, so anyone could remove
-- anyone's crate links. Only the crate's owner may now.
drop policy if exists "vinyl_crates: delete from own crate" on public.vinyl_crates;
create policy "vinyl_crates: delete from own crate"
  on public.vinyl_crates for delete to authenticated
  using (exists (select 1 from public.crates c
                  where c.id = vinyl_crates.crate_id
                    and c.owner_id = (select public.current_sonex_user_id())));

-- 2. Foreign keys
alter table public.artifacts drop constraint artifacts_vinyl_entry_id_fkey,
  add constraint artifacts_vinyl_entry_id_fkey foreign key (vinyl_entry_id)
  references public.vinyl_entries(id) on delete cascade;

alter table public.discover_posts drop constraint discover_posts_record_id_fkey,
  add constraint discover_posts_record_id_fkey foreign key (record_id)
  references public.vinyl_entries(id) on delete set null;

alter table public.exchanges drop constraint exchanges_selling_id_fkey,
  add constraint exchanges_selling_id_fkey foreign key (selling_id)
  references public.vinyl_entries(id) on delete set null;

alter table public.exchanges drop constraint exchanges_buying_id_fkey,
  add constraint exchanges_buying_id_fkey foreign key (buying_id)
  references public.vinyl_entries(id) on delete set null;

-- History rows may lose both records (e.g. a cash sale whose record was later
-- deleted), so "distinct" only applies while both are present.
alter table public.exchanges drop constraint exchanges_selling_buying_distinct,
  add constraint exchanges_selling_buying_distinct
  check (selling_id is null or buying_id is null or selling_id <> buying_id);

-- 3. Never delete a record that's part of an active exchange
create or replace function public.prevent_delete_of_record_in_active_exchange()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if exists (select 1 from public.exchanges e
              where e.status not in ('swapped', 'rejected')
                and old.id in (e.selling_id, e.buying_id)) then
    raise exception 'This record is part of an active exchange. Decline or finish the exchange first.'
      using errcode = 'P0001';
  end if;
  return old;
end;
$$;

drop trigger if exists vinyl_entries_block_delete_in_active_exchange on public.vinyl_entries;
create trigger vinyl_entries_block_delete_in_active_exchange
  before delete on public.vinyl_entries
  for each row execute function public.prevent_delete_of_record_in_active_exchange();
