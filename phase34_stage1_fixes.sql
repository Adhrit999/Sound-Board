-- Stage 1 fixes.
-- 1. A booking with no PIN row can no longer be checked in by sending an empty PIN.
create or replace function public.check_in_v2(p_booking uuid, p_pin text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; p public.booking_pins;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not (coalesce(public.manages(b.studio_id),false) or coalesce(public.is_staff(b.studio_id),false)) then return 'You cannot check in this booking.'; end if;
  if b.status<>'confirmed' or b.booking_date<>(now() at time zone 'Asia/Kolkata')::date then return 'Only confirmed sessions for today can be checked in.'; end if;
  if b.checked_in_at is not null then return 'Already checked in.'; end if;
  select * into p from public.booking_pins where booking_id=p_booking;
  if p.booking_id is null or coalesce(trim(p_pin),'')='' then return 'That PIN does not match.'; end if;
  if p.tries>=5 then return 'Too many wrong PINs. Contact Sound Board.'; end if;
  if p.pin is distinct from trim(p_pin) then update public.booking_pins set tries=tries+1 where booking_id=p_booking; return 'That PIN does not match.'; end if;
  perform set_config('app.sys','1',true);
  update public.bookings set checked_in_at=now() where id=p_booking;
  perform set_config('app.sys','',true);
  return '';
end $$;
-- 2. Announcements need a real title and message.
create or replace function public.send_announcement(p_title text, p_body text)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only the founder can send announcements.'; end if;
  if coalesce(p_title,'') !~ '\S' or length(p_title) > 80 or coalesce(p_body,'') !~ '\S' or length(p_body) > 500 then
    raise exception 'Add a title (up to 80 characters) and a message up to 500.';
  end if;
  insert into public.notifications (user_id, title, body) select id, trim(p_title), trim(p_body) from public.profiles;
  get diagnostics n = row_count;
  return n;
end; $$;
-- 3. Gear can only be chosen from the app's list, so it cannot carry code into a page.
alter table public.studios add constraint studios_gear_known check (gear_tags <@ array['Drum kit','Double bass pedal','Tube amps','Bass rig','Condenser mics','8+ channel interface','AC','Soundproofing']::text[]);
