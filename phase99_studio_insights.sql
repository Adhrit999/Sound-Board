-- Phase 99: 30-day studio insights. Already applied live, do not rerun.
create function public.studio_insights(p_studio uuid) returns json
language plpgsql stable security definer set search_path to 'public','pg_temp' as $$
declare today date := (now() at time zone 'Asia/Kolkata')::date; res json;
begin
  if auth.uid() is null or not public.session_ok() or not (coalesce(public.is_admin(), false)
      or exists (select 1 from public.studios where id = p_studio and owner_id = auth.uid())) then
    raise exception 'Only the studio owner can see these insights.';
  end if;
  with w as (select * from public.bookings where studio_id = p_studio and booking_date between today - 29 and today),
    done as (select * from w where status = 'completed'),
    people as (select user_id, count(*) n from done group by user_id)
  select json_build_object(
    'sessions', (select count(*) from done),
    'hours', (select coalesce(sum(hours), 0) from done),
    'repeat_pct', (select coalesce(round(100.0 * count(*) filter (where n > 1) / nullif(count(*), 0)), 0) from people),
    'peak_slot', (select time_slot from done group by time_slot order by count(*) desc, time_slot limit 1),
    'busiest_day', (select trim(to_char(booking_date, 'Day')) from done group by 1 order by count(*) desc, 1 limit 1),
    'cancelled', (select count(*) from w where status = 'cancelled'),
    'declined', (select count(*) from w where status = 'declined')) into res;
  return res;
end $$;
revoke execute on function public.studio_insights(uuid) from public, anon;
grant execute on function public.studio_insights(uuid) to authenticated;
