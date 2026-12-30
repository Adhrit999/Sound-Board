-- Free cancel/reschedule up to 24 hours before (was 12).
create or replace function public.booking_cutoff()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.is_admin() or exists (
      select 1 from public.studios s where s.id = old.studio_id and s.owner_id = auth.uid()) then
    return new;
  end if;
  if old.status = 'confirmed'
     and (new.status is distinct from old.status or new.booking_date <> old.booking_date or new.time_slot <> old.time_slot)
     and (old.booking_date + old.time_slot::time) - (now() at time zone 'Asia/Kolkata') < interval '24 hours' then
    raise exception 'Confirmed bookings cannot be changed within 24 hours of the session.';
  end if;
  return new;
end; $$;
