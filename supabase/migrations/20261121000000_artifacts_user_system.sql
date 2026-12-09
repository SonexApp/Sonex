-- Nov 21: User + System Artifacts on a record (owner request).
--   * User artifacts: a note with an optional photo, added by the record's
--     current owner. Only the author can delete one, and only while they still
--     own the record (it stays with the record after a sale).
--   * System artifacts: written by complete_swap for each record that changes
--     hands (seller, buyer, date, cash amount). Nobody can delete them.
--   * Read: the record's current owner only (past sale prices and notes are
--     not shown to other users; revisit if provenance becomes public).

alter table public.artifacts
  alter column title drop not null,
  add column if not exists kind text not null default 'user'
    check (kind in ('user', 'system')),
  add column if not exists author_id uuid references public.users(id) on delete set null,
  add column if not exists metadata jsonb not null default '{}'::jsonb;

alter table public.artifacts
  add constraint artifacts_user_body check (
    kind = 'system' or (coalesce(length(trim(body)), 0) between 1 and 1000) or image_url is not null
  );

create index if not exists artifacts_vinyl_created_idx on public.artifacts (vinyl_entry_id, created_at);
create index if not exists artifacts_author_idx on public.artifacts (author_id);

drop policy if exists "artifacts: owner all" on public.artifacts;

create policy "artifacts: owner read" on public.artifacts
  for select to authenticated
  using (exists (select 1 from public.vinyl_entries v
                 where v.id = artifacts.vinyl_entry_id
                   and v.owner_id = (select private.current_sonex_user_id())));

create policy "artifacts: owner adds own" on public.artifacts
  for insert to authenticated
  with check (
    kind = 'user'
    and author_id = (select private.current_sonex_user_id())
    and metadata = '{}'::jsonb
    -- Photos must live in the uploader's own Storage folder (no outside URLs).
    and (image_url is null or image_url like
         'https://bbjtznnxrreuzurgtuyz.supabase.co/storage/v1/object/public/album-covers/'
         || (select auth.uid())::text || '/artifacts/%')
    and exists (select 1 from public.vinyl_entries v
                where v.id = artifacts.vinyl_entry_id
                  and v.owner_id = (select private.current_sonex_user_id())));

create policy "artifacts: author deletes own while owner" on public.artifacts
  for delete to authenticated
  using (
    kind = 'user'
    and author_id = (select private.current_sonex_user_id())
    and exists (select 1 from public.vinyl_entries v
                where v.id = artifacts.vinyl_entry_id
                  and v.owner_id = (select private.current_sonex_user_id())));

-- No update policy: artifacts are append-only history.
revoke update on public.artifacts from anon, authenticated;

-- System artifact helper (not callable by clients).
create or replace function private.add_sale_artifact(
  p_vinyl_id uuid, p_exchange public.exchanges, p_from uuid, p_to uuid, p_cash numeric
) returns void
language sql
security definer
set search_path to ''
as $$
  insert into public.artifacts (vinyl_entry_id, kind, title, body, metadata)
  select p_vinyl_id, 'system', 'Exchanged',
         '@' || f.username || ' → @' || t.username
           || case when coalesce(p_cash, 0) > 0
                   then ' · $' || to_char(p_cash, 'FM999999990.00') else '' end,
         jsonb_build_object(
           'exchange_id', p_exchange.id,
           'from_user', f.username,
           'to_user', t.username,
           'cash_amount', coalesce(p_cash, 0),
           'exchange_kind', p_exchange.exchange_kind)
    from public.users f, public.users t
   where f.id = p_from and t.id = p_to;
$$;
revoke all on function private.add_sale_artifact(uuid, public.exchanges, uuid, uuid, numeric) from public, anon, authenticated;

create or replace function private.complete_swap(p_exchange_id uuid)
 returns exchanges
 language plpgsql
 security definer
 set search_path to ''
as $function$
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
  if v_actor_id <> v_exchange.buyer_id then
    raise exception 'only the buyer can complete this exchange';
  end if;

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

  -- System artifacts (Nov 21): one per record that changed hands. The cash
  -- (sale price or sweetener) is paid for the seller's record.
  perform private.add_sale_artifact(v_exchange.selling_id, v_exchange,
    v_exchange.seller_id, v_exchange.buyer_id, v_exchange.final_cash_amount);
  if v_exchange.buying_id is not null then
    perform private.add_sale_artifact(v_exchange.buying_id, v_exchange,
      v_exchange.buyer_id, v_exchange.seller_id, 0);
  end if;

  insert into public.messages (sender_id, reciever_id, exchange_id, body, is_system)
  values (v_actor_id,
          case when v_actor_id = v_exchange.seller_id then v_exchange.buyer_id else v_exchange.seller_id end,
          p_exchange_id, 'Exchange complete — records moved to each owner''s Unsorted crate', true);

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
$function$;
