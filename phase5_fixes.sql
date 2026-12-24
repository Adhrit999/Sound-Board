-- Phase 5. Already applied to the live project (migration phase5_security_fixes).
-- Kept here so a fresh setup matches. Run after phase4. Safe to re-run.

create or replace function public.guard_booking()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.studio_id is distinct from old.studio_id then
    select s.price_per_hour into new.price from public.studios s where s.id = new.studio_id;
  end if;
  -- SQL editor / server jobs, the founder and the studio's owner are unrestricted.
  if auth.uid() is null or public.is_admin() or exists (
      select 1 from public.studios s where s.id = new.studio_id and s.owner_id = auth.uid()) then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status is distinct from 'pending' then raise exception 'New bookings must be pending.'; end if;
  else
    if new.studio_id is distinct from old.studio_id or new.price is distinct from old.price
       or new.owner_note is distinct from old.owner_note then
      raise exception 'You cannot change that part of a booking.';
    end if;
    if old.status in ('completed','declined') or new.status not in ('pending','cancelled') then
      raise exception 'You can only reschedule or cancel a booking.';
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists bookings_guard on public.bookings;
create trigger bookings_guard before insert or update on public.bookings
  for each row execute function public.guard_booking();

create or replace function public.notify_booking()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text; v_owner uuid;
begin
  select s.title, s.owner_id into v_title, v_owner from public.studios s where s.id = new.studio_id;
  if tg_op = 'INSERT' then
    if v_owner is not null and new.status = 'pending' then
      insert into public.notifications (user_id, title, body)
      values (v_owner, 'New booking request', v_title || ' · ' || new.booking_date || ' · ' || new.time_slot);
    end if;
  elsif new.status is distinct from old.status and new.status in ('confirmed','declined') then
    insert into public.notifications (user_id, title, body)
    values (new.user_id, 'Booking ' || new.status, v_title || ' · ' || new.booking_date || ' · ' || new.time_slot);
  end if;
  return new;
end; $$;
drop trigger if exists bookings_notify on public.bookings;
create trigger bookings_notify after insert or update on public.bookings
  for each row execute function public.notify_booking();

drop policy if exists "notifications: any authenticated insert" on public.notifications;

drop policy if exists "studios: owner insert" on public.studios;
drop policy if exists "studios: founder insert" on public.studios;
create policy "studios: founder insert" on public.studios for insert with check (public.is_admin());

create or replace function public.studio_is_verified(p_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select verified from public.studios where id = p_id;
$$;
drop policy if exists "studios: owner update" on public.studios;
create policy "studios: owner update" on public.studios for update
  using (owner_id = auth.uid() or public.is_admin())
  with check (public.is_admin() or (owner_id = auth.uid() and verified is not distinct from public.studio_is_verified(id)));

create or replace function public.studio_peak_hours(p_studio_id uuid)
returns table (hour_of_day int, bookings_count bigint)
language sql security definer set search_path = public stable as $$
  select split_part(b.time_slot, ':', 1)::int, count(*)
  from public.bookings b
  where b.studio_id = p_studio_id and b.status in ('confirmed','completed')
    and (public.is_admin() or exists (
      select 1 from public.studios s where s.id = p_studio_id and s.owner_id = auth.uid()))
  group by 1 order by 1;
$$;
