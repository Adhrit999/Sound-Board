-- Applied 30 Dec 2026. Do not run again.
create table public.commission_payments(studio_id uuid not null references public.studios(id), period date not null, amount numeric not null check (amount>=0), received_at timestamptz not null default now(), primary key(studio_id,period));
create table public.commission_terms(studio_id uuid primary key references public.studios(id), free_until date not null);
alter table public.commission_payments enable row level security;
alter table public.commission_terms enable row level security;
revoke all on public.commission_payments, public.commission_terms from anon, authenticated;
grant select, insert, update, delete on public.commission_payments, public.commission_terms to authenticated;
create policy founder_all on public.commission_payments for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy owner_read on public.commission_payments for select to authenticated using (exists(select 1 from public.studios s where s.id=studio_id and s.owner_id=auth.uid()));
create policy founder_all on public.commission_terms for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy owner_read on public.commission_terms for select to authenticated using (exists(select 1 from public.studios s where s.id=studio_id and s.owner_id=auth.uid()));
create or replace function public.guard_owner() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null or public.is_admin() or coalesce(current_setting('app.sys',true),'')='1' or old.user_id=auth.uid() then return new; end if;
  if (new.user_id,new.studio_id,new.hours,new.coupon_code,new.customer_note,new.booking_date,new.time_slot,new.price)
     is distinct from (old.user_id,old.studio_id,old.hours,old.coupon_code,old.customer_note,old.booking_date,old.time_slot,old.price) then
    raise exception 'A studio cannot change the details of a customer booking.'; end if;
  if new.status is distinct from old.status and old.status in ('cancelled','declined','completed') then raise exception 'That booking is closed.'; end if;
  if new.status is distinct from old.status and new.status='completed' and (old.booking_date+old.time_slot::time) > (now() at time zone 'Asia/Kolkata') then
    raise exception 'A session cannot be completed before it starts.'; end if;
  if new.status='cancelled' and old.status='confirmed' and (old.checked_in_at is not null or (old.booking_date+old.time_slot::time) <= (now() at time zone 'Asia/Kolkata')) then
    raise exception 'A session that has started cannot be cancelled. Contact Sound Board.'; end if;
  return new;
end $$;
