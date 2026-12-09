-- Exchanges are no longer world-readable (r3_exchange_security), so profile
-- "swaps" counts come from this aggregate instead of reading other users' rows.
-- Only completed swaps count; declined or in-progress offers stay private.
create or replace function public.completed_swap_count(p_user_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer
    from public.exchanges
   where status = 'swapped'
     and p_user_id in (seller_id, buyer_id);
$$;

revoke all on function public.completed_swap_count(uuid) from public, anon;
grant execute on function public.completed_swap_count(uuid) to authenticated;
