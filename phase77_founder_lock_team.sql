-- One locked founder, platform team roles with limits, founder's word is final. Applied live; do not rerun.

-- 1. Founder lock: one account, fixed. Nothing in the app, and no API key, can add, move or remove it.
create table public.founder_lock (singleton boolean primary key default true check (singleton), id uuid not null);
insert into public.founder_lock(id) select id from public.profiles where role = 'founder';
alter table public.founder_lock enable row level security;
revoke all on public.founder_lock from anon, authenticated, service_role;
create function public.guard_founder() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare f uuid := (select id from public.founder_lock);
begin
  if tg_op = 'DELETE' then
    if old.id = f then raise exception 'The founder account cannot be removed.'; end if;
    return old;
  end if;
  if new.role = 'founder' and new.id is distinct from f then raise exception 'There is only one founder.'; end if;
  if tg_op = 'UPDATE' then
    if old.id = f and (new.role is distinct from 'founder' or new.id <> f) then raise exception 'The founder account cannot be changed.'; end if;
  end if;
  return new;
end $$;
revoke all on function public.guard_founder() from public, anon, authenticated;
create trigger guard_founder before insert or update or delete on public.profiles for each row execute function public.guard_founder();
create unique index one_founder on public.profiles ((role)) where role = 'founder';

-- 2. Team. Only the founder writes it. The log cannot be edited or erased.
create table public.platform_team (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  role text not null check (role in ('cofounder','moderator','support')),
  added_at timestamptz not null default now());
create table public.team_log (
  id bigint generated always as identity primary key,
  actor uuid not null, actor_email text, action text not null, target text, created_at timestamptz not null default now());
create table public.founder_decisions (target uuid primary key, decided_at timestamptz not null default now());
alter table public.platform_team enable row level security;
alter table public.team_log enable row level security;
alter table public.founder_decisions enable row level security;
revoke all on public.platform_team, public.team_log, public.founder_decisions from anon, authenticated, service_role;
create function public.team_log_frozen() returns trigger language plpgsql set search_path = public, pg_temp as $$
begin raise exception 'The team log cannot be changed.'; end $$;
create trigger team_log_frozen before update or delete on public.team_log for each row execute function public.team_log_frozen();

-- 3. Anything the founder does to a person or studio is off limits to the team for 30 days.
create function public.note_founder_decision() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare t uuid;
begin
  if coalesce(current_setting('app.team', true), '') = '1' or auth.uid() is distinct from (select id from public.founder_lock) then return null; end if;
  if tg_table_name = 'banned_users' then
    if tg_op = 'DELETE' then t := old.user_id; else t := new.user_id; end if;
  else
    if new.paused is distinct from old.paused or new.verified is distinct from old.verified then t := new.id; end if;
  end if;
  if t is not null then
    insert into public.founder_decisions(target) values (t) on conflict (target) do update set decided_at = now();
  end if;
  return null;
end $$;
revoke all on function public.note_founder_decision() from public, anon, authenticated;
create trigger note_founder_decision after insert or delete on public.banned_users for each row execute function public.note_founder_decision();
create trigger note_founder_decision after update on public.studios for each row execute function public.note_founder_decision();

create function public.my_platform_role() returns text language sql stable security definer set search_path = public, pg_temp as $$
  select role from public.platform_team where user_id = auth.uid() and not public.am_banned() $$;

create function public.team_set(p_email text, p_role text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  select id into u from public.profiles where lower(email) = lower(trim(p_email));
  if u is null then raise exception 'Ask them to sign in to Sound Board once, then add them.'; end if;
  if u = auth.uid() then raise exception 'You are the founder already.'; end if;
  if p_role is null then delete from public.platform_team where user_id = u;
  else insert into public.platform_team(user_id, role) values (u, p_role) on conflict (user_id) do update set role = excluded.role; end if;
  insert into public.team_log(actor, actor_email, action, target)
    values (auth.uid(), (select email from public.profiles where id = auth.uid()), coalesce('Gave role: ' || p_role, 'Removed from team'), lower(trim(p_email)));
  insert into public.notifications(user_id, title, body)
    values (u, case when p_role is null then 'You were removed from the Sound Board team' else 'You joined the Sound Board team' end, coalesce(p_role, ''));
end $$;

create function public.team_list() returns table (email text, role text) language sql stable security definer set search_path = public, pg_temp as $$
  select p.email, t.role from public.platform_team t join public.profiles p on p.id = t.user_id where public.is_admin() order by t.added_at $$;
create function public.team_history() returns table (created_at timestamptz, actor_email text, action text, target text) language sql stable security definer set search_path = public, pg_temp as $$
  select created_at, actor_email, action, target from public.team_log where public.is_admin() order by id desc limit 100 $$;

-- What each role may see. Nothing here returns money, private chats or booking details.
create function public.team_view(p_section text, p_query text default '') returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r text := public.my_platform_role(); q text := trim(coalesce(p_query, ''));
begin
  if r is null then raise exception 'Not on the team.'; end if;
  if p_section = 'support' then
    return coalesce((select jsonb_agg(x) from (select f.id, p.email, f.message, f.reply, f.resolved, f.created_at from public.feedback f join public.profiles p on p.id = f.user_id
      where f.message not like 'REVIEW REPORT %' order by f.resolved, f.created_at desc limit 100) x), '[]');
  elsif p_section = 'users' and r in ('cofounder','moderator') then
    if length(q) < 3 then return '[]'; end if;
    return coalesce((select jsonb_agg(x) from (select p.id, p.email, p.role, exists(select 1 from public.banned_users b where b.user_id = p.id) as banned from public.profiles p
      where (strpos(lower(p.email), lower(q)) > 0 or strpos(lower(coalesce(p.full_name, '')), lower(q)) > 0) and p.role <> 'founder' limit 20) x), '[]');
  elsif p_section = 'studios' and r = 'cofounder' then
    return coalesce((select jsonb_agg(x) from (select id, title, status, verified, paused from public.studios order by title) x), '[]');
  elsif p_section = 'applications' and r = 'cofounder' then
    return coalesce((select jsonb_agg(x) from (select id, studio_name, area, phone, status from public.studio_applications order by created_at desc limit 100) x), '[]');
  end if;
  raise exception 'Your role does not include that.';
end $$;

-- Every team action goes through here: permission, limits, founder's word, one at a time, logged.
create function public.team_act(p_action text, p_target uuid, p_text text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare me uuid := auth.uid(); r text := public.my_platform_role(); f uuid := (select id from public.founder_lock);
  claims text := current_setting('request.jwt.claims', true); mail text; label text; u public.profiles; s public.studios; fb public.feedback;
begin
  if r is null then raise exception 'Not on the team.'; end if;
  if p_action is null or p_target is null or not (p_action in ('reply','resolve') or (p_action in ('ban','unban') and r in ('cofounder','moderator'))
      or (p_action in ('pause','resume','verify','unverify','approve','reject') and r = 'cofounder')) then
    raise exception 'Your role does not include that.';
  end if;
  perform pg_advisory_xact_lock(hashtext(p_target::text));
  if exists (select 1 from public.founder_decisions where target = p_target and decided_at > now() - interval '30 days') then
    raise exception 'The founder has already decided on this. Only the founder can change it.';
  end if;
  perform pg_advisory_xact_lock(hashtext('team' || me::text));
  if (select count(*) from public.team_log where actor = me and created_at > now() - interval '24 hours' and action in ('ban','pause','unverify','reject')) >= 5
      and p_action in ('ban','pause','unverify','reject') then
    raise exception 'Daily limit reached. Ask the founder.';
  end if;
  select email into mail from public.profiles where id = me;

  if p_action in ('ban','unban') then
    select * into u from public.profiles where id = p_target;
    if not found or p_target = me or p_target = f or exists (select 1 from public.platform_team where user_id = p_target) then raise exception 'That account is off limits.'; end if;
    if r = 'moderator' and u.role <> 'user' then raise exception 'Moderators cannot ban studio owners.'; end if;
    if (p_action = 'ban') = exists (select 1 from public.banned_users where user_id = p_target) then raise exception 'Someone already did that.'; end if;
    label := u.email;
  elsif p_action in ('pause','resume','verify','unverify') then
    select * into s from public.studios where id = p_target for update;
    if not found then raise exception 'Studio not found.'; end if;
    if s.owner_id = me then raise exception 'You cannot do this to your own studio.'; end if;
    if (p_action = 'pause' and s.paused) or (p_action = 'resume' and not s.paused) or (p_action = 'verify' and s.verified) or (p_action = 'unverify' and not s.verified) then
      raise exception 'Someone already did that.';
    end if;
    label := s.title;
  elsif p_action in ('approve','reject') then
    select studio_name into label from public.studio_applications where id = p_target and status = 'new' and user_id <> me for update;
    if not found then raise exception 'Already handled.'; end if;
  else
    select * into fb from public.feedback where id = p_target for update;
    if not found or fb.message like 'REVIEW REPORT %' then raise exception 'Message not found.'; end if;
    if fb.resolved or (p_action = 'reply' and fb.reply is not null) then raise exception 'Already answered.'; end if;
    label := left(fb.message, 60);
  end if;

  -- Run the existing founder routine for this one checked action, then hand the identity back.
  perform set_config('app.team', '1', true);
  perform set_config('request.jwt.claims', json_build_object('sub', f, 'role', 'authenticated')::text, true);
  if p_action in ('ban','unban') then perform public.admin_set_ban(p_target, p_action = 'ban');
  elsif p_action in ('pause','resume') then perform public.admin_set_studio_paused(p_target, p_action = 'pause');
  elsif p_action in ('verify','unverify') then perform public.admin_set_studio_verified(p_target, p_action = 'verify');
  elsif p_action = 'approve' then perform public.admin_approve_application(p_target);
  elsif p_action = 'reject' then update public.studio_applications set status = 'rejected' where id = p_target;
  else perform public.support_answer(p_target, p_text, p_action = 'resolve'); end if;
  perform set_config('request.jwt.claims', claims, true);
  perform set_config('app.team', '', true);

  insert into public.team_log(actor, actor_email, action, target) values (me, mail, p_action, label);
  if p_action not in ('reply','resolve') then
    insert into public.notifications(user_id, title, body) values (f, 'Team action', mail || ': ' || p_action || ' ' || label);
  end if;
end $$;

create or replace function public.admin_update_user_role(p_user_id uuid, p_new_role text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_email text;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  if p_new_role not in ('user','studio_owner') then raise exception 'That role cannot be given.'; end if;
  if p_new_role = 'studio_owner' then
    select email into v_email from public.profiles where id = p_user_id;
    if v_email is null or not exists (select 1 from public.studio_owner_whitelist where email = lower(v_email)) then
      raise exception 'This user is not on the Studio Owner whitelist yet. Add their email to the whitelist first.';
    end if;
  end if;
  update public.profiles set role = p_new_role where id = p_user_id;
end $$;

revoke all on function public.my_platform_role(), public.team_set(text,text), public.team_list(), public.team_history(), public.team_view(text,text), public.team_act(text,uuid,text) from public, anon;
grant execute on function public.my_platform_role(), public.team_set(text,text), public.team_list(), public.team_history(), public.team_view(text,text), public.team_act(text,uuid,text) to authenticated;
revoke all on function public.team_log_frozen() from public, anon, authenticated;
