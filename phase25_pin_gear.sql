alter table public.bookings add column if not exists checkin_pin text;
alter table public.studios add column if not exists gear_tags text[] not null default '{}';
create or replace function public.booking_pin() returns trigger language plpgsql set search_path=public as $$
begin
  new.checkin_pin := case when tg_op='UPDATE' then old.checkin_pin end;
  if new.status='confirmed' and new.checkin_pin is null then new.checkin_pin := lpad(floor(random()*10000)::int::text,4,'0'); end if;
  return new;
end $$;
drop trigger if exists bookings_zz_pin on public.bookings;
create trigger bookings_zz_pin before insert or update on public.bookings for each row execute function public.booking_pin();
update public.bookings set status=status where status='confirmed';
do $$ begin
  if exists (select 1 from public.bookings where status='confirmed' and checkin_pin !~ '^[0-9]{4}$' or status='confirmed' and checkin_pin is null) then raise exception 'pin check failed'; end if;
end $$;
