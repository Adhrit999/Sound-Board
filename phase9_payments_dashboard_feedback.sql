-- Phase 9. Already applied to the live project.
alter table public.bookings
  add column if not exists payment_status text not null default 'unpaid' check (payment_status in ('unpaid','paid','refunded')),
  add column if not exists payment_order_id text,
  add column if not exists payment_id text,
  add column if not exists paid_at timestamptz;

create or replace function public.guard_payment()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.is_admin() or exists (
      select 1 from public.studios s where s.id = new.studio_id and s.owner_id = auth.uid()) then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.payment_status := 'unpaid'; new.payment_order_id := null; new.payment_id := null; new.paid_at := null;
  elsif (new.payment_status, new.payment_order_id, new.payment_id, new.paid_at)
      is distinct from (old.payment_status, old.payment_order_id, old.payment_id, old.paid_at) then
    raise exception 'Payment details can only be set by the payment system.';
  end if;
  return new;
end; $$;
drop trigger if exists bookings_guard_payment on public.bookings;
create trigger bookings_guard_payment before insert or update on public.bookings
  for each row execute function public.guard_payment();

create or replace function public.dashboard_bookings(p_studio_id uuid default null)
returns table (id uuid, studio text, customer text, booking_date date, time_slot text, price numeric, status text, payment_status text)
language sql stable security definer set search_path = public as $$
  select b.id, s.title::text, coalesce(nullif(p.full_name,''), 'Musician')::text, b.booking_date, b.time_slot::text, b.price::numeric, b.status::text, b.payment_status
  from public.bookings b join public.studios s on s.id = b.studio_id join public.profiles p on p.id = b.user_id
  where (p_studio_id is null or b.studio_id = p_studio_id)
    and (public.is_admin() or (p_studio_id is not null and s.owner_id = auth.uid()))
  order by b.booking_date desc, b.time_slot desc limit 1000;
$$;

create table if not exists public.feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  message text not null check (length(trim(message)) between 5 and 1000),
  created_at timestamptz not null default now());
alter table public.feedback enable row level security;
drop policy if exists "feedback: own insert" on public.feedback;
create policy "feedback: own insert" on public.feedback for insert with check (user_id = auth.uid());
drop policy if exists "feedback: founder read" on public.feedback;
create policy "feedback: founder read" on public.feedback for select using (public.is_admin());

create or replace function public.studio_ratings()
returns table (studio_id uuid, rating numeric, total bigint)
language sql stable security definer set search_path = public as $$
  select r.studio_id, round(avg(r.rating),1), count(*) from public.reviews r group by 1;
$$;

grant select, insert on public.feedback to authenticated;
grant all on public.feedback to service_role;
