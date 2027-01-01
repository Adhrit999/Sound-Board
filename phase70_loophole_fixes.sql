-- ALREADY APPLIED to the live database. Kept in the repo as a record; do not run again.
drop policy "studios: owner delete" on public.studios;

create function public.guard_booking_note() returns trigger language plpgsql security definer set search_path=public as $$
declare why text;
begin
  if coalesce(trim(new.customer_note),'') <> '' and (tg_op = 'INSERT' or new.customer_note is distinct from old.customer_note) then
    why := public.message_problem(new.customer_note);
    if why <> '' then raise exception 'Booking note: %', why; end if;
  end if;
  return new;
end $$;
create trigger guard_booking_note before insert or update on public.bookings for each row execute function public.guard_booking_note();

alter table public.bookings add column reschedules int not null default 0;
create function public.limit_reschedules() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if tg_op = 'INSERT' then new.reschedules := 0; return new; end if;
  new.reschedules := old.reschedules;
  if auth.uid() = old.user_id and (new.booking_date <> old.booking_date or new.time_slot <> old.time_slot) then
    if old.reschedules >= 3 then raise exception 'This booking has already been moved 3 times. Cancel it and book again.'; end if;
    new.reschedules := old.reschedules + 1;
  end if;
  return new;
end $$;
create trigger limit_reschedules before insert or update on public.bookings for each row execute function public.limit_reschedules();

create function public.guard_studio_dodge() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if old.status <> 'confirmed' or auth.uid() is null or auth.uid() = old.user_id or coalesce(public.is_admin(), false) then return new; end if;
  if new.status = 'declined' then raise exception 'A confirmed booking cannot be declined. Cancel it instead.'; end if;
  if new.status = 'cancelled' and (old.booking_date + old.time_slot::time) - (now() at time zone 'Asia/Kolkata') < interval '24 hours' then
    insert into public.notifications(user_id, title, body)
    select p.id, 'Late cancellation by a studio', s.title || ' · ' || old.booking_date || ' · ' || old.time_slot
    from public.profiles p, public.studios s where p.role = 'founder' and s.id = old.studio_id;
  end if;
  return new;
end $$;
create trigger guard_studio_dodge before update on public.bookings for each row execute function public.guard_studio_dodge();

create function public.notify_unpublish() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if old.status = 'published' and new.status is distinct from 'published' then
    insert into public.notifications(user_id, title, body, booking_id)
    select b.user_id, 'Studio no longer listed', new.title || ' · ' || b.booking_date || ' · ' || b.time_slot || '. Check with Sound Board before you go.', b.id
    from public.bookings b
    where b.studio_id = new.id and b.status in ('pending','confirmed') and (b.booking_date + b.time_slot::time) > (now() at time zone 'Asia/Kolkata');
  end if;
  return null;
end $$;
create trigger notify_unpublish after update on public.studios for each row execute function public.notify_unpublish();

revoke all on function public.guard_booking_note(), public.limit_reschedules(), public.guard_studio_dodge(), public.notify_unpublish() from public, anon, authenticated;
