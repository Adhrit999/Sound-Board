-- ALREADY APPLIED to the live database. Kept in the repo as a record; do not run again.
create table public.banned_users (user_id uuid primary key references public.profiles(id) on delete cascade, banned_at timestamptz not null default now());
alter table public.banned_users enable row level security;
revoke all on public.banned_users from anon, authenticated;

create function public.block_banned() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null or not exists (select 1 from public.banned_users where user_id = auth.uid()) then return new; end if;
  if tg_table_name = 'bookings' and tg_op = 'UPDATE' then
    if new.status = 'cancelled' then return new; end if;
  end if;
  raise exception 'Your account is suspended. Contact Sound Board through Support.';
end $$;
revoke all on function public.block_banned() from public, anon, authenticated;

create trigger block_banned before insert or update on public.bookings for each row execute function public.block_banned();
create trigger block_banned before insert on public.booking_messages for each row execute function public.block_banned();
create trigger block_banned before insert on public.reviews for each row execute function public.block_banned();
create trigger block_banned before insert on public.waitlist for each row execute function public.block_banned();
create trigger block_banned before insert on public.studio_applications for each row execute function public.block_banned();

create function public.banned_ids() returns setof uuid language sql stable security definer set search_path=public as $$
  select user_id from public.banned_users where public.is_admin() $$;

create function public.admin_set_ban(p_user uuid, p_banned boolean) returns void language plpgsql security definer set search_path=public as $$
declare b record;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  if not p_banned then delete from public.banned_users where user_id = p_user; return; end if;
  if exists (select 1 from public.profiles where id = p_user and role = 'founder') then raise exception 'A founder cannot be banned.'; end if;
  insert into public.banned_users(user_id) values (p_user) on conflict do nothing;
  for b in select id from public.bookings where user_id = p_user and status in ('pending','confirmed')
      and (booking_date + time_slot::time) > (now() at time zone 'Asia/Kolkata') loop
    begin
      update public.bookings set status = 'cancelled' where id = b.id;
    exception when raise_exception then null;
    end;
  end loop;
end $$;
revoke all on function public.banned_ids(), public.admin_set_ban(uuid, boolean) from public, anon;
grant execute on function public.banned_ids(), public.admin_set_ban(uuid, boolean) to authenticated;
