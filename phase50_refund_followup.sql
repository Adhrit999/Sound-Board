-- APPLIED to the live database. Do not run again.
create table public.booking_cancels(booking_id uuid primary key references public.bookings(id) on delete cascade, at timestamptz not null default now());
alter table public.booking_cancels enable row level security;
revoke all on public.booking_cancels from anon, authenticated;
alter table public.booking_advances add column nudged_at timestamptz, add column unpaid_flagged_at timestamptz, add column silent_flagged_at timestamptz;
create unique index booking_advances_refund_utr_key on public.booking_advances(refund_utr);

create function public.record_cancel() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if old.status='confirmed' and new.status in ('cancelled','declined') then
    insert into public.booking_cancels(booking_id) values (new.id) on conflict do nothing;
    if new.payment_status is distinct from 'paid' and exists(select 1 from public.studio_upi where studio_id=new.studio_id)
       and not exists(select 1 from public.booking_advances where booking_id=new.id) then
      insert into public.notifications(user_id,title,body) values (new.user_id,'Did you pay an advance?',
        'If you did, add the reference within 7 days under Home, Advances and refunds.');
    end if;
  end if;
  return new;
end $$;
create trigger record_cancel after update on public.bookings for each row execute function public.record_cancel();

create function public.my_late_advances() returns table(booking_id uuid, studio text, booking_date date, time_slot text, amount numeric)
language sql stable security definer set search_path=public as $$
  select b.id, s.title::text, b.booking_date, b.time_slot::text, round(b.price*0.5)::numeric
  from public.booking_cancels c join public.bookings b on b.id=c.booking_id join public.studios s on s.id=b.studio_id
  join public.studio_upi u on u.studio_id=b.studio_id
  where b.user_id=auth.uid() and c.at > now()-interval '7 days' and b.payment_status is distinct from 'paid'
    and not exists(select 1 from public.booking_advances a where a.booking_id=b.id)
$$;

create function public.late_advance(p_booking uuid, p_utr text) returns text language plpgsql security definer set search_path=public as $$
declare r record; v_owner uuid;
begin
  perform 1 from public.bookings where id=p_booking for update;
  select * into r from public.my_late_advances() m where m.booking_id=p_booking;
  if r.booking_id is null then return 'This booking cannot take an advance reference.'; end if;
  if coalesce(trim(p_utr),'') !~ '^[0-9]{12}$' then return 'Enter the 12-digit UPI reference number (UTR).'; end if;
  begin
    insert into public.booking_advances(booking_id, amount, utr) values (p_booking, r.amount, trim(p_utr));
  exception when unique_violation then return 'That reference number was already used.'; end;
  select s.owner_id into v_owner from public.bookings b join public.studios s on s.id=b.studio_id where b.id=p_booking;
  if v_owner is not null then insert into public.notifications(user_id,title,body) values (v_owner,'Advance to return', r.studio||' · '||r.booking_date||' · '||r.time_slot); end if;
  return '';
end $$;

create function public.flag_repeat_never() returns trigger language plpgsql security definer set search_path=public as $$
declare n int;
begin
  if new.never_received and not old.never_received then
    select count(*) into n from public.booking_advances a join public.bookings b on b.id=a.booking_id
      where a.never_received and a.claimed_at > now()-interval '90 days'
        and b.studio_id=(select studio_id from public.bookings where id=new.booking_id);
    if n >= 2 then
      insert into public.chat_reports(booking_id,reporter_id,about_studio,body)
      select b.id, b.user_id, true, 'Automatic check: this studio has said "advance never arrived" '||n||' times in 90 days.'
      from public.bookings b where b.id=new.booking_id;
    end if;
  end if;
  return new;
end $$;
create trigger flag_repeat_never after update on public.booking_advances for each row execute function public.flag_repeat_never();

create function public.refund_followups() returns void language plpgsql security definer set search_path=public as $$
begin
  with x as (update public.booking_advances set nudged_at=now()
    where refund_utr is not null and refund_ok is null and nudged_at is null and refunded_at < now()-interval '1 day' returning booking_id)
  insert into public.notifications(user_id,title,body)
  select b.user_id,'Did your refund arrive?','Answer under Home, Advances and refunds.' from x join public.bookings b on b.id=x.booking_id;

  with x as (update public.booking_advances set silent_flagged_at=now()
    where refund_utr is not null and refund_ok is null and silent_flagged_at is null and refunded_at < now()-interval '3 days' returning booking_id, refund_utr)
  insert into public.chat_reports(booking_id,reporter_id,about_studio,body)
  select b.id,b.user_id,true,'Automatic check: no answer from the customer for 3 days. Refund reference: '||x.refund_utr from x join public.bookings b on b.id=x.booking_id;

  with x as (update public.booking_advances a set unpaid_flagged_at=now() from public.booking_cancels c
    where c.booking_id=a.booking_id and a.refund_utr is null and not a.never_received and a.unpaid_flagged_at is null
      and greatest(c.at,a.claimed_at) < now()-interval '3 days' returning a.booking_id, a.utr)
  insert into public.chat_reports(booking_id,reporter_id,about_studio,body)
  select b.id,b.user_id,true,'Automatic check: advance not refunded 3 days after cancellation. Advance reference: '||coalesce(x.utr,'none') from x join public.bookings b on b.id=x.booking_id;
end $$;

revoke all on function public.record_cancel(), public.flag_repeat_never(), public.refund_followups(), public.my_late_advances(), public.late_advance(uuid,text) from public, anon, authenticated;
grant execute on function public.my_late_advances(), public.late_advance(uuid,text) to authenticated;
select cron.schedule('refund-followups','7 * * * *','select public.refund_followups()');
