-- Fix for 20261120000100: mark_exchange_read is SECURITY INVOKER, and
-- require_sonex_user_id() isn't executable by app users. Use
-- current_sonex_user_id(); the insert policy still requires it to be you and
-- one of your exchanges (a null id fails the NOT NULL user_id).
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
