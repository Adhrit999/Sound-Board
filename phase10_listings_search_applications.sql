-- Phase 10. Already applied to the live project.
create or replace function public.studio_listings()
returns table (id uuid, title text, description text, address text, price numeric, services text[], genres text[], verified boolean, lat double precision, lng double precision, cover text)
language sql stable security definer set search_path = public, extensions as $$
  select s.id, s.title::text, s.description::text, s.address::text, s.price_per_hour::numeric, s.services::text[], s.genres::text[], s.verified,
    st_y(s.location::geometry), st_x(s.location::geometry),
    coalesce(s.cover_photo_url, (select p.url from public.studio_photos p where p.studio_id = s.id limit 1))::text
  from public.studios s where s.status = 'published';
$$;

create or replace function public.available_studios(p_date date, p_time text)
returns setof uuid language sql stable security definer set search_path = public as $$
  select s.id from public.studios s
  where s.status = 'published' and (p_date + p_time::time) > (now() at time zone 'Asia/Kolkata')
    and not exists (select 1 from public.bookings b where b.studio_id = s.id and b.booking_date = p_date and b.time_slot = p_time and b.status in ('pending','confirmed'))
    and not exists (select 1 from public.studio_blocked_slots x where x.studio_id = s.id and x.blocked_date = p_date
      and (x.start_time is null or x.end_time is null or (p_time::time >= x.start_time and p_time::time < x.end_time)));
$$;

create table if not exists public.studio_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() unique references public.profiles(id) on delete cascade,
  studio_name text not null check (length(trim(studio_name)) between 2 and 80),
  area text not null check (length(trim(area)) between 2 and 120),
  phone text not null check (length(trim(phone)) between 7 and 20),
  status text not null default 'new' check (status in ('new','approved','rejected')),
  created_at timestamptz not null default now());
alter table public.studio_applications enable row level security;
drop policy if exists "apps: own insert" on public.studio_applications;
create policy "apps: own insert" on public.studio_applications for insert with check (user_id = auth.uid() and status = 'new');
drop policy if exists "apps: founder all" on public.studio_applications;
create policy "apps: founder all" on public.studio_applications for all using (public.is_admin()) with check (public.is_admin());
grant select, insert, update on public.studio_applications to authenticated;
grant all on public.studio_applications to service_role;
