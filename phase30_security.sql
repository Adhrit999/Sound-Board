-- Security fixes. Applied 30 Dec 2026. Do not run again.
-- 1. PIN moves to a table only the customer can read.
create table if not exists public.booking_pins(booking_id uuid primary key references public.bookings(id) on delete cascade, pin text not null, tries int not null default 0);
alter table public.booking_pins enable row level security;
revoke all on public.booking_pins from anon, authenticated;
grant select (booking_id, pin) on public.booking_pins to authenticated;
create policy own_pin on public.booking_pins for select to authenticated using (exists(select 1 from public.bookings b where b.id=booking_id and b.user_id=auth.uid()));
insert into public.booking_pins(booking_id,pin) select id, checkin_pin from public.bookings where checkin_pin is not null on conflict do nothing;
drop trigger bookings_zz_pin on public.bookings;
create or replace function public.booking_pin() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if new.status='confirmed' then insert into public.booking_pins(booking_id,pin) values(new.id, lpad(floor(random()*10000)::int::text,4,'0')) on conflict do nothing; end if;
  return null;
end $$;
alter table public.bookings disable trigger user;
update public.bookings set checkin_pin=null where checkin_pin is not null;
alter table public.bookings enable trigger user;
create trigger bookings_zz_pin after insert or update on public.bookings for each row execute function public.booking_pin();
-- 2. Check-in locks after 5 wrong PINs. Returns '' on success.
drop function public.check_in(uuid,text);
create function public.check_in_v2(p_booking uuid, p_pin text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; p public.booking_pins;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not (coalesce(public.manages(b.studio_id),false) or coalesce(public.is_staff(b.studio_id),false)) then return 'You cannot check in this booking.'; end if;
  if b.status<>'confirmed' or b.booking_date<>(now() at time zone 'Asia/Kolkata')::date then return 'Only confirmed sessions for today can be checked in.'; end if;
  if b.checked_in_at is not null then return 'Already checked in.'; end if;
  select * into p from public.booking_pins where booking_id=p_booking;
  if p.tries>=5 then return 'Too many wrong PINs. Contact Sound Board.'; end if;
  if p.pin is distinct from trim(p_pin) then update public.booking_pins set tries=tries+1 where booking_id=p_booking; return 'That PIN does not match.'; end if;
  perform set_config('app.sys','1',true);
  update public.bookings set checked_in_at=now() where id=p_booking;
  perform set_config('app.sys','',true);
  return '';
end $$;
revoke all on function public.check_in_v2(uuid,text) from public, anon;
grant execute on function public.check_in_v2(uuid,text) to authenticated;
-- 3. Studio owners cannot rewrite a customer's booking.
create or replace function public.guard_owner() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null or public.is_admin() or coalesce(current_setting('app.sys',true),'')='1' or old.user_id=auth.uid() then return new; end if;
  if (new.user_id,new.studio_id,new.hours,new.coupon_code,new.customer_note,new.booking_date,new.time_slot,new.price)
     is distinct from (old.user_id,old.studio_id,old.hours,old.coupon_code,old.customer_note,old.booking_date,old.time_slot,old.price) then
    raise exception 'A studio cannot change the details of a customer booking.'; end if;
  if new.status is distinct from old.status and old.status in ('cancelled','declined','completed') then raise exception 'That booking is closed.'; end if;
  if new.status is distinct from old.status and new.status='completed' and (old.booking_date+old.time_slot::time) > (now() at time zone 'Asia/Kolkata') then
    raise exception 'A session cannot be completed before it starts.'; end if;
  return new;
end $$;
create trigger bookings_zzz_owner before update on public.bookings for each row execute function public.guard_owner();
-- 4. No reviewing your own studio; only the founder deletes studios; new profiles cannot pick a role.
create policy no_self_review on public.reviews as restrictive for insert to public with check (not public.is_staff(studio_id) and not exists(select 1 from public.studios s where s.id=studio_id and s.owner_id=auth.uid()));
create policy founder_delete_only on public.studios as restrictive for delete to public using (public.is_admin());
create policy no_role_claim on public.profiles as restrictive for insert to public with check (role='user' or public.is_admin());
-- 5. Owners can remove their own audio files.
create policy audio_delete on storage.objects for delete to authenticated using (bucket_id='studio-audio' and exists(select 1 from public.studios s where s.id::text=(storage.foldername(name))[1] and (s.owner_id=auth.uid() or public.is_admin())));
-- 6. Staff hear about cancellations and moves.
create or replace function public.notify_staff_change() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if (new.status='cancelled' and old.status<>'cancelled') or new.booking_date<>old.booking_date or new.time_slot<>old.time_slot then
    insert into public.notifications(user_id,title,body)
    select t.user_id, case when new.status='cancelled' then 'Booking cancelled' else 'Booking rescheduled' end, s.title||' · '||new.booking_date||' · '||new.time_slot
    from public.studio_staff t join public.studios s on s.id=t.studio_id where t.studio_id=new.studio_id and t.user_id is distinct from auth.uid();
  end if;
  return null;
end $$;
create trigger bookings_notify_staff after update on public.bookings for each row execute function public.notify_staff_change();
