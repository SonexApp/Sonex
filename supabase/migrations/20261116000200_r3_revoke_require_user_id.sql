-- require_sonex_user_id() is only called from inside SECURITY DEFINER functions;
-- clients have no reason to call it over /rpc.
revoke execute on function public.require_sonex_user_id() from authenticated;
