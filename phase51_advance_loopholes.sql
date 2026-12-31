-- APPLIED to the live database. Do not run again.
alter table public.booking_advances add column ever_received boolean not null default false;
update public.booking_advances set ever_received=true where received_at is not null;
alter table public.chat_reports add column system boolean not null default false, add column resolved_by uuid, add column resolve_note text;
update public.chat_reports set system=true where body like 'Automatic check:%';
drop policy read_reports on public.chat_reports;
create policy read_reports on public.chat_reports for select to authenticated using (public.is_admin() or (reporter_id=auth.uid() and not system));

create function public.stamp_report() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if tg_op='INSERT' then
    if new.body like 'Automatic check:%' then new.system:=true; end if;
    return new;
  end if;
  new.booking_id:=old.booking_id; new.reporter_id:=old.reporter_id; new.body:=old.body; new.proof:=old.proof;
  new.about_studio:=old.about_studio; new.system:=old.system; new.created_at:=old.created_at;
  if old.resolved_at is not null then new.resolved_at:=old.resolved_at; new.resolved_by:=old.resolved_by; new.resolve_note:=old.resolve_note;
  elsif new.resolved_at is not null then new.resolved_at:=now(); new.resolved_by:=auth.uid(); end if;
  return new;
end $$;
create trigger stamp_report before insert or update on public.chat_reports for each row execute function public.stamp_report();
-- file_report refuses text starting like a system report, and system reports do not use up the daily limit.
do $d$ declare f text := pg_get_functiondef('public.file_report'::regproc); begin
  f := replace(f, 'where reporter_id=auth.uid() and created_at', 'where reporter_id=auth.uid() and not system and created_at');
  f := replace(f, 'perform pg_advisory_xact_lock', 'if trim(p_body) ilike ''Automatic check:%'' then return ''Please start your report differently.''; end if; perform pg_advisory_xact_lock');
  execute f;
end $d$;

create table public.advance_events(id bigint generated always as identity primary key, booking_id uuid not null, actor uuid, action text not null, data jsonb not null, at timestamptz not null default now());
alter table public.advance_events enable row level security;
revoke all on public.advance_events from anon, authenticated;
create function public.log_advance() returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into public.advance_events(booking_id,actor,action,data)
  values (case when tg_op='DELETE' then old.booking_id else new.booking_id end, auth.uid(), lower(tg_op), to_jsonb(case when tg_op='DELETE' then old else new end));
  return null;
end $$;
create trigger log_advance after insert or update or delete on public.booking_advances for each row execute function public.log_advance();

create function public.mark_ever_received() returns trigger language plpgsql set search_path=public as $$
begin
  if new.received_at is not null then new.ever_received:=true; new.never_received:=false; end if;
  if new.never_received and new.ever_received and new.utr is not null then raise exception 'This advance was already marked received.'; end if;
  return new;
end $$;
create trigger mark_ever_received before insert or update on public.booking_advances for each row execute function public.mark_ever_received();

create or replace function public.confirm_advance(p_booking uuid, p_action text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances; v_title text;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not (coalesce(public.manages(b.studio_id),false) or public.staff_can(b.studio_id,'manager')) then return 'Only the studio can do that.'; end if;
  if b.status not in ('pending','confirmed','completed') then return 'This booking is closed. Use Advances and refunds on Home.'; end if;
  select * into a from public.booking_advances where booking_id=p_booking;
  if a.refund_utr is not null then return 'A refund is already recorded.'; end if;
  if p_action='received' then
    if a.received_at is not null then return 'Already marked received.'; end if;
    insert into public.booking_advances(booking_id,amount,received_at) values (p_booking, round(b.price*0.5), now())
      on conflict (booking_id) do update set received_at=now();
    v_title:='Advance received';
  elsif p_action='undo' then
    if a.received_at is null then return 'Nothing to change. Reopen the booking.'; end if;
    if a.utr is null then delete from public.booking_advances where booking_id=p_booking;
    else update public.booking_advances set received_at=null where booking_id=p_booking; end if;
    insert into public.chat_reports(booking_id,reporter_id,about_studio,body,system) values (p_booking,b.user_id,true,'Automatic check: the studio marked an advance received, then undid it.',true);
    v_title:='Advance marked as not received';
  else return 'Unknown action.'; end if;
  insert into public.notifications(user_id,title,body) select b.user_id, v_title, s.title||' · '||b.booking_date||' · '||b.time_slot from public.studios s where s.id=b.studio_id;
  return '';
end $$;

create function public.guard_unconfirm() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if old.status='confirmed' and new.status='pending' and auth.uid() is not null and auth.uid()<>old.user_id and not public.is_admin() then
    raise exception 'A confirmed booking cannot be moved back to pending.';
  end if;
  return new;
end $$;
create trigger guard_unconfirm before update on public.bookings for each row execute function public.guard_unconfirm();

create or replace function public.record_cancel() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if old.status='confirmed' and new.status in ('cancelled','declined') then
    insert into public.booking_cancels(booking_id) values (new.id) on conflict do nothing;
    if not exists(select 1 from public.booking_advances where booking_id=new.id) then
      insert into public.notifications(user_id,title,body) values (new.user_id,'Did you pay an advance?','If you did, add the reference within 7 days under Home, Advances and refunds.');
    end if;
  end if;
  return new;
end $$;
-- No longer depends on the studio keeping its UPI ID or on what it marked as paid.
create or replace function public.my_late_advances() returns table(booking_id uuid, studio text, booking_date date, time_slot text, amount numeric)
language sql stable security definer set search_path=public as $$
  select b.id, s.title::text, b.booking_date, b.time_slot::text, round(b.price*0.5)::numeric
  from public.booking_cancels c join public.bookings b on b.id=c.booking_id join public.studios s on s.id=b.studio_id
  where b.user_id=auth.uid() and c.at > now()-interval '7 days' and b.price>0
    and not exists(select 1 from public.booking_advances a where a.booking_id=b.id)
$$;

create function public.guard_studio_delete() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if exists(select 1 from public.booking_advances a join public.bookings b on b.id=a.booking_id where b.studio_id=old.id and a.refund_ok is distinct from true and not a.never_received
      and (b.status in ('cancelled','declined') or (b.status in ('pending','confirmed') and b.booking_date >= (now() at time zone 'Asia/Kolkata')::date))) then
    raise exception 'This studio still has customer advances to settle.';
  end if;
  return old;
end $$;
create trigger guard_studio_delete before delete on public.studios for each row execute function public.guard_studio_delete();

create function public.report_details(p_id bigint) returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('Booking', b.id, 'Session', b.booking_date||' '||b.time_slot, 'Booking status', b.status, 'Price', b.price,
    'Studio', s.title, 'Customer', coalesce(to_jsonb(p)->>'email', to_jsonb(p)->>'username', b.user_id::text),
    'Payment reference', a.utr, 'Refund reference', a.refund_utr, 'Customer got refund', a.refund_ok,
    'Resolution', r.resolve_note,
    'History', (select jsonb_agg(to_char(e.at at time zone 'Asia/Kolkata','DD Mon HH24:MI')||' '||e.action||' by '||case when e.actor is null then 'system' when e.actor=b.user_id then 'customer' else 'studio or founder' end
        ||': received='||(e.data->>'received_at' is not null)||', refund='||coalesce(e.data->>'refund_utr','none')||', never='||coalesce(e.data->>'never_received','false') order by e.id) from public.advance_events e where e.booking_id=b.id))
  from public.chat_reports r join public.bookings b on b.id=r.booking_id join public.studios s on s.id=b.studio_id
  left join public.profiles p on p.id=b.user_id left join public.booking_advances a on a.booking_id=b.id
  where r.id=p_id and public.is_admin()
$$;
revoke all on function public.stamp_report(), public.log_advance(), public.mark_ever_received(), public.guard_unconfirm(), public.guard_studio_delete(), public.report_details(bigint) from public, anon, authenticated;
grant execute on function public.report_details(bigint) to authenticated;
grant update (resolved_at, resolve_note) on public.chat_reports to authenticated;
