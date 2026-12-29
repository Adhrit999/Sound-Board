-- Phase 14. Already applied to the live project.
drop trigger if exists bookings_set_price on public.bookings;
alter table public.bookings add column if not exists hours int not null default 1 check (hours between 1 and 4),
  add column if not exists customer_note text check (length(customer_note) <= 200);

create or replace function public.guard_booking()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.studio_id is distinct from old.studio_id or new.hours is distinct from old.hours then
    select s.price_per_hour * new.hours into new.price from public.studios s where s.id = new.studio_id;
  end if;
  if auth.uid() is null or public.is_admin() or exists (
      select 1 from public.studios s where s.id = new.studio_id and s.owner_id = auth.uid()) then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status is distinct from 'pending' then raise exception 'New bookings must be pending.'; end if;
  else
    if new.studio_id is distinct from old.studio_id or new.price is distinct from old.price or new.hours is distinct from old.hours
       or new.owner_note is distinct from old.owner_note then
      raise exception 'You cannot change that part of a booking.';
    end if;
    if old.status in ('completed','declined') or new.status not in ('pending','cancelled') then
      raise exception 'You can only reschedule or cancel a booking.';
    end if;
  end if;
  return new;
end; $$;

create or replace function public.slot_busy(p_studio uuid, p_date date, p_time text, p_hours int, p_ignore uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.bookings b where b.studio_id = p_studio and b.booking_date = p_date
           and b.status in ('pending','confirmed') and b.id is distinct from p_ignore
           and (p_date + p_time::time) < (b.booking_date + b.time_slot::time) + make_interval(hours => b.hours)
           and (b.booking_date + b.time_slot::time) < (p_date + p_time::time) + make_interval(hours => p_hours))
      or exists (select 1 from public.studio_blocked_slots x where x.studio_id = p_studio and x.blocked_date = p_date
           and (x.start_time is null or x.end_time is null
             or ((p_date + p_time::time) < (p_date + x.end_time) and (p_date + x.start_time) < (p_date + p_time::time) + make_interval(hours => p_hours))));
$$;
revoke execute on function public.slot_busy(uuid,date,text,int,uuid) from public, anon, authenticated;

create or replace function public.check_slot()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.booking_date = old.booking_date and new.time_slot = old.time_slot and new.hours = old.hours then return new; end if;
  perform pg_advisory_xact_lock(hashtext(new.studio_id::text || new.booking_date::text));
  if (new.booking_date + new.time_slot::time) < (now() at time zone 'Asia/Kolkata') then raise exception 'That time has already passed.'; end if;
  if (new.booking_date + new.time_slot::time) + make_interval(hours => new.hours) > (new.booking_date + 1)::timestamp then
    raise exception 'A session cannot run past midnight.';
  end if;
  if public.slot_busy(new.studio_id, new.booking_date, new.time_slot, new.hours, new.id) then
    raise exception 'Part of that time is already booked or closed. Pick another time or fewer hours.';
  end if;
  return new;
end; $$;

create or replace function public.taken_slots(p_studio_id uuid, p_date date, p_slots text[])
returns setof text language sql stable security definer set search_path = public as $$
  select s from unnest(p_slots) s where public.slot_busy(p_studio_id, p_date, s, 1);
$$;

create or replace function public.available_studios(p_date date, p_time text)
returns setof uuid language sql stable security definer set search_path = public as $$
  select s.id from public.studios s where s.status = 'published'
    and (p_date + p_time::time) > (now() at time zone 'Asia/Kolkata') and not public.slot_busy(s.id, p_date, p_time, 1);
$$;

create or replace function public.booking_housekeeping()
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.bookings set status = 'completed'
   where status = 'confirmed' and (booking_date + time_slot::time) + make_interval(hours => hours) <= (now() at time zone 'Asia/Kolkata');
  update public.bookings set status = 'declined'
   where status = 'pending' and (booking_date + time_slot::time) <= (now() at time zone 'Asia/Kolkata');
end; $$;

drop function if exists public.dashboard_bookings(uuid);
create function public.dashboard_bookings(p_studio_id uuid default null)
returns table (id uuid, studio text, customer text, booking_date date, time_slot text, price numeric, status text, payment_status text, hours int, note text)
language sql stable security definer set search_path = public as $$
  select b.id, s.title::text, coalesce(nullif(p.full_name,''), 'Musician')::text, b.booking_date, b.time_slot::text, b.price::numeric, b.status::text, b.payment_status, b.hours, b.customer_note
  from public.bookings b join public.studios s on s.id = b.studio_id join public.profiles p on p.id = b.user_id
  where (p_studio_id is null or b.studio_id = p_studio_id)
    and (public.is_admin() or (p_studio_id is not null and s.owner_id = auth.uid()))
  order by b.booking_date desc, b.time_slot desc limit 1000;
$$;
revoke execute on function public.dashboard_bookings(uuid) from public, anon;
grant execute on function public.dashboard_bookings(uuid) to authenticated;
