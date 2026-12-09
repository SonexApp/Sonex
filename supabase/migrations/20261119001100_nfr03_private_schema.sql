-- NFR-03: 0 security-advisor WARNs before beta.
--
-- Advisor 0029 flags SECURITY DEFINER functions in the exposed `public`
-- schema. Each one is moved to a `private` schema that PostgREST doesn't
-- expose, and `public` keeps a thin SECURITY INVOKER wrapper with the same
-- signature, so the API and the app don't change. Policies and triggers
-- reference functions by OID, so they follow the move automatically.
--
-- Advisor 0014: pg_net is reinstalled in `extensions` (its functions live in
-- the `net` schema either way).

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated, service_role;

do $$
declare
  f record;
  v_args text; v_call text; v_ret text;
begin
  for f in
    select p.oid, p.proname, pg_get_function_identity_arguments(p.oid) as ident,
           pg_get_function_arguments(p.oid) as full_args,
           pg_get_function_result(p.oid) as result,
           p.provolatile, p.pronargs, p.proargnames
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.prosecdef and p.prokind = 'f'
       and has_function_privilege('authenticated', p.oid, 'execute')
       and pg_get_function_result(p.oid) <> 'trigger'
  loop
    execute format('alter function public.%I(%s) set schema private', f.proname, f.ident);

    v_call := (select string_agg(quote_ident(a), ', ' order by i)
                 from unnest(f.proargnames) with ordinality as t(a, i)
                where i <= f.pronargs);
    v_ret := 'select * from';

    execute format(
      'create function public.%I(%s) returns %s language sql %s security invoker set search_path = '''' as $w$ %s private.%I(%s) $w$',
      f.proname, f.full_args, f.result,
      case f.provolatile when 'i' then 'immutable' when 's' then 'stable' else 'volatile' end,
      v_ret, f.proname, coalesce(v_call, ''));

    execute format('revoke all on function public.%I(%s) from public, anon', f.proname, f.ident);
    execute format('grant execute on function public.%I(%s) to authenticated', f.proname, f.ident);
    execute format('revoke all on function private.%I(%s) from public, anon', f.proname, f.ident);
    execute format('grant execute on function private.%I(%s) to authenticated', f.proname, f.ident);
  end loop;
end $$;

-- pg_net out of public
drop extension if exists pg_net;
create extension pg_net schema extensions;
