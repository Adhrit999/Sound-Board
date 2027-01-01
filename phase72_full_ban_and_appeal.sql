-- ALREADY APPLIED to the live database. Kept in the repo as a record; do not run again.
alter table public.banned_users add column appeal text, add column appealed_at timestamptz, add column unlisted uuid[] not null default '{}';
create function public.am_banned() returns boolean language sql stable security definer set search_path=public as $$
  select exists (select 1 from public.banned_users where user_id = auth.uid()) $$;
create or replace function public.enforce_session() returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare path text := coalesce(current_setting('request.path', true),'');
begin
  if path ~* '(spatial_ref_sys|st_estimatedextent)' then raise sqlstate 'PT403' using message = 'Not available.'; end if;
  if path in ('/rpc/session_current','/rpc/claim_session','/rpc/ban_status','/rpc/ban_appeal') then return; end if;
  if not public.session_ok() then raise sqlstate 'PT401' using message = 'Signed in on another device.'; end if;
  if public.am_banned() then raise sqlstate 'PT403' using message = 'Your account is suspended.'; end if;
end $$;
create policy banned_no_files on storage.objects as restrictive for all to authenticated using (not public.am_banned()) with check (not public.am_banned());
create function public.ban_status() returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('banned', public.am_banned(), 'appealed', exists(select 1 from public.banned_users where user_id = auth.uid() and appealed_at is not null)) $$;
create function public.ban_appeal(p_text text) returns void language plpgsql security definer set search_path=public as $$
begin
  if length(trim(coalesce(p_text,''))) < 10 then raise exception 'Write at least a sentence.'; end if;
  update public.banned_users set appeal = left(trim(p_text), 1000), appealed_at = now() where user_id = auth.uid() and appealed_at is null;
  if not found then raise exception 'You have already sent your appeal.'; end if;
  insert into public.notifications(user_id, title, body)
  select p.id, 'Ban appeal', coalesce((select email from public.profiles where id = auth.uid()),'A user') || ' · open Classic dashboard, then Users.'
  from public.profiles p where p.role = 'founder';
end $$;
create function public.ban_list() returns table (user_id uuid, appeal text) language sql stable security definer set search_path=public as $$
  select b.user_id, b.appeal from public.banned_users b where public.is_admin() $$;
create or replace function public.admin_set_ban(p_user uuid, p_banned boolean) returns void language plpgsql security definer set search_path=public as $$
declare b record; ids uuid[];
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  if not p_banned then
    update public.studios set status = 'published' where status = 'draft' and owner_id = p_user
      and id = any(coalesce((select unlisted from public.banned_users where user_id = p_user), '{}'));
    delete from public.banned_users where user_id = p_user; return;
  end if;
  if exists (select 1 from public.profiles where id = p_user and role = 'founder') then raise exception 'A founder cannot be banned.'; end if;
  insert into public.banned_users(user_id) values (p_user) on conflict do nothing;
  if not found then return; end if;
  select coalesce(array_agg(id), '{}') into ids from public.studios where owner_id = p_user and status = 'published';
  update public.banned_users set unlisted = ids where user_id = p_user;
  update public.studios set status = 'draft' where id = any(ids);
  delete from public.push_subscriptions where user_id = p_user;
  for b in select id from public.bookings where user_id = p_user and status in ('pending','confirmed')
      and (booking_date + time_slot::time) > (now() at time zone 'Asia/Kolkata') loop
    begin
      update public.bookings set status = 'cancelled' where id = b.id;
    exception when raise_exception then null;
    end;
  end loop;
end $$;
revoke all on function public.am_banned(), public.ban_status(), public.ban_appeal(text), public.ban_list() from public, anon;
grant execute on function public.am_banned(), public.ban_status(), public.ban_appeal(text), public.ban_list() to authenticated;
grant execute on function public.am_banned() to anon;
