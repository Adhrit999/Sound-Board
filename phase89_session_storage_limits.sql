-- Phase 89. APPLIED live as migration phase89_session_storage_limits; do not rerun.
-- Revoked logins fail session_ok; old logins cannot read report proofs; atomic AI check limit.
create or replace function public.session_ok() returns boolean language sql stable security definer set search_path=public as $f$
  select case when auth.uid() is null or auth.jwt()->>'session_id' is null then true
   when not exists(select 1 from auth.sessions where id::text=auth.jwt()->>'session_id') then false
   else coalesce((select mine.created_at >= held.created_at from public.active_sessions a join auth.sessions held on held.id::text=a.session_id join auth.sessions mine on mine.id::text=auth.jwt()->>'session_id' where a.user_id=auth.uid()), true) end $f$;
create policy one_login_read on storage.objects as restrictive for select to authenticated using (bucket_id <> 'report-proof' or public.session_ok());
create table public.ai_uses(user_id uuid not null, created_at timestamptz not null default now());
alter table public.ai_uses enable row level security;
revoke all on public.ai_uses from anon, authenticated;
create function public.ai_take(p_user uuid) returns boolean language plpgsql security definer set search_path=public as $f$ begin
  perform pg_advisory_xact_lock(hashtext('ai_take'));
  delete from ai_uses where created_at < now() - interval '1 day';
  if (select count(*) from ai_uses where user_id=p_user) >= 60 or (select count(*) from ai_uses) >= 1000 then return false; end if;
  insert into ai_uses(user_id) values (p_user);
  return true; end $f$;
revoke execute on function public.ai_take(uuid) from public, anon, authenticated;
grant execute on function public.ai_take(uuid) to service_role;
