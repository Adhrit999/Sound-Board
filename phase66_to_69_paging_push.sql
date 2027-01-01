-- ALREADY APPLIED to the live database. Kept in the repo as a record; do not run again.

-- phase66: no 1000-row cut, commission totals added up in the database
do $$
declare d text := pg_get_functiondef('public.dashboard_bookings'::regproc);
begin
  if position('order by b.booking_date desc, b.time_slot desc limit 1000;' in d) = 0 then raise exception 'dashboard_bookings not patched'; end if;
  execute replace(d, 'order by b.booking_date desc, b.time_slot desc limit 1000;', 'order by b.booking_date desc, b.time_slot desc, b.id;');
end $$;

create or replace function public.commission_summary()
returns table (studio_id uuid, period text, sales numeric, billable numeric)
language sql stable security definer set search_path=public as $$
  select b.studio_id,
    to_char(b.booking_date, 'YYYY-MM') || case when extract(day from b.booking_date) < 15 then '-01' else '-15' end,
    sum(b.price)::numeric,
    coalesce(sum(b.price) filter (where t.free_until is null or b.booking_date > t.free_until), 0)::numeric
  from public.bookings b
  left join lateral (select max(free_until) free_until from public.commission_terms c where c.studio_id = b.studio_id) t on true
  where b.status = 'completed' and public.manages(b.studio_id)
  group by 1, 2 order by 2 desc, 1 $$;
revoke all on function public.commission_summary() from public, anon;
grant execute on function public.commission_summary() to authenticated;

-- phase67: push alerts
create extension if not exists pg_net;
create table public.push_config (id int primary key default 1 check (id = 1), public_key text, private_key text, secret text not null default encode(extensions.gen_random_bytes(32), 'hex'));
alter table public.push_config enable row level security;
revoke all on public.push_config from anon, authenticated;
insert into public.push_config default values;
create table public.push_subscriptions (endpoint text primary key, user_id uuid not null references public.profiles(id) on delete cascade, p256dh text not null, auth text not null, created_at timestamptz not null default now());
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from anon, authenticated;
create function public.push_public_key() returns text language sql stable security definer set search_path=public as $$ select public_key from public.push_config where id = 1 $$;
create function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text) returns void language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  if p_endpoint !~ '^https://(fcm\.googleapis\.com|[a-z0-9.-]+\.push\.apple\.com|[a-z0-9.-]+\.push\.services\.mozilla\.com|[a-z0-9.-]+\.notify\.windows\.com)/' or length(p_endpoint) > 1000 or length(p_p256dh) > 200 or length(p_auth) > 100 then
    raise exception 'Unsupported push service.'; end if;
  insert into public.push_subscriptions(endpoint, user_id, p256dh, auth) values (p_endpoint, auth.uid(), p_p256dh, p_auth)
    on conflict (endpoint) do update set user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth;
  delete from public.push_subscriptions where user_id = auth.uid() and endpoint not in (select endpoint from public.push_subscriptions where user_id = auth.uid() order by created_at desc limit 10);
end $$;
revoke all on function public.push_public_key(), public.save_push_subscription(text,text,text) from public, anon;
grant execute on function public.push_public_key(), public.save_push_subscription(text,text,text) to authenticated;
alter table public.notifications add column pushed_at timestamptz;
update public.notifications set pushed_at = now();
create table public.booking_reminders (booking_id uuid not null references public.bookings(id) on delete cascade, kind text not null, starts timestamp not null, primary key (booking_id, kind, starts));
alter table public.booking_reminders enable row level security;
revoke all on public.booking_reminders from anon, authenticated;
create function public.queue_reminders() returns void language sql security definer set search_path=public as $$
  with due as (
    select b.id, b.user_id, b.booking_date, b.time_slot, s.title, (b.booking_date + b.time_slot::time) as starts
    from public.bookings b join public.studios s on s.id = b.studio_id
    where b.status = 'confirmed' and b.booking_date between (now() at time zone 'Asia/Kolkata')::date and (now() at time zone 'Asia/Kolkata')::date + 1
  ), added as (
    insert into public.booking_reminders(booking_id, kind, starts)
    select id, case when starts <= (now() at time zone 'Asia/Kolkata') + interval '1 hour' then 'hour' else 'day' end, starts from due
    where starts > (now() at time zone 'Asia/Kolkata') and starts <= (now() at time zone 'Asia/Kolkata') + interval '24 hours'
    on conflict do nothing returning booking_id, kind
  )
  insert into public.notifications(user_id, title, body, booking_id)
  select d.user_id, case a.kind when 'hour' then 'Your session starts within an hour' else 'Session coming up' end, d.title || ' · ' || d.booking_date || ' · ' || d.time_slot, d.id
  from added a join due d on d.id = a.booking_id $$;
create function public.claim_push() returns table (id uuid, title text, body text, endpoint text, p256dh text, auth text) language sql security definer set search_path=public as $$
  with n as (update public.notifications set pushed_at = now() where pushed_at is null returning notifications.id, notifications.user_id, notifications.title, notifications.body, notifications.created_at)
  select n.id, n.title, n.body, s.endpoint, s.p256dh, s.auth from n join public.push_subscriptions s on s.user_id = n.user_id where n.created_at > now() - interval '1 hour' $$;
revoke all on function public.queue_reminders(), public.claim_push() from public, anon, authenticated;
grant execute on function public.claim_push() to service_role;

-- phase68: schedules
select cron.schedule('session-reminders', '*/5 * * * *', 'select public.queue_reminders()');
select cron.schedule('send-push', '* * * * *', $job$
  select net.http_post(url := 'https://jolbbqojlfbfkehvvana.supabase.co/functions/v1/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', (select secret from public.push_config where id = 1)),
    body := '{}'::jsonb)
$job$);

-- phase69: let the sender read its settings
grant select, update on public.push_config to service_role;
grant select, delete on public.push_subscriptions to service_role;
