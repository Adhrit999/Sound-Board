-- Unban restores cancelled bookings; founder can pause one studio. Applied live; do not rerun.
alter table public.banned_users add column if not exists cancelled jsonb not null default '[]';
alter table public.studios add column if not exists paused boolean not null default false;

create or replace function public.admin_set_ban(p_user uuid, p_banned boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare b record; ids uuid[]; was public.banned_users; r record;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  if not p_banned then
    select * into was from public.banned_users where user_id = p_user for update;
    if not found then return; end if;
    update public.studios set status = 'published' where status = 'draft' and not paused and owner_id = p_user and id = any(coalesce(was.unlisted, '{}'));
    delete from public.banned_users where user_id = p_user;
    for r in select * from jsonb_to_recordset(was.cancelled) as x(id uuid, status text) loop
      select bk.*, s.title, s.owner_id into b from public.bookings bk join public.studios s on s.id = bk.studio_id
        where bk.id = r.id and bk.status = 'cancelled' and (bk.booking_date + bk.time_slot::time) > (now() at time zone 'Asia/Kolkata');
      continue when not found;
      begin
        if public.slot_busy(b.studio_id, b.booking_date, b.time_slot, b.hours, b.id) then raise exception 'taken'; end if;
        perform set_config('app.sys', '1', true);
        update public.bookings set status = r.status where id = r.id;
        delete from public.booking_cancels where booking_id = r.id;
        perform set_config('app.sys', '', true);
        insert into public.notifications(user_id, title, body)
          select u, 'Booking restored', b.title || ' · ' || b.booking_date || ' · ' || b.time_slot
          from (select b.user_id u union select b.owner_id) x where u is not null and u <> auth.uid();
      exception when raise_exception then
        perform set_config('app.sys', '', true);
        insert into public.notifications(user_id, title, body) values (b.user_id, 'Booking could not be restored',
          b.title || ' · ' || b.booking_date || ' · ' || b.time_slot || '. Please book another time.');
      end;
    end loop;
    return;
  end if;
  if exists (select 1 from public.profiles where id = p_user and role = 'founder') then raise exception 'A founder cannot be banned.'; end if;
  insert into public.banned_users(user_id) values (p_user) on conflict do nothing;
  if not found then return; end if;
  select coalesce(array_agg(id), '{}') into ids from public.studios where owner_id = p_user and status = 'published';
  update public.banned_users set unlisted = ids where user_id = p_user;
  update public.studios set status = 'draft' where id = any(ids);
  delete from public.push_subscriptions where user_id = p_user;
  for b in select id, status from public.bookings where user_id = p_user and status in ('pending','confirmed')
      and (booking_date + time_slot::time) > (now() at time zone 'Asia/Kolkata') loop
    begin
      update public.bookings set status = 'cancelled' where id = b.id;
      update public.banned_users set cancelled = cancelled || jsonb_build_object('id', b.id, 'status', b.status) where user_id = p_user;
    exception when raise_exception then null;
    end;
  end loop;
end $$;

create or replace function public.admin_set_studio_paused(p_studio uuid, p_paused boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare s public.studios;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  select * into s from public.studios where id = p_studio for update;
  if not found then raise exception 'Studio not found.'; end if;
  if p_paused then
    if s.status <> 'published' then raise exception 'Only a listed studio can be paused.'; end if;
    update public.studios set status = 'draft', paused = true where id = p_studio;
  else
    if not s.paused then return; end if;
    if exists (select 1 from public.banned_users where user_id = s.owner_id) then raise exception 'Unban the owner first.'; end if;
    update public.studios set status = 'published', paused = false where id = p_studio;
  end if;
  if s.owner_id is not null and s.owner_id <> auth.uid() then
    insert into public.notifications(user_id, title, body)
    values (s.owner_id, case when p_paused then 'Your studio is paused' else 'Your studio is listed again' end, s.title);
  end if;
end $$;
revoke all on function public.admin_set_studio_paused(uuid, boolean) from public, anon;
grant execute on function public.admin_set_studio_paused(uuid, boolean) to authenticated;

create or replace function public.notify_unpublish() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare gone boolean := old.status = 'published' and new.status is distinct from 'published';
  back boolean := old.status = 'draft' and new.status = 'published';
begin
  if gone or back then
    insert into public.notifications(user_id, title, body, booking_id)
    select b.user_id, case when gone then 'Studio no longer listed' else 'Studio is listed again' end,
      new.title || ' · ' || b.booking_date || ' · ' || b.time_slot || case when gone then '. Check with Sound Board before you go.' else '. Your booking stands.' end, b.id
    from public.bookings b
    where b.studio_id = new.id and b.status in ('pending','confirmed') and (b.booking_date + b.time_slot::time) > (now() at time zone 'Asia/Kolkata');
  end if;
  return null;
end $$;

-- phase75: no new bookings on an unlisted studio.
create or replace function public.block_unlisted_booking() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'UPDATE' and new.booking_date = old.booking_date and new.time_slot = old.time_slot then return new; end if;
  if exists (select 1 from public.studios where id = new.studio_id and status is distinct from 'published') then
    raise exception 'This studio is not taking bookings right now.';
  end if;
  return new;
end $$;
revoke all on function public.block_unlisted_booking() from public, anon, authenticated;
drop trigger if exists block_unlisted_booking on public.bookings;
create trigger block_unlisted_booking before insert or update on public.bookings for each row execute function public.block_unlisted_booking();
