-- SNX-28 (WBS 1.12.5, REQ-27, CR-001): users accept the Terms of Service and
-- Privacy Policy. The server stamps the time; the client only says which
-- version it showed. When the documents change, bumping the version in the
-- app (LegalLinks.termsVersion) asks everyone to accept again.
alter table public.users
  add column if not exists terms_version     text,
  add column if not exists terms_accepted_at timestamptz;

create or replace function public.accept_terms(p_version text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid := public.require_sonex_user_id();
begin
  if p_version is null or p_version !~ '^\d{4}-\d{2}-\d{2}$' then
    raise exception 'invalid terms version';
  end if;
  update public.users
     set terms_version = p_version, terms_accepted_at = now()
   where id = v_id;
end;
$$;
revoke all on function public.accept_terms(text) from public, anon;
grant execute on function public.accept_terms(text) to authenticated;
-- Clients can't write these columns directly (BUG-03 column grants don't
-- include them), so the timestamp can't be backdated.
