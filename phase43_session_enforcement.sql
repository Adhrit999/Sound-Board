-- One login at a time, enforced by the database. Already applied to the live database; do not rerun.
-- A session is refused only if it is OLDER than the one that last claimed the account,
-- so a fresh login can never be locked out.
-- UNDO: alter role authenticator reset pgrst.db_pre_request; notify pgrst, 'reload config';
--       drop policy one_login_add on storage.objects; drop policy one_login_del on storage.objects;
create or replace function public.session_ok() returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((
    select mine.created_at >= held.created_at
    from public.active_sessions a
    join auth.sessions held on held.id::text = a.session_id
    join auth.sessions mine on mine.id::text = auth.jwt()->>'session_id'
    where a.user_id = auth.uid()), true) $$;

create or replace function public.claim_session() returns void language sql security definer set search_path=public as $$
  insert into public.active_sessions select auth.uid(), auth.jwt()->>'session_id'
  where auth.uid() is not null and auth.jwt()->>'session_id' is not null and public.session_ok()
  on conflict (user_id) do update set session_id=excluded.session_id $$;

create or replace function public.session_current() returns boolean language sql stable security definer set search_path=public as $$
  select public.session_ok() $$;

create or replace function public.enforce_session() returns void language plpgsql security definer set search_path=public as $$
begin
  if coalesce(current_setting('request.path', true),'') in ('/rpc/session_current','/rpc/claim_session') then return; end if;
  if not public.session_ok() then
    raise sqlstate 'PT401' using message = 'Signed in on another device.';
  end if;
end $$;

grant execute on function public.session_ok(), public.enforce_session() to anon, authenticated, service_role;

create policy one_login_add on storage.objects as restrictive for insert to authenticated with check (public.session_ok());
create policy one_login_del on storage.objects as restrictive for delete to authenticated using (public.session_ok());

alter role authenticator set pgrst.db_pre_request = 'public.enforce_session';
notify pgrst, 'reload config';
