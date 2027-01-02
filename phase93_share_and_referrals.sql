-- Phase 93: studio share links and 5% friend referrals. Already applied live.
create or replace function public.fill_slug() returns trigger language plpgsql set search_path to 'public' as $$
begin
  if coalesce(new.slug,'') = '' then
    new.slug := trim(both '-' from regexp_replace(lower(new.title),'[^a-z0-9]+','-','g')) || '-' || left(new.id::text,4);
  end if; return new;
end $$;
drop trigger if exists fill_slug on public.studios;
create trigger fill_slug before insert or update on public.studios for each row execute function public.fill_slug();
update public.studios set slug = slug where coalesce(slug,'') = '';

alter table public.profiles add column if not exists referral_code text not null default 'SB-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
create unique index if not exists profiles_referral_code on public.profiles(referral_code);
create or replace function public.keep_referral_code() returns trigger language plpgsql set search_path to 'public' as $$
begin if auth.uid() is not null then new.referral_code := old.referral_code; end if; return new; end $$;
drop trigger if exists keep_referral_code on public.profiles;
create trigger keep_referral_code before update on public.profiles for each row execute function public.keep_referral_code();

alter table public.bookings add column if not exists referral_code text, add column if not exists discount_type text, add column if not exists referral_of uuid;

create or replace function public.booking_referral() returns trigger language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare ref uuid; reward uuid; offer numeric; extra numeric;
begin
  if tg_op = 'UPDATE' then
    if current_setting('app.sys',true) = '1' then return new; end if;
    new.referral_code := old.referral_code; new.discount_type := old.discount_type; new.referral_of := old.referral_of;
    if new.discount_type is null or (new.booking_date = old.booking_date and new.time_slot = old.time_slot and new.hours = old.hours) then return new; end if;
  else
    new.discount_type := null; new.referral_of := null;
    new.referral_code := nullif(upper(trim(new.referral_code)),'');
    perform pg_advisory_xact_lock(hashtext('ref' || new.user_id::text));
    if new.referral_code is not null then
      select id into ref from public.profiles where referral_code = new.referral_code;
      if ref is null then raise exception 'That referral code does not exist.'; end if;
      if ref = new.user_id then raise exception 'You cannot use your own referral code.'; end if;
      if exists (select 1 from public.bookings where user_id = new.user_id and status not in ('cancelled','declined')) then
        raise exception 'Referral codes are for your first booking only.'; end if;
    end if;
    if new.series_id is not null then return new; end if;
    if new.referral_code is null then
      select f.id into reward from public.bookings f join public.profiles p on p.referral_code = f.referral_code
       where p.id = new.user_id and f.checked_in_at is not null
         and not exists (select 1 from public.bookings u where u.referral_of = f.id and u.status not in ('cancelled','declined'))
       order by f.checked_in_at limit 1;
      if reward is null then return new; end if;
    end if;
  end if;
  extra := coalesce(public.addons_sum(new.addons),0);
  offer := round(public.booking_price(new.studio_id, new.time_slot, new.hours, null, false) * 0.95) + extra;
  if offer < new.price then
    new.price := offer; new.coupon_code := null;
    if tg_op = 'INSERT' then
      new.discount_type := case when new.referral_code is null then 'referral_reward' else 'referral_friend' end;
      new.referral_of := reward;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists bookings_zz_referral on public.bookings;
create trigger bookings_zz_referral before insert or update on public.bookings for each row execute function public.booking_referral();

create or replace function public.my_referral() returns json language sql stable security definer set search_path to 'public','pg_temp' as $$
  select json_build_object('code', p.referral_code,
    'first', not exists (select 1 from public.bookings b where b.user_id = p.id and b.status not in ('cancelled','declined')),
    'rewards', (select count(*) from public.bookings f where f.referral_code = p.referral_code and f.checked_in_at is not null
       and not exists (select 1 from public.bookings u where u.referral_of = f.id and u.status not in ('cancelled','declined'))))
  from public.profiles p where p.id = auth.uid();
$$;
revoke all on function public.my_referral() from public, anon;
grant execute on function public.my_referral() to authenticated;
