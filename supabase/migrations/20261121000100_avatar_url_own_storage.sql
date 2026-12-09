-- SNX-71 (Nov 21): profile photos. users.avatar_url is client-writable, so
-- pin it to the owner's own Storage folder: nobody can point their avatar at
-- an outside URL that every viewer's phone would then load (tracking pixel).
alter table public.users
  add constraint users_avatar_url_own_storage check (
    avatar_url is null
    or avatar_url like 'https://bbjtznnxrreuzurgtuyz.supabase.co/storage/v1/object/public/album-covers/'
                       || user_id::text || '/avatar/%'
  );
