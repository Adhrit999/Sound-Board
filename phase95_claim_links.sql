-- Phase 95: studio claim links. Already applied live, do not rerun.
create table public.studio_claims (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references public.studios(id) on delete cascade,
  token text not null unique default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  for_user uuid references auth.users(id) on delete cascade, -- set when approval reserves it for the applicant
  expires_at timestamptz not null default now() + interval '7 days',
  used_at timestamptz,
  used_by uuid references auth.users(id) on delete set null,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index studio_claims_one_open on public.studio_claims(studio_id) where used_at is null and revoked_at is null;
alter table public.studio_claims enable row level security; -- no policies: functions only
revoke all on public.studio_claims from anon, authenticated;

-- Founder: make a fresh link. A reservation carries over unless it was revoked.
create function public.admin_create_claim_link(p_studio uuid) returns text
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare v_for uuid; v_token text;
begin
  if not coalesce(public.is_admin(), false) or not public.session_ok() then raise exception 'Founder only.'; end if;
  perform 1 from public.studios where id = p_studio and owner_id is null for update;
  if not found then raise exception 'This studio already has an owner.'; end if;
  update public.studio_claims set revoked_at = now()
    where studio_id = p_studio and used_at is null and revoked_at is null returning for_user into v_for;
  insert into public.studio_claims(studio_id, for_user) values (p_studio, v_for) returning token into v_token;
  return v_token;
end $$;

create function public.admin_revoke_claim_link(p_studio uuid) returns void
language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  if not coalesce(public.is_admin(), false) or not public.session_ok() then raise exception 'Founder only.'; end if;
  update public.studio_claims set revoked_at = now() where studio_id = p_studio and used_at is null and revoked_at is null;
end $$;

create function public.admin_claim_links() returns table(studio_id uuid, token text, reserved_for text, expires_at timestamptz)
language sql stable security definer set search_path to 'public','pg_temp' as $$
  select c.studio_id, c.token, p.email, c.expires_at from public.studio_claims c
  left join public.profiles p on p.id = c.for_user
  where public.is_admin() and public.session_ok() and c.used_at is null and c.revoked_at is null and c.expires_at > now();
$$;

-- What the link holder sees, signed in or not.
create function public.claim_studio_preview(p_token text) returns json
language plpgsql stable security definer set search_path to 'public','pg_temp' as $$
declare c public.studio_claims; s public.studios; v_state text;
begin
  select * into c from public.studio_claims where token = p_token;
  if not found then return json_build_object('state','invalid'); end if;
  select * into s from public.studios where id = c.studio_id;
  v_state := case when c.used_at is not null then 'used' when c.revoked_at is not null then 'revoked'
    when c.expires_at <= now() then 'expired' when s.owner_id is not null then 'owned'
    when auth.uid() is not null and c.for_user is not null and c.for_user <> auth.uid() then 'not_yours'
    else 'ok' end;
  return json_build_object('state', v_state, 'studio_id', s.id, 'title', s.title, 'address', s.address,
    'mine', coalesce(s.owner_id = auth.uid(), false));
end $$;

-- Approved applications waiting for the signed-in applicant.
create function public.my_studio_claims() returns table(token text, title text, address text)
language sql stable security definer set search_path to 'public','pg_temp' as $$
  select c.token, s.title, s.address from public.studio_claims c join public.studios s on s.id = c.studio_id
  where c.for_user = auth.uid() and public.session_ok() and c.used_at is null and c.revoked_at is null
    and c.expires_at > now() and s.owner_id is null order by c.created_at;
$$;

create function public.claim_studio_invite(p_token text) returns uuid
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare c public.studio_claims; s public.studios; v_uid uuid := auth.uid(); v_email text; v_role text;
begin
  if v_uid is null or not public.session_ok() then raise exception 'Sign in again to claim this studio.'; end if;
  if exists(select 1 from public.banned_users where user_id = v_uid) then
    raise exception 'Your account is suspended. Contact Sound Board through Support.'; end if;
  select email, role into v_email, v_role from public.profiles where id = v_uid;
  if v_role is null then raise exception 'Sign in again to claim this studio.'; end if;
  if v_role = 'founder' then raise exception 'You are signed in as the founder. The studio owner must open this link with their own account.'; end if;
  select * into c from public.studio_claims where token = p_token for update;
  if not found then raise exception 'This claim link is not valid.'; end if;
  if c.used_at is not null then raise exception 'This claim link has already been used.'; end if;
  if c.revoked_at is not null then raise exception 'This claim link was cancelled.'; end if;
  if c.expires_at <= now() then raise exception 'This claim link has expired.'; end if;
  if c.for_user is not null and c.for_user <> v_uid then raise exception 'This studio is reserved for the account that applied for it.'; end if;
  select * into s from public.studios where id = c.studio_id for update;
  if s.owner_id is not null then raise exception 'This studio has already been claimed.'; end if;
  -- guard_studio lets the owner change through only because of this row, which browsers cannot write
  update public.studio_claims set used_at = now(), used_by = v_uid where id = c.id;
  update public.studios set owner_id = v_uid, updated_at = now() where id = c.studio_id;
  insert into public.studio_owner_whitelist(email, created_by)
    values (lower(trim(v_email)), (select id from public.founder_lock)) on conflict (email) do nothing;
  update public.profiles set role = 'studio_owner' where id = v_uid and role = 'user';
  insert into public.notifications(user_id, title, body)
    select id, 'Studio claimed', s.title || ' · ' || v_email from public.founder_lock;
  return c.studio_id;
end $$;

revoke execute on function public.admin_create_claim_link(uuid), public.admin_revoke_claim_link(uuid),
  public.admin_claim_links(), public.my_studio_claims(), public.claim_studio_invite(text),
  public.claim_studio_preview(text) from public, anon;
grant execute on function public.admin_create_claim_link(uuid), public.admin_revoke_claim_link(uuid),
  public.admin_claim_links(), public.my_studio_claims(), public.claim_studio_invite(text),
  public.claim_studio_preview(text) to authenticated;
grant execute on function public.claim_studio_preview(text) to anon;

-- An owner set by any route closes open links, so removing that owner cannot revive one.
create function public.close_claims_on_owner() returns trigger
language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  if new.owner_id is not null and new.owner_id is distinct from old.owner_id then
    update public.studio_claims set revoked_at = now() where studio_id = new.id and used_at is null and revoked_at is null;
  end if;
  return null;
end $$;
revoke execute on function public.close_claims_on_owner() from public, anon, authenticated;
create trigger studios_close_claims after update of owner_id on public.studios
  for each row execute function public.close_claims_on_owner();

create or replace function public.guard_studio() returns trigger
language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.status is distinct from old.status or new.cover_photo_url is distinct from old.cover_photo_url or new.paused is distinct from old.paused
      or (new.owner_id is distinct from old.owner_id and not (old.owner_id is null and new.owner_id = auth.uid()
        and exists(select 1 from public.studio_claims c where c.studio_id = old.id and c.used_by = auth.uid() and c.used_at = now()))) then
      raise exception 'Only the founder can publish or pause a studio, change its owner or set its cover photo.';
    end if;
    if new.audio_urls is distinct from old.audio_urls and exists (
      select 1 from unnest(new.audio_urls) u where not (u = any(coalesce(old.audio_urls,'{}')))
        and (u is null or not starts_with(u,'https://jolbbqojlfbfkehvvana.supabase.co/storage/v1/object/public/studio-audio/'||new.id||'/')
          or u !~ '/[A-Za-z0-9_-]+\.(mp3|wav)$')) then
      raise exception 'Upload the sample through Sound Board.';
    end if;
  end if;
  return new;
end $$;

-- Approval now creates an unowned draft reserved for the applicant to claim.
create or replace function public.admin_approve_application(p_id uuid) returns uuid
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare a public.studio_applications; v_studio uuid;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only the founder can approve applications.'; end if;
  select * into a from public.studio_applications where id = p_id and status = 'new' for update;
  if not found then raise exception 'This application was already handled.'; end if;
  insert into public.studios (owner_id, title, address, price_per_hour, services, genres, verified, status, phone)
  values (null, a.studio_name, a.area, 500, '{}', '{}', false, 'draft', a.phone) returning id into v_studio;
  insert into public.studio_claims(studio_id, for_user) values (v_studio, a.user_id);
  update public.studio_applications set status = 'approved' where id = p_id;
  return v_studio;
end $$;

do $$ declare d text := pg_get_functiondef('public.notify_silent_actions'::regproc); n text;
begin
  n := replace(d, 'b := new.studio_name;', 'b := new.studio_name || case when new.status = ''approved'' then '': open Sound Board within 7 days to claim it'' else '''' end;');
  if n = d then raise exception 'notify_silent_actions changed'; end if;
  execute n;
end $$;
