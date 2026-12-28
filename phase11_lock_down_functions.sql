-- Phase 11. Already applied to the live project.
do $$ declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p where p.pronamespace='public'::regnamespace and p.prosecdef
      and (p.proname like 'admin\_%' or p.proname in ('dashboard_bookings','send_announcement','studio_all_bookings','studio_booking_count','studio_peak_hours','studio_pending_bookings','studio_revenue','studio_top_customers'))
  loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p where p.pronamespace='public'::regnamespace and p.prosecdef
      and p.prorettype in ('trigger'::regtype, 'event_trigger'::regtype)
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;
alter function public.touch_updated_at() set search_path = public;
