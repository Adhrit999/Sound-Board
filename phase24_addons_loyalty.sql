create or replace function public.valid_addons(j jsonb) returns boolean language sql immutable as $$
  select jsonb_typeof(j)='array' and jsonb_array_length(j)<=10 and not exists (select 1 from jsonb_array_elements(j) a
    where coalesce(length(a->>'name') not between 1 and 40 or jsonb_typeof(a->'price')<>'number' or (a->>'price')::numeric not between 0 and 10000 or jsonb_typeof(a->'per_hour')<>'boolean', true)) $$;
alter table public.studios add column if not exists addons jsonb not null default '[]' check (public.valid_addons(addons));
alter table public.studios add column if not exists loyalty_enabled boolean not null default false;
alter table public.bookings add column if not exists addons jsonb not null default '[]';

create or replace function public.loyal_price(p_user uuid, p_studio uuid, p_time text, p_hours int) returns numeric language sql stable security definer set search_path=public as $$
  select round(public.booking_price(p_studio,p_time,p_hours,null,false) * (100 - case when not s.loyalty_enabled then 0 when c.n>=15 then 10 when c.n>=5 then 5 else 0 end) / 100)
  from public.studios s, (select count(*) n from public.bookings where user_id=p_user and studio_id=p_studio and status='completed') c where s.id=p_studio $$;
revoke all on function public.loyal_price(uuid,uuid,text,int) from public, anon, authenticated;
create or replace function public.addons_sum(j jsonb) returns numeric language sql immutable as $$ select coalesce(sum((a->>'amount')::numeric),0) from jsonb_array_elements(j) a $$;

create or replace function public.quote_booking(p_studio uuid, p_time text, p_hours int, p_code text default null) returns numeric language sql stable security definer set search_path=public as $$
  select least(public.booking_price(p_studio,p_time,p_hours,p_code,true), public.loyal_price(auth.uid(),p_studio,p_time,p_hours)) $$;
create or replace function public.quote_series(p_studio uuid, p_time text, p_hours int, p_weeks int, p_code text default null) returns numeric language sql stable security definer set search_path=public as $$
  select least(public.series_price(p_studio,p_time,p_hours,p_code,true), public.loyal_price(auth.uid(),p_studio,p_time,p_hours)) * p_weeks $$;
create or replace function public.quote_reschedule(p_booking uuid, p_time text) returns numeric language sql stable security definer set search_path=public as $$
  select least(case when b.series_id is null then public.booking_price(b.studio_id,p_time,b.hours,b.coupon_code,false) else public.series_price(b.studio_id,p_time,b.hours,b.coupon_code,false) end,
    public.loyal_price(b.user_id,b.studio_id,p_time,b.hours)) + public.addons_sum(b.addons)
  from public.bookings b where b.id=p_booking and b.user_id=auth.uid() $$;

create or replace function public.booking_extras() returns trigger language plpgsql security definer set search_path=public as $$
declare names jsonb; lp numeric;
begin
  if tg_op='UPDATE' then
    if current_setting('app.sys',true)='1' then return new; end if;
    new.addons := old.addons;
    if new.booking_date=old.booking_date and new.time_slot=old.time_slot and new.hours=old.hours then return new; end if;
  else
    names := coalesce(nullif(current_setting('app.addons',true),'')::jsonb, new.addons, '[]');
    select coalesce(jsonb_agg(a || jsonb_build_object('amount', (a->>'price')::numeric * case when (a->>'per_hour')::boolean then new.hours else 1 end)),'[]')
      into new.addons from public.studios s, jsonb_array_elements(s.addons) a where s.id=new.studio_id and names ? (a->>'name');
  end if;
  lp := public.loyal_price(new.user_id,new.studio_id,new.time_slot,new.hours);
  if lp < new.price then new.price := lp; if tg_op='INSERT' then new.coupon_code := null; end if; end if;
  new.price := new.price + public.addons_sum(new.addons);
  return new;
end $$;
drop trigger if exists bookings_zz_extras on public.bookings;
create trigger bookings_zz_extras before insert or update on public.bookings for each row execute function public.booking_extras();

-- Fewer than 2 weeks left after the customer cancels: the series discount comes off.
create or replace function public.series_drop() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid()=new.user_id and (select count(*) from public.bookings where series_id=new.series_id and status in ('pending','confirmed','completed'))<2 then
    perform set_config('app.sys','1',true);
    update public.bookings b set price = least(public.booking_price(b.studio_id,b.time_slot,b.hours,b.coupon_code,false), public.loyal_price(b.user_id,b.studio_id,b.time_slot,b.hours)) + public.addons_sum(b.addons)
      where b.series_id=new.series_id and b.status in ('pending','confirmed') and b.payment_status<>'paid' and b.payment_order_id is null;
    perform set_config('app.sys','',true);
  end if;
  return null;
end $$;
drop trigger if exists bookings_series_drop on public.bookings;
create trigger bookings_series_drop after update of status on public.bookings for each row when (new.status='cancelled' and new.series_id is not null) execute function public.series_drop();

create or replace function public.book_series_addons(p_studio uuid, p_date date, p_time text, p_hours int, p_weeks int, p_code text, p_note text, p_addons jsonb) returns setof public.bookings language plpgsql security definer set search_path=public as $$
begin
  perform set_config('app.addons', coalesce(p_addons,'[]')::text, true);
  return query select * from public.book_series(p_studio,p_date,p_time,p_hours,p_weeks,p_code,p_note);
  perform set_config('app.addons','',true);
end $$;
revoke all on function public.book_series_addons(uuid,date,text,int,int,text,text,jsonb) from public, anon;
grant execute on function public.book_series_addons(uuid,date,text,int,int,text,text,jsonb) to authenticated;

do $p$ declare d text; n text; begin
  d := pg_get_functiondef('public.guard_booking'::regproc);
  n := replace(d, 'staff := auth.uid() is null', 'if tg_op = ''UPDATE'' and current_setting(''app.sys'', true) = ''1'' then return new; end if;
  staff := auth.uid() is null');
  if n=d then raise exception 'patch failed'; end if; execute n;
end $p$;
