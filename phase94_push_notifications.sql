-- Phase 94: alert choices, favourite-studio offers, PIN in reminders. Already applied live.
alter table public.profiles add column if not exists notify_prefs jsonb not null default '{}';

create or replace function public.set_notify_pref(p_key text, p_on boolean) returns void language sql security definer set search_path to 'public' as $$
  update public.profiles set notify_prefs = notify_prefs || jsonb_build_object(p_key, p_on) where id = auth.uid() and p_key in ('bookings','reminders','offers'); $$;

-- Switched off means no phone alert; the notice still shows in the app.
create or replace function public.mute_push() returns trigger language plpgsql security definer set search_path to 'public' as $$
declare k text := case when new.title in ('Session coming up','Your session starts within an hour') then 'reminders'
  when new.title = 'Offer at a favourite studio' then 'offers' else 'bookings' end;
begin
  if new.title = 'Your session starts within an hour' then new.body := new.body || ' · Keep your 4-digit PIN ready'; end if;
  if exists (select 1 from public.profiles where id = new.user_id and notify_prefs->>k = 'false') then new.pushed_at := now(); end if;
  return new;
end $$;
drop trigger if exists zz_mute_push on public.notifications;
create trigger zz_mute_push before insert on public.notifications for each row execute function public.mute_push();

-- One offer alert per studio per person per day.
create or replace function public.notify_favourite_offer() returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.active and new.for_user is null and new.studio_id is not null and (tg_op = 'INSERT' or not old.active) then
    insert into public.notifications(user_id, title, body)
    select f.user_id, 'Offer at a favourite studio', s.title || ' · ' || new.percent || '% off with code ' || new.code
    from public.favorites f join public.studios s on s.id = f.studio_id
    where f.studio_id = new.studio_id and s.status = 'published'
      and not exists (select 1 from public.notifications n where n.user_id = f.user_id and n.title = 'Offer at a favourite studio'
        and starts_with(n.body, s.title || ' · ') and n.created_at > now() - interval '1 day');
  end if;
  return null;
end $$;
drop trigger if exists notify_favourite_offer on public.coupons;
create trigger notify_favourite_offer after insert or update of active on public.coupons for each row execute function public.notify_favourite_offer();

create or replace function public.referral_ok(p_code text) returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.profiles where referral_code = upper(trim(p_code)) and id <> auth.uid()); $$;

revoke all on function public.set_notify_pref(text,boolean), public.referral_ok(text) from public, anon;
grant execute on function public.set_notify_pref(text,boolean), public.referral_ok(text) to authenticated;
