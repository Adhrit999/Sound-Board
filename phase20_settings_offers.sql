-- Phase 20. Founder settings, opt-in public offers, system health.
alter table public.coupons add column if not exists show_on_home boolean not null default false;
create table if not exists public.platform_settings (
  id int primary key default 1 check (id = 1),
  sample_banner boolean not null default true,
  support_email text check (support_email = '' or support_email ~ '^[^@[:space:]<>"'']+@[^@[:space:]<>"'']+\.[A-Za-z]{2,}$'));
insert into public.platform_settings (id) values (1) on conflict do nothing;
alter table public.platform_settings enable row level security;
drop policy if exists "settings: read" on public.platform_settings;
create policy "settings: read" on public.platform_settings for select using (true);
drop policy if exists "settings: founder update" on public.platform_settings;
create policy "settings: founder update" on public.platform_settings for update using (public.is_admin()) with check (public.is_admin());
revoke all on public.platform_settings from anon, authenticated;
grant select on public.platform_settings to anon, authenticated;
grant update on public.platform_settings to authenticated;

create or replace function public.public_offers()
returns table (code text, percent int, studio_id uuid, studio text) language sql stable security definer set search_path = public as $$
  select c.code, c.percent, c.studio_id, s.title::text from public.coupons c left join public.studios s on s.id = c.studio_id
  where c.show_on_home and c.active and (c.expires is null or c.expires >= (now() at time zone 'Asia/Kolkata')::date)
    and (c.max_uses is null or c.uses_count < c.max_uses) and (c.studio_id is null or s.status = 'published')
  order by c.percent desc limit 6 $$;
grant execute on function public.public_offers() to anon, authenticated;

create or replace function public.system_health()
returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  return (select json_build_object('last_run', d.start_time, 'status', d.status) from cron.job_run_details d join cron.job j on j.jobid = d.jobid
    where j.jobname = 'booking-housekeeping' order by d.start_time desc limit 1);
end $$;
revoke execute on function public.system_health() from public, anon;
grant execute on function public.system_health() to authenticated;
