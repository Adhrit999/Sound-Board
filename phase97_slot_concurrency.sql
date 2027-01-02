-- Phase 97: save the list price with each booking. Already applied live, do not rerun.
-- The slot lock, IST past check, midnight guard and release on cancel/decline already existed (check_slot, slot_busy).
alter table public.bookings add column base_rate numeric;

create function public.list_price(p_studio uuid, p_time text, p_hours integer) returns numeric
language sql stable security definer set search_path to 'public','pg_temp' as $$
  select sum(coalesce((s.slot_prices ->> to_char(p_time::time + make_interval(hours => i), 'HH24:MI'))::numeric, s.price_per_hour))
  from public.studios s, generate_series(0, p_hours - 1) i where s.id = p_studio;
$$;
revoke execute on function public.list_price(uuid, text, integer) from public, anon, authenticated;

-- Backfill from current prices (the price at the time of older bookings was never saved).
select set_config('app.sys', '1', true);
update public.bookings set base_rate = public.list_price(studio_id, time_slot, hours);
select set_config('app.sys', '', true);

create function public.stamp_base_rate() returns trigger
language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  if tg_op = 'UPDATE' and new.booking_date = old.booking_date and new.time_slot = old.time_slot and new.hours = old.hours then
    new.base_rate := old.base_rate;
  else
    new.base_rate := public.list_price(new.studio_id, new.time_slot, new.hours);
  end if;
  return new;
end $$;
revoke execute on function public.stamp_base_rate() from public, anon, authenticated;
create trigger bookings_zz_base_rate before insert or update on public.bookings
  for each row execute function public.stamp_base_rate();
