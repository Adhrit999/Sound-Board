-- Phase 18: studio staff and free-time alerts. Already applied to the live project.
create table if not exists public.studio_staff (
  studio_id uuid not null references public.studios(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  added_at timestamptz not null default now(), primary key (studio_id, user_id));
alter table public.studio_staff enable row level security;

create or replace function public.manages(p_studio uuid) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.is_admin(), false) or exists (select 1 from public.studios s where s.id = p_studio and s.owner_id = auth.uid()); $$;
create or replace function public.is_staff(p_studio uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.studio_staff t where t.studio_id = p_studio and t.user_id = auth.uid()); $$;

create or replace function public.add_staff(p_studio uuid, p_email text) returns void language plpgsql security definer set search_path = public as $$
declare v_user uuid; v_title text;
begin
  if not public.manages(p_studio) then raise exception 'Only the owner can manage staff.'; end if;
  if (select count(*) from public.studio_staff where studio_id = p_studio) >= 10 then raise exception 'A studio can have 10 staff.'; end if;
  select id into v_user from public.profiles where lower(email) = lower(trim(p_email)) limit 1;
  if v_user is null then raise exception 'Ask them to sign in to Sound Board once, then add them.'; end if;
  insert into public.studio_staff (studio_id, user_id) values (p_studio, v_user) on conflict do nothing;
  if found then
    select title into v_title from public.studios where id = p_studio;
    insert into public.notifications (user_id, title, body) values (v_user, 'You were added as studio staff', v_title);
  end if;
end; $$;
create or replace function public.remove_staff(p_studio uuid, p_user uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.manages(p_studio) then raise exception 'Only the owner can manage staff.'; end if;
  delete from public.studio_staff where studio_id = p_studio and user_id = p_user;
end; $$;
create or replace function public.list_staff(p_studio uuid) returns table (user_id uuid, name text, email text) language sql stable security definer set search_path = public as $$
  select p.id, coalesce(p.full_name,'')::text, p.email::text from public.studio_staff t join public.profiles p on p.id = t.user_id
  where t.studio_id = p_studio and public.manages(p_studio) order by t.added_at; $$;
create or replace function public.my_staff_studios() returns table (id uuid, title text) language sql stable security definer set search_path = public as $$
  select s.id, s.title::text from public.studio_staff t join public.studios s on s.id = t.studio_id where t.user_id = auth.uid(); $$;

create or replace function public.dashboard_bookings(p_studio_id uuid default null)
returns table (id uuid, studio text, customer text, booking_date date, time_slot text, price numeric, status text, payment_status text, hours int, note text)
language sql stable security definer set search_path = public as $$
  select b.id, s.title::text, coalesce(nullif(p.full_name,''), 'Musician')::text, b.booking_date, b.time_slot::text,
    case when public.manages(s.id) then b.price::numeric end, b.status::text, case when public.manages(s.id) then b.payment_status end, b.hours, b.customer_note
  from public.bookings b join public.studios s on s.id = b.studio_id join public.profiles p on p.id = b.user_id
  where (p_studio_id is null or b.studio_id = p_studio_id)
    and (public.is_admin() or (p_studio_id is not null and (s.owner_id = auth.uid() or public.is_staff(s.id))))
  order by b.booking_date desc, b.time_slot desc limit 1000; $$;

create or replace function public.guard_booking() returns trigger language plpgsql security definer set search_path = public as $$
declare staff boolean; helper boolean := false;
begin
  staff := auth.uid() is null or public.manages(new.studio_id);
  if tg_op = 'INSERT' then
    new.coupon_code := nullif(upper(trim(new.coupon_code)), '');
    new.price := public.booking_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, true);
    if not staff and new.status is distinct from 'pending' then raise exception 'New bookings must be pending.'; end if;
    return new;
  end if;
  helper := old.status = 'pending' and new.status in ('confirmed','declined') and old.user_id is distinct from auth.uid() and public.is_staff(old.studio_id)
    and new.booking_date = old.booking_date and new.time_slot = old.time_slot;
  if not staff and (new.studio_id is distinct from old.studio_id or new.hours is distinct from old.hours or new.price is distinct from old.price
       or new.coupon_code is distinct from old.coupon_code or new.owner_note is distinct from old.owner_note
       or new.customer_note is distinct from old.customer_note or new.user_id is distinct from old.user_id) then
    raise exception 'You cannot change that part of a booking.';
  end if;
  if not staff and not helper and (old.status in ('completed','declined','cancelled') or new.status not in ('pending','cancelled')) then
    raise exception 'You can only reschedule or cancel an active booking.';
  end if;
  if new.studio_id is distinct from old.studio_id or new.hours is distinct from old.hours or new.booking_date is distinct from old.booking_date or new.time_slot is distinct from old.time_slot then
    new.price := public.booking_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, false);
    if new.price is distinct from old.price and (old.payment_status = 'paid' or old.payment_order_id is not null) then
      raise exception 'This booking has a payment against it, so it cannot move to a time with a different price.';
    end if;
  end if;
  return new;
end; $$;

create or replace function public.staff_decide(p_booking uuid, p_status text) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_status not in ('confirmed','declined') then raise exception 'Choose accept or decline.'; end if;
  update public.bookings b set status = p_status where b.id = p_booking and b.status = 'pending' and public.is_staff(b.studio_id);
  if not found then raise exception 'That request was already handled, or you no longer have access.'; end if;
end; $$;

drop policy if exists "blocked: staff" on public.studio_blocked_slots;
create policy "blocked: staff" on public.studio_blocked_slots for all using (public.is_staff(studio_id)) with check (public.is_staff(studio_id));

create table if not exists public.waitlist (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  studio_id uuid not null references public.studios(id) on delete cascade,
  slot_date date not null, time_slot text not null check (time_slot ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  primary key (user_id, studio_id, slot_date, time_slot));
alter table public.waitlist enable row level security;
create or replace function public.waitlist_count() returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from public.waitlist where user_id = auth.uid() and slot_date >= current_date; $$;
drop policy if exists "waitlist: own" on public.waitlist;
create policy "waitlist: own" on public.waitlist for all using (user_id = auth.uid())
  with check (user_id = auth.uid() and slot_date >= current_date and public.waitlist_count() < 10);
grant select, insert, delete on public.waitlist to authenticated;

create or replace function public.notify_waitlist_and_staff() returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text; w record;
begin
  select title into v_title from public.studios where id = new.studio_id;
  if tg_op = 'INSERT' then
    insert into public.notifications (user_id, title, body)
      select t.user_id, 'New booking request', v_title || ' · ' || new.booking_date || ' · ' || new.time_slot from public.studio_staff t where t.studio_id = new.studio_id;
    return new;
  end if;
  if old.status in ('pending','confirmed') and (new.status in ('cancelled','declined') or new.booking_date <> old.booking_date or new.time_slot <> old.time_slot) then
    for w in select * from public.waitlist where studio_id = old.studio_id and slot_date = old.booking_date loop
      if (w.slot_date + w.time_slot::time) > (now() at time zone 'Asia/Kolkata') and not public.slot_busy(w.studio_id, w.slot_date, w.time_slot, 1) then
        insert into public.notifications (user_id, title, body) values (w.user_id, 'A time you wanted is free', v_title || ' · ' || w.slot_date || ' · ' || w.time_slot);
        delete from public.waitlist where user_id = w.user_id and studio_id = w.studio_id and slot_date = w.slot_date and time_slot = w.time_slot;
      end if;
    end loop;
  end if;
  return new;
end; $$;
drop trigger if exists bookings_waitlist on public.bookings;
create trigger bookings_waitlist after insert or update on public.bookings for each row execute function public.notify_waitlist_and_staff();

revoke execute on function public.notify_waitlist_and_staff() from public, anon, authenticated;
revoke execute on function public.add_staff(uuid,text), public.remove_staff(uuid,uuid), public.list_staff(uuid), public.my_staff_studios(), public.staff_decide(uuid,text), public.manages(uuid), public.is_staff(uuid), public.waitlist_count() from public, anon;
grant execute on function public.add_staff(uuid,text), public.remove_staff(uuid,uuid), public.list_staff(uuid), public.my_staff_studios(), public.staff_decide(uuid,text), public.manages(uuid), public.is_staff(uuid), public.waitlist_count() to authenticated;
