-- Phase 15. Already applied to the live project.
alter table public.studios add column if not exists slot_prices jsonb not null default '{}'::jsonb;
alter table public.studios drop constraint if exists studios_slot_prices_valid;
alter table public.studios add constraint studios_slot_prices_valid check (jsonb_typeof(slot_prices) = 'object'
  and not jsonb_path_exists(slot_prices, '$.* ? (@.type() != "number" || @ < 1 || @ > 100000)'));
alter table public.bookings add column if not exists coupon_code text;

create table if not exists public.coupons (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid references public.studios(id) on delete cascade,
  code text not null check (code ~ '^[A-Z0-9]{3,20}$'),
  percent int not null check (percent between 1 and 50),
  active boolean not null default true,
  expires date,
  created_at timestamptz not null default now());
create unique index if not exists coupons_code_once on public.coupons (code);
alter table public.coupons enable row level security;
drop policy if exists "coupons: manage" on public.coupons;
create policy "coupons: manage" on public.coupons for all
  using (public.is_admin() or exists (select 1 from public.studios s where s.id = studio_id and s.owner_id = auth.uid()))
  with check (public.is_admin() or exists (select 1 from public.studios s where s.id = studio_id and s.owner_id = auth.uid()));
grant select, insert, update on public.coupons to authenticated;
grant all on public.coupons to service_role;

create or replace function public.quote_booking(p_studio uuid, p_time text, p_hours int, p_code text default null)
returns numeric language plpgsql stable security definer set search_path = public as $$
declare v_base numeric; v_prices jsonb; v_total numeric := 0; v_pct int; i int;
begin
  if p_hours not between 1 and 4 or p_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Pick a valid time and length.'; end if;
  select price_per_hour, slot_prices into v_base, v_prices from public.studios where id = p_studio;
  for i in 0 .. p_hours - 1 loop
    v_total := v_total + coalesce((v_prices ->> to_char(p_time::time + make_interval(hours => i), 'HH24:MI'))::numeric, v_base);
  end loop;
  if coalesce(trim(p_code), '') <> '' then
    select percent into v_pct from public.coupons where code = upper(trim(p_code)) and active
      and (studio_id is null or studio_id = p_studio) and (expires is null or expires >= (now() at time zone 'Asia/Kolkata')::date);
    if v_pct is null then raise exception 'That code is not valid for this studio.'; end if;
    v_total := round(v_total * (100 - v_pct) / 100);
  end if;
  return v_total;
end; $$;
revoke execute on function public.quote_booking(uuid,text,int,text) from public, anon;
grant execute on function public.quote_booking(uuid,text,int,text) to authenticated;

create or replace function public.guard_booking()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or new.studio_id is distinct from old.studio_id or new.hours is distinct from old.hours then
    new.coupon_code := nullif(upper(trim(new.coupon_code)), '');
    new.price := public.quote_booking(new.studio_id, new.time_slot, new.hours, new.coupon_code);
  end if;
  if auth.uid() is null or public.is_admin() or exists (
      select 1 from public.studios s where s.id = new.studio_id and s.owner_id = auth.uid()) then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status is distinct from 'pending' then raise exception 'New bookings must be pending.'; end if;
  else
    if new.studio_id is distinct from old.studio_id or new.price is distinct from old.price or new.hours is distinct from old.hours
       or new.coupon_code is distinct from old.coupon_code or new.owner_note is distinct from old.owner_note then
      raise exception 'You cannot change that part of a booking.';
    end if;
    if old.status in ('completed','declined') or new.status not in ('pending','cancelled') then
      raise exception 'You can only reschedule or cancel a booking.';
    end if;
  end if;
  return new;
end; $$;
