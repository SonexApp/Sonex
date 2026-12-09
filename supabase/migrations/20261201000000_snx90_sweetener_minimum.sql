-- SNX-90 / PM-01 (owner, Nov 24): any cash part of an exchange is at least $2,
-- for a cash sale and for a sweetener on a record-for-record swap. A plain
-- swap still has no cash. Checked Dec 1: no exchange row (any status) has a
-- sweetener between $0.01 and $1.99, so the constraint applies cleanly.

create or replace function public.validate_exchange_terms(
  p_seller_id uuid, p_buyer_id uuid, p_selling_id uuid, p_buying_id uuid, p_offer_amt numeric)
 returns void
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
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
  if p_buying_id is not null and coalesce(p_offer_amt, 0) > 0 and p_offer_amt < 2 then
    raise exception 'a cash sweetener must be at least $2'; end if;
  if not exists (select 1 from public.vinyl_entries where id = p_selling_id and owner_id = p_seller_id) then
    raise exception 'the seller no longer owns that record'; end if;
  if p_buying_id is not null and not exists (
       select 1 from public.vinyl_entries where id = p_buying_id and owner_id = p_buyer_id) then
    raise exception 'the buyer no longer owns that record'; end if;
end;
$function$;
