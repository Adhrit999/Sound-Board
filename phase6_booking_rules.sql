-- Phase 6. Already applied to the live project (migration phase6_booking_rules).
create unique index if not exists bookings_one_per_slot on public.bookings (studio_id, booking_date, time_slot) where status in ('pending','confirmed');

create or replace function public.check_slot()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.booking_date = old.booking_date and new.time_slot = old.time_slot then return new; end if;
  if (new.booking_date + new.time_slot::time) < (now() at time zone 'Asia/Kolkata') then
    raise exception 'That time has already passed.';
  end if;
  if exists (select 1 from public.studio_blocked_slots x where x.studio_id = new.studio_id and x.blocked_date = new.booking_date
      and (x.start_time is null or x.end_time is null or (new.time_slot::time >= x.start_time and new.time_slot::time < x.end_time))) then
    raise exception 'The studio is closed at that time.';
  end if;
  return new;
end; $$;
drop trigger if exists bookings_check_slot on public.bookings;
create trigger bookings_check_slot before insert or update on public.bookings
  for each row execute function public.check_slot();

create or replace function public.taken_slots(p_studio_id uuid, p_date date, p_slots text[])
returns setof text language sql stable security definer set search_path = public as $$
  select s from unnest(p_slots) s
  where exists (select 1 from public.bookings b where b.studio_id = p_studio_id and b.booking_date = p_date
                and b.time_slot = s and b.status in ('pending','confirmed'))
     or exists (select 1 from public.studio_blocked_slots x where x.studio_id = p_studio_id and x.blocked_date = p_date
                and (x.start_time is null or x.end_time is null or (s::time >= x.start_time and s::time < x.end_time)));
$$;

create or replace function public.notify_cancel()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    insert into public.notifications (user_id, title, body)
    select s.owner_id, 'Booking cancelled', s.title || ' · ' || new.booking_date || ' · ' || new.time_slot
    from public.studios s where s.id = new.studio_id and s.owner_id is not null;
  end if;
  return new;
end; $$;
drop trigger if exists bookings_notify_cancel on public.bookings;
create trigger bookings_notify_cancel after update on public.bookings
  for each row execute function public.notify_cancel();
