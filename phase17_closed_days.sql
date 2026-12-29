-- Phase 17. Already applied to the live project.
alter table public.studios add column if not exists closed_days int[] not null default '{}';
alter table public.studios drop constraint if exists studios_closed_days_valid;
alter table public.studios add constraint studios_closed_days_valid check (closed_days <@ array[0,1,2,3,4,5,6] and cardinality(closed_days) < 7);

create or replace function public.slot_busy(p_studio uuid, p_date date, p_time text, p_hours int, p_ignore uuid default null)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.studios s where s.id = p_studio and extract(dow from p_date)::int = any(s.closed_days))
      or exists (select 1 from public.bookings b where b.studio_id = p_studio and b.booking_date = p_date
           and b.status in ('pending','confirmed') and b.id is distinct from p_ignore
           and (p_date + p_time::time) < (b.booking_date + b.time_slot::time) + make_interval(hours => b.hours)
           and (b.booking_date + b.time_slot::time) < (p_date + p_time::time) + make_interval(hours => p_hours))
      or exists (select 1 from public.studio_blocked_slots x where x.studio_id = p_studio and x.blocked_date = p_date
           and (x.start_time is null or x.end_time is null
             or ((p_date + p_time::time) < (p_date + x.end_time) and (p_date + x.start_time) < (p_date + p_time::time) + make_interval(hours => p_hours))));
$$;
