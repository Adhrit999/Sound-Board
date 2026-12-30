-- Studio checks a customer in with their PIN. Applied 30 Dec 2026.
alter table public.bookings add column if not exists checked_in_at timestamptz;
create or replace function public.guard_checkin() returns trigger language plpgsql set search_path=public as $$
begin
  if coalesce(current_setting('app.sys', true),'') <> '1' and (
     (tg_op='INSERT' and new.checked_in_at is not null) or (tg_op='UPDATE' and new.checked_in_at is distinct from old.checked_in_at)) then
    raise exception 'Check-in needs the customer PIN.';
  end if;
  return new;
end $$;
create or replace trigger bookings_guard_checkin before insert or update on public.bookings for each row execute function public.guard_checkin();
create or replace function public.check_in(p_booking uuid, p_pin text) returns void language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not (coalesce(public.manages(b.studio_id),false) or coalesce(public.is_staff(b.studio_id),false)) then
    raise exception 'You cannot check in this booking.'; end if;
  if b.status <> 'confirmed' or b.booking_date <> (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'Only confirmed sessions for today can be checked in.'; end if;
  if b.checked_in_at is not null then raise exception 'Already checked in.'; end if;
  if b.checkin_pin::text is distinct from trim(p_pin) then raise exception 'That PIN does not match.'; end if;
  perform set_config('app.sys','1',true);
  update public.bookings set checked_in_at=now() where id=p_booking;
  perform set_config('app.sys','',true);
end $$;
revoke all on function public.check_in(uuid,text) from public, anon;
grant execute on function public.check_in(uuid,text) to authenticated;
