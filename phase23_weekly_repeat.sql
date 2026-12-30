-- Weekly repeat bookings (2 or 4 weeks) with an optional studio discount.
alter table public.studios add column if not exists recurring_discount_pct int not null default 0 check (recurring_discount_pct between 0 and 25);
alter table public.bookings add column if not exists series_id uuid;

-- One week of a series: the better of the coupon price and the series discount, never both.
create or replace function public.series_price(p_studio uuid, p_time text, p_hours int, p_code text, strict_code boolean)
returns numeric language sql stable security definer set search_path = public as $$
  select least(public.booking_price(p_studio, p_time, p_hours, p_code, strict_code),
    round(public.booking_price(p_studio, p_time, p_hours, null, false) * (100 - s.recurring_discount_pct) / 100))
  from public.studios s where s.id = p_studio $$;
revoke all on function public.series_price(uuid,text,int,text,boolean) from public, anon, authenticated;

create or replace function public.quote_series(p_studio uuid, p_time text, p_hours int, p_weeks int, p_code text default null)
returns numeric language sql stable security definer set search_path = public as $$
  select public.series_price(p_studio, p_time, p_hours, p_code, true) * p_weeks $$;
revoke all on function public.quote_series(uuid,text,int,int,text) from public, anon;
grant execute on function public.quote_series(uuid,text,int,int,text) to authenticated;

create or replace function public.quote_reschedule(p_booking uuid, p_time text)
returns numeric language sql stable security definer set search_path = public as $$
  select case when b.series_id is null then public.booking_price(b.studio_id, p_time, b.hours, b.coupon_code, false)
    else public.series_price(b.studio_id, p_time, b.hours, b.coupon_code, false) end
  from public.bookings b where b.id = p_booking and b.user_id = auth.uid() $$;

-- Patch the existing rules in place so nothing else in them changes.
do $patch$
declare d text; n text;
begin
  d := pg_get_functiondef('public.guard_booking'::regproc);
  n := replace(d, 'if not staff and new.status is distinct from ''pending'' then',
    'if new.series_id is distinct from nullif(current_setting(''app.series'', true), '''')::uuid then new.series_id := null; end if;
    if new.series_id is not null then
      if public.series_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, true) < new.price or new.coupon_code is null then
        new.price := public.series_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, true); new.coupon_code := null;
      end if;
    end if;
    if not staff and new.status is distinct from ''pending'' then');
  if n = d then raise exception 'patch 1 failed'; end if; d := n;
  n := replace(d, '-- Studio staff may only', 'if new.series_id is distinct from old.series_id then raise exception ''You cannot change that part of a booking.''; end if;
  -- Studio staff may only');
  if n = d then raise exception 'patch 2 failed'; end if; d := n;
  n := replace(d, 'new.price := public.booking_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, false);',
    'new.price := case when new.series_id is null then public.booking_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, false) else public.series_price(new.studio_id, new.time_slot, new.hours, new.coupon_code, false) end;');
  if n = d then raise exception 'patch 3 failed'; end if; execute n;

  d := pg_get_functiondef('public.limit_rows'::regproc);
  n := replace(d, 'select count(*) from public.bookings b where', 'select count(distinct coalesce(b.series_id, b.id)) from public.bookings b where (new.series_id is null or b.series_id is distinct from new.series_id) and');
  if n = d then raise exception 'patch 4 failed'; end if; execute n;
end $patch$;

create or replace function public.book_series(p_studio uuid, p_date date, p_time text, p_hours int, p_weeks int, p_code text default null, p_note text default null)
returns setof public.bookings language plpgsql security definer set search_path = public as $$
declare v_id uuid := gen_random_uuid(); r public.bookings; d date; i int;
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  if p_weeks is null or p_weeks not in (2, 4) then raise exception 'Repeat for 2 or 4 weeks.'; end if;
  perform pg_advisory_xact_lock(hashtext('series' || auth.uid()::text));
  if exists (select 1 from public.bookings where user_id = auth.uid() and series_id is not null and status in ('pending','confirmed')
      and booking_date >= (now() at time zone 'Asia/Kolkata')::date) then
    raise exception 'You already have a weekly series running. Finish or cancel it first.';
  end if;
  perform set_config('app.series', v_id::text, true);
  for i in 0 .. p_weeks - 1 loop
    d := p_date + 7 * i;
    begin
      insert into public.bookings (studio_id, user_id, booking_date, time_slot, hours, price, status, coupon_code, customer_note, series_id)
      values (p_studio, auth.uid(), d, p_time, p_hours, 0, 'pending', p_code, left(nullif(trim(p_note), ''), 200), v_id) returning * into r;
    exception when raise_exception then raise exception '%: %', to_char(d, 'DD Mon'), sqlerrm;
    end;
    return next r;
  end loop;
  perform set_config('app.series', '', true);
end $$;
revoke all on function public.book_series(uuid,date,text,int,int,text,text) from public, anon;
grant execute on function public.book_series(uuid,date,text,int,int,text,text) to authenticated;
