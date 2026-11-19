-- SNX-25 (WBS 1.8.1, REQ-16): push notifications for messages, offer changes
-- and RSVPs.
--
-- Flow: a trigger on messages / event_rsvps calls the send-push Edge Function
-- through pg_net with only {kind, id}. The function loads the row with the
-- service role, works out the recipient, skips blocked pairs, and sends to
-- that user's APNs tokens. Offer changes are covered by messages: every
-- offer / counter / accept / decline / complete writes a system message.
--
-- The webhook secret is generated inside Vault and never leaves the database;
-- the function reads it back through push_webhook_secret() (service role only).

create extension if not exists pg_net;

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'push_webhook_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'),
                                'push_webhook_secret',
                                'Shared secret between push triggers and the send-push Edge Function');
  end if;
end $$;

create or replace function public.push_webhook_secret()
returns text
language sql
stable
security definer
set search_path = ''
as $$ select decrypted_secret from vault.decrypted_secrets where name = 'push_webhook_secret' limit 1; $$;
revoke all on function public.push_webhook_secret() from public, anon, authenticated;
grant execute on function public.push_webhook_secret() to service_role;

create or replace function public.enqueue_push(p_kind text, p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform net.http_post(
    url     := 'https://bbjtznnxrreuzurgtuyz.supabase.co/functions/v1/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-push-secret', public.push_webhook_secret()),
    body    := jsonb_build_object('kind', p_kind, 'id', p_id),
    timeout_milliseconds := 5000);
exception when others then
  -- A push failure must never roll back the message or RSVP itself.
  raise warning 'enqueue_push failed: %', sqlerrm;
end;
$$;
revoke all on function public.enqueue_push(text, uuid) from public, anon, authenticated;

create or replace function public.push_on_message()
returns trigger language plpgsql security definer set search_path = ''
as $$ begin perform public.enqueue_push('message', new.id); return new; end; $$;
revoke all on function public.push_on_message() from public, anon, authenticated;

create or replace function public.push_on_rsvp()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.status in ('going', 'interested') then
    perform public.enqueue_push('rsvp', new.id);
  end if;
  return new;
end; $$;
revoke all on function public.push_on_rsvp() from public, anon, authenticated;

drop trigger if exists messages_push on public.messages;
create trigger messages_push after insert on public.messages
  for each row execute function public.push_on_message();

drop trigger if exists event_rsvps_push on public.event_rsvps;
create trigger event_rsvps_push after insert on public.event_rsvps
  for each row execute function public.push_on_rsvp();

-- Token registration. A device token belongs to whoever is signed in on that
-- phone now, so registering moves it from a previous account (which a plain
-- upsert can't do under RLS).
create or replace function public.register_device_token(p_token text, p_environment text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid := public.require_sonex_user_id();
begin
  if p_token !~ '^[0-9a-f]{64,200}$' then raise exception 'invalid device token'; end if;
  if p_environment not in ('production', 'sandbox') then raise exception 'invalid environment'; end if;
  insert into public.device_tokens (user_id, apns_token, environment, last_seen_at)
  values (v_id, p_token, p_environment, now())
  on conflict (apns_token) do update
    set user_id = excluded.user_id, environment = excluded.environment, last_seen_at = now();
end;
$$;
revoke all on function public.register_device_token(text, text) from public, anon;
grant execute on function public.register_device_token(text, text) to authenticated;
