-- Phase 8. Already applied to the live project.
create extension if not exists pg_cron;

drop policy if exists "reviews: author insert for own completed booking" on public.reviews;
create policy "reviews: author insert for own completed booking" on public.reviews for insert with check (
  user_id = auth.uid() and exists (select 1 from public.bookings b where b.id = reviews.booking_id
    and b.user_id = auth.uid() and b.studio_id = reviews.studio_id and b.status = 'completed'));

create or replace function public.studio_reviews(p_studio_id uuid)
returns table (name text, rating int, comment text)
language sql stable security definer set search_path = public as $$
  select coalesce(nullif(split_part(p.full_name, ' ', 1), ''), 'Musician'), r.rating, coalesce(r.comment, '')
  from public.reviews r join public.profiles p on p.id = r.user_id
  where r.studio_id = p_studio_id order by r.created_at desc limit 30;
$$;

create or replace function public.booking_cutoff()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.is_admin() or exists (
      select 1 from public.studios s where s.id = old.studio_id and s.owner_id = auth.uid()) then
    return new;
  end if;
  if old.status = 'confirmed'
     and (new.status is distinct from old.status or new.booking_date <> old.booking_date or new.time_slot <> old.time_slot)
     and (old.booking_date + old.time_slot::time) - (now() at time zone 'Asia/Kolkata') < interval '12 hours' then
    raise exception 'Confirmed bookings cannot be changed within 12 hours of the session.';
  end if;
  return new;
end; $$;
drop trigger if exists bookings_cutoff on public.bookings;
create trigger bookings_cutoff before update on public.bookings
  for each row execute function public.booking_cutoff();

create or replace function public.notify_booking()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text; v_owner uuid; v_label text;
begin
  select s.title, s.owner_id into v_title, v_owner from public.studios s where s.id = new.studio_id;
  if tg_op = 'INSERT' then
    if v_owner is not null and new.status = 'pending' then
      insert into public.notifications (user_id, title, body)
      values (v_owner, 'New booking request', v_title || ' · ' || new.booking_date || ' · ' || new.time_slot);
    end if;
  elsif new.status is distinct from old.status and new.status in ('confirmed','declined') then
    v_label := 'Booking ' || new.status;
    if new.status = 'declined' and (new.booking_date + new.time_slot::time) <= (now() at time zone 'Asia/Kolkata') then
      v_label := 'Request expired';
    end if;
    insert into public.notifications (user_id, title, body)
    values (new.user_id, v_label, v_title || ' · ' || new.booking_date || ' · ' || new.time_slot);
  end if;
  return new;
end; $$;

create or replace function public.booking_housekeeping()
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.bookings set status = 'completed'
   where status = 'confirmed' and (booking_date + time_slot::time) + interval '1 hour' <= (now() at time zone 'Asia/Kolkata');
  update public.bookings set status = 'declined'
   where status = 'pending' and (booking_date + time_slot::time) <= (now() at time zone 'Asia/Kolkata');
end; $$;
revoke execute on function public.booking_housekeeping() from public, anon, authenticated;

select cron.schedule('booking-housekeeping', '*/15 * * * *', 'select public.booking_housekeeping()');
