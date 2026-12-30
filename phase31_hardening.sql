-- Applied 30 Dec 2026 (live migrations phase31_hardening, phase32_default_hours). Do not run again.
create or replace function public.guard_slot_rules() returns trigger language plpgsql security definer set search_path=public as $$
declare s public.studios;
begin
  if auth.uid() is null or public.manages(new.studio_id) then return new; end if;
  if tg_op='UPDATE' and new.booking_date=old.booking_date and new.time_slot=old.time_slot then return new; end if;
  select * into s from public.studios where id=new.studio_id;
  if s.status<>'published' then raise exception 'This studio is not open for bookings.'; end if;
  if coalesce(cardinality(s.slots),0)>0 then
    if not new.time_slot = any(s.slots) then raise exception 'Pick one of the listed times.'; end if;
  elsif new.time_slot !~ '^(0[7-9]|1[0-9]|2[0-3]):00$' then raise exception 'Pick a time between 7 AM and 11 PM.'; end if;
  if new.booking_date > (now() at time zone 'Asia/Kolkata')::date + 180 then raise exception 'Bookings open up to 6 months ahead.'; end if;
  return new;
end $$;
create trigger bookings_slot_rules before insert or update on public.bookings for each row execute function public.guard_slot_rules();
create or replace function public.limit_page_views() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if (select count(*) from public.page_views where created_at>now()-interval '1 hour' and session_id=new.session_id)>=60
     or (select count(*) from public.page_views where created_at>now()-interval '1 hour')>=3000 then return null; end if;
  new.created_at := now();
  return new;
end $$;
create index if not exists page_views_recent on public.page_views(created_at);
create trigger page_views_limit before insert on public.page_views for each row execute function public.limit_page_views();
do $$ declare p record; begin for p in select policyname from pg_policies where schemaname='public' and tablename='reviews' and cmd='SELECT' loop execute format('drop policy %I on public.reviews', p.policyname); end loop; end $$;
create policy reviews_read_own on public.reviews for select using (user_id=auth.uid() or public.is_admin());
create or replace function public.reset_checkin(p_booking uuid) returns void language plpgsql security definer set search_path=public as $$
begin
  if not coalesce(public.is_admin(),false) then raise exception 'Founder only.'; end if;
  update public.booking_pins set tries=0 where booking_id=p_booking;
end $$;
revoke all on function public.reset_checkin(uuid) from public, anon;
grant execute on function public.reset_checkin(uuid) to authenticated;
alter function public.addons_sum set search_path=public;
alter function public.valid_addons set search_path=public;
do $$ declare f record; begin for f in select oid::regprocedure as n from pg_proc where pronamespace='public'::regnamespace and prorettype='trigger'::regtype loop execute format('revoke execute on function %s from public, anon, authenticated', f.n); end loop; end $$;
