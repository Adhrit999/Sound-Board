-- Notifications: tell founders about support messages and applications, tell owners about reviews,
-- notify only staff who can act (editor, manager), and clear old notifications.
begin;

create or replace function public.notify_founders_feedback() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  insert into public.notifications(user_id, title, body)
  select id,
    case when new.message = 'ACCOUNT DELETION REQUEST' then 'Account deletion request' else 'New support message' end,
    'Open your Founder workspace, then Support.'
  from public.profiles where role = 'founder';
  return null;
end $$;
drop trigger if exists notify_founders_feedback on public.feedback;
create trigger notify_founders_feedback after insert on public.feedback
  for each row execute function public.notify_founders_feedback();

create or replace function public.notify_founders_application() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  insert into public.notifications(user_id, title, body)
  select id, 'New studio application', 'Open your Founder workspace, then Applications.'
  from public.profiles where role = 'founder';
  return null;
end $$;
drop trigger if exists notify_founders_application on public.studio_applications;
create trigger notify_founders_application after insert on public.studio_applications
  for each row execute function public.notify_founders_application();

create or replace function public.notify_owner_review() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  insert into public.notifications(user_id, title, body)
  select s.owner_id, 'New review', s.title || ' · ' || new.rating || ' out of 5'
  from public.studios s where s.id = new.studio_id and s.owner_id is not null;
  return null;
end $$;
drop trigger if exists notify_owner_review on public.reviews;
create trigger notify_owner_review after insert on public.reviews
  for each row execute function public.notify_owner_review();

revoke all on function public.notify_founders_feedback(), public.notify_founders_application(), public.notify_owner_review() from public, anon, authenticated;

-- Viewer staff can only read, so they are no longer notified.
do $$
declare f record; d text;
begin
  for f in select * from (values
    ('notify_waitlist_and_staff', 'where t.studio_id = new.studio_id;', 'where t.studio_id = new.studio_id and t.role in (''editor'',''manager'');'),
    ('notify_staff_change', 'where t.studio_id=new.studio_id and', 'where t.studio_id=new.studio_id and t.role in (''editor'',''manager'') and'),
    ('send_message', 'where not studio_side and t.studio_id=b.studio_id', 'where not studio_side and t.studio_id=b.studio_id and t.role in (''editor'',''manager'')')
  ) v(name, old, new) loop
    d := pg_get_functiondef(('public.' || f.name)::regproc);
    if position(f.new in d) > 0 then continue; end if;
    if position(f.old in d) = 0 then raise exception '% not patched', f.name; end if;
    execute replace(d, f.old, f.new);
  end loop;
end $$;

-- Every night: read notifications go after 7 days, everything after 30.
select cron.schedule('notification-cleanup', '30 20 * * *',
  $job$delete from public.notifications where (read and created_at < now() - interval '7 days') or created_at < now() - interval '30 days'$job$);

-- Support messages already waiting, so they are not missed.
insert into public.notifications(user_id, title, body)
select p.id, 'Support messages waiting', 'Open your Founder workspace, then Support.'
from public.profiles p
where p.role = 'founder' and exists (select 1 from public.feedback where not resolved);

commit;
