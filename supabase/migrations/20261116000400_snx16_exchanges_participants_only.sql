-- SNX-16: the Friends' Recent Swaps feed was removed from the Exchange tab,
-- so the only reason friends could read each other's completed swaps is gone.
-- Exchanges are now readable by their two participants only. Public swap
-- counts still come from completed_swap_count() (aggregate only).
drop policy if exists "exchanges: read as participant or friend of a completed swap" on public.exchanges;

create policy "exchanges: read as participant"
  on public.exchanges for select to authenticated
  using ((select public.current_sonex_user_id()) in (seller_id, buyer_id));
