-- Phase 16: security hardening. Additive and safe to re-run.
alter table public.coupons add column if not exists max_uses int check (max_uses is null or max_uses >= 1),
  add column if not exists uses_count int not null default 0;
-- New codes must be at least 6 characters, to make guessing impractical.
alter table public.coupons drop constraint if exists coupons_code_length;
alter table public.coupons add constraint coupons_code_length check (length(code) >= 6) not valid;

-- strict = a new use of a code. A reschedule keeps the code already granted.
create or replace function public.booking_price(p_studio uuid, p_time text, p_hours int, p_code text, strict_code boolean)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_base numeric; v_prices jsonb; v_total numeric := 0; v_pct int; i int;
begin
  if p_hours not between 1 and 4 or p_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Pick a valid time and length.'; end if;
  select price_per_hour, slot_prices into v_base, v_prices from public.studios where id = p_studio;
  for i in 0 .. p_hours - 1 loop
    v_total := v_total + coalesce((v_prices ->> to_char(p_time::time + make_interval(hours => i), 'HH24:MI'))::numeric, v_base);
  end loop;
  if coalesce(trim(p_code), '') <> '' then
    select percent into v_pct from public.coupons where code = upper(trim(p_code)) and (studio_id is null or studio_id = p_studio)
      and (not strict_code or (active and (expires is null or expires >= (now() at time zone 'Asia/Kolkata')::date)
                               and (max_uses is null or uses_count < max_uses)));
    if v_pct is null then raise exception 'That code is not valid for this studio.'; end if;
    v_total := round(v_total * (100 - v_pct) / 100);
  end if;
  return v_total;
end; $$;
revoke execute on function public.booking_price(uuid,text,int,text,boolean) from public, anon, authenticated;

create or replace function public.quote_booking(p_studio uuid, p_time text, p_hours int, p_code text default null)
returns numeric language sql stable security definer set search_path = public as $$
  select public.booking_price(p_studio, p_time, p_hours, p_code, true);
$$;
create or replace function public.quote_reschedule(p_booking uuid, p_time text)
returns numeric language sql stable security definer set search_path = public as $$
  select public.booking_price(b.studio_id, p_time, b.hours, b.coupon_code, false) from public.bookings b where b.id = p_booking and b.user_id = auth.uid();
$$;
revoke execute on function public.quote_reschedule(uuid,text) from public, anon;
grant execute on function public.quote_reschedule(uuid,text) to authenticated;

create or replace function public.guard_booking()
returns trigger language plpgsql security definer set search_path = public as $$
declare staff boolean;
begin
  staff := auth.uid() is null or public.is_admin() or exists (select 1 from public.studios s where s.id = new.studio_id and s.owner_id = auth.uid());
  if tg_op = 'INSERT' then
    new.coupon_code := nullif(upper(trim(new.coupon_code)), '');
    new.price := public.booking_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, true);
    if not staff and new.status is distinct from 'pending' then raise exception 'New bookings must be pending.'; end if;
    return new;
  end if;
  if not staff and (new.studio_id is distinct from old.studio_id or new.hours is distinct from old.hours or new.price is distinct from old.price
       or new.coupon_code is distinct from old.coupon_code or new.owner_note is distinct from old.owner_note
       or new.customer_note is distinct from old.customer_note or new.user_id is distinct from old.user_id) then
    raise exception 'You cannot change that part of a booking.';
  end if;
  if not staff and (old.status in ('completed','declined','cancelled') or new.status not in ('pending','cancelled')) then
    raise exception 'You can only reschedule or cancel an active booking.';
  end if;
  if new.studio_id is distinct from old.studio_id or new.hours is distinct from old.hours
     or new.booking_date is distinct from old.booking_date or new.time_slot is distinct from old.time_slot then
    new.price := public.booking_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, false);
    if new.price is distinct from old.price and (old.payment_status = 'paid' or old.payment_order_id is not null) then
      raise exception 'This booking has a payment against it, so it cannot move to a time with a different price.';
    end if;
  end if;
  return new;
end; $$;

-- A code's use is counted while the booking is live, and given back if it is cancelled or declined.
create or replace function public.count_coupon()
returns trigger language plpgsql security definer set search_path = public as $$
declare was boolean := false; is_now boolean := new.status in ('pending','confirmed','completed');
begin
  if new.coupon_code is null then return new; end if;
  if tg_op = 'UPDATE' then was := old.status in ('pending','confirmed','completed'); end if;
  if is_now and not was then
    update public.coupons set uses_count = uses_count + 1 where code = new.coupon_code and (max_uses is null or uses_count < max_uses);
    if not found then raise exception 'That code has been used up.'; end if;
  elsif was and not is_now then
    update public.coupons set uses_count = greatest(uses_count - 1, 0) where code = new.coupon_code;
  end if;
  return new;
end; $$;
drop trigger if exists bookings_count_coupon on public.bookings;
create trigger bookings_count_coupon after insert or update of status on public.bookings for each row execute function public.count_coupon();

-- Rate limits.
create or replace function public.limit_rows()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.is_admin() then return new; end if;
  perform pg_advisory_xact_lock(hashtext(tg_table_name || auth.uid()::text));
  if tg_table_name = 'bookings' then
    if not exists (select 1 from public.studios s where s.id = new.studio_id and s.owner_id = auth.uid())
       and (select count(*) from public.bookings b where b.user_id = auth.uid() and b.status in ('pending','confirmed')
            and b.booking_date >= (now() at time zone 'Asia/Kolkata')::date) >= 3 then
      raise exception 'You already have 3 upcoming bookings. Cancel one or wait until it is done.';
    end if;
  elsif tg_table_name = 'feedback' then
    if (select count(*) from public.feedback f where f.user_id = auth.uid() and f.created_at > now() - interval '1 hour') >= 3 then
      raise exception 'You have sent 3 messages this hour. Try again later.';
    end if;
  elsif tg_table_name = 'coupons' then
    if (select count(*) from public.coupons c where c.studio_id = new.studio_id and c.active) >= 20 then
      raise exception 'A studio can have 20 active codes. Turn one off first.';
    end if;
  elsif tg_table_name = 'studio_applications' then
    if (select count(*) from public.studio_applications a where a.user_id = auth.uid() and a.created_at > now() - interval '1 day') >= 3 then
      raise exception 'Too many applications today. Try again tomorrow.';
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists bookings_limit on public.bookings;
create trigger bookings_limit before insert on public.bookings for each row execute function public.limit_rows();
drop trigger if exists feedback_limit on public.feedback;
create trigger feedback_limit before insert on public.feedback for each row execute function public.limit_rows();
drop trigger if exists coupons_limit on public.coupons;
create trigger coupons_limit before insert on public.coupons for each row execute function public.limit_rows();
drop trigger if exists applications_limit on public.studio_applications;
create trigger applications_limit before insert on public.studio_applications for each row execute function public.limit_rows();

-- Only the founder decides whether a studio is public.
create or replace function public.guard_studio()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_admin() and (new.status is distinct from old.status or new.owner_id is distinct from old.owner_id) then
    raise exception 'Only the founder can publish a studio or change its owner.';
  end if;
  return new;
end; $$;
drop trigger if exists studios_guard on public.studios;
create trigger studios_guard before update on public.studios for each row execute function public.guard_studio();

-- Multi-hour greying.
drop function if exists public.taken_slots(uuid, date, text[]);
create or replace function public.taken_slots(p_studio_id uuid, p_date date, p_slots text[], p_hours int default 1)
returns setof text language sql stable security definer set search_path = public as $$
  select s from unnest(p_slots) s where public.slot_busy(p_studio_id, p_date, s, least(greatest(coalesce(p_hours, 1), 1), 4));
$$;

-- Notifications for cancellations by staff, and reschedules by customers.
create or replace function public.notify_cancel()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text; v_owner uuid; v_when text := new.booking_date || ' · ' || new.time_slot;
begin
  select s.title, s.owner_id into v_title, v_owner from public.studios s where s.id = new.studio_id;
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    if auth.uid() is distinct from new.user_id then
      insert into public.notifications (user_id, title, body) values (new.user_id, 'Booking cancelled', v_title || ' · ' || v_when);
    end if;
    if v_owner is not null and v_owner is distinct from auth.uid() then
      insert into public.notifications (user_id, title, body) values (v_owner, 'Booking cancelled', v_title || ' · ' || v_when);
    end if;
  elsif (new.booking_date <> old.booking_date or new.time_slot <> old.time_slot) and auth.uid() = new.user_id and v_owner is not null then
    insert into public.notifications (user_id, title, body) values (v_owner, 'Booking rescheduled', v_title || ' · ' || v_when);
  end if;
  return new;
end; $$;
revoke execute on function public.count_coupon(), public.limit_rows(), public.guard_studio() from public, anon, authenticated;
