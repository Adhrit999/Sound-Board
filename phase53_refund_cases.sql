-- APPLIED to the live database as migration phase53_refund_cases. Do not run. Later phases change parts of it.
alter table public.booking_advances add column case_reason text, add column case_opened_at timestamptz, add column paid_on date, add column proof_path text, add column dispute_path text, add column dispute_note text, add column decision text check (decision in ('refunded','not_refunded','no_payment')), add column decided_note text, add column decided_at timestamptz;

create function public.case_open(p_booking uuid, p_reason text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  if b.status not in ('pending','confirmed') then return 'This booking is not active.'; end if;
  if length(trim(coalesce(p_reason,''))) < 10 then return 'Give a reason of at least 10 characters.'; end if;
  update public.booking_advances set case_reason=left(trim(p_reason),300), case_opened_at=now() where booking_id=p_booking;
  if not found then return 'No advance is recorded on this booking.'; end if;
  perform set_config('app.case','1',true);
  update public.bookings set status='cancelled' where id=p_booking;
  perform set_config('app.case','',true);
  insert into public.notifications(user_id,title,body) values (b.user_id,'The studio cannot host your session','Do not travel. A refund case is open under Refunds.');
  return '';
end $$;

create function public.case_refund(p_booking uuid, p_utr text, p_paid_on date, p_proof text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  select * into a from public.booking_advances where booking_id=p_booking for update;
  if a.booking_id is null or b.status not in ('cancelled','declined') or a.refund_utr is not null or coalesce(a.decision,'') in ('refunded','no_payment') then return 'No refund is due on this case.'; end if;
  if coalesce(trim(p_utr),'') !~ '^[0-9]{12}$' or trim(p_utr) is not distinct from a.utr then return 'Enter the 12-digit reference of the refund itself.'; end if;
  if p_paid_on is null or p_paid_on > (now() at time zone 'Asia/Kolkata')::date then return 'Enter the date you paid.'; end if;
  if p_proof is null or not starts_with(p_proof, auth.uid()::text||'/') then return 'Attach proof of the payment.'; end if;
  begin
    update public.booking_advances set refund_utr=trim(p_utr), refunded_at=now(), paid_on=p_paid_on, proof_path=p_proof, refund_ok=null, never_received=false where booking_id=p_booking;
  exception when unique_violation then return 'That reference was already used.'; end;
  insert into public.notifications(user_id,title,body) values (b.user_id,'Refund proof submitted','Check your bank account, then respond under Refunds.');
  return '';
end $$;

create function public.case_dispute(p_booking uuid, p_note text, p_proof text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or b.user_id is distinct from auth.uid() then return 'This is not your booking.'; end if;
  if p_proof is null or not starts_with(p_proof, auth.uid()::text||'/') then return 'Attach your bank statement for that date.'; end if;
  update public.booking_advances set refund_ok=false, dispute_path=p_proof, dispute_note=left(trim(coalesce(p_note,'')),500) where booking_id=p_booking and refund_utr is not null and refund_ok is null and decision is distinct from 'refunded';
  if not found then return 'There is no refund waiting for your answer.'; end if;
  insert into public.chat_reports(booking_id,reporter_id,about_studio,body) values (p_booking, auth.uid(), true, 'Refund disputed. Open the case under Refunds to compare both proofs.');
  return '';
end $$;

create function public.case_decide(p_booking uuid, p_outcome text, p_note text) returns text language plpgsql security definer set search_path=public as $$
begin
  if not coalesce(public.is_admin(),false) then return 'Only Sound Board can decide a case.'; end if;
  if p_outcome not in ('refunded','not_refunded','no_payment') then return 'Choose an outcome.'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then return 'Write what you checked (at least 10 characters).'; end if;
  update public.booking_advances set decision=p_outcome, decided_note=trim(p_note), decided_at=now(),
    refund_utr=case when p_outcome='not_refunded' then null else refund_utr end,
    refund_ok=case when p_outcome='not_refunded' then null else refund_ok end where booking_id=p_booking;
  if not found then return 'Case not found.'; end if;
  insert into public.notifications(user_id,title,body)
    select u,'Sound Board decided your refund case','See the decision under Refunds.' from public.bookings b join public.studios s on s.id=b.studio_id cross join lateral (values (b.user_id),(s.owner_id)) v(u) where b.id=p_booking and u is not null;
  return '';
end $$;

create function public.refund_cases() returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(x order by x.opened desc),'[]') from (
    select b.id, s.title studio, b.booking_date, b.time_slot, a.amount, a.utr, a.refund_utr, a.paid_on, a.proof_path, a.dispute_path, a.dispute_note, a.case_reason reason, a.decision, a.decided_note, b.status booking_status,
      b.user_id=auth.uid() is_customer, coalesce(s.owner_id=auth.uid(),false) is_studio, public.is_admin() is_admin, a.ever_received,
      coalesce(a.case_opened_at,c.at,a.claimed_at) opened,
      case when a.decision in ('refunded','no_payment') or a.refund_ok then 'closed'
        when b.status not in ('cancelled','declined') then 'active'
        when a.refund_ok is false then 'disputed'
        when a.never_received then 'review'
        when a.refund_utr is null then 'due'
        when a.refunded_at < now()-interval '72 hours' then 'review' else 'proof' end state,
      (select jsonb_agg(jsonb_build_object('at',e.at,'what',case when e.action='insert' then 'Advance recorded'
          when e.data->>'decision' is distinct from e.old_data->>'decision' then 'Sound Board decision: '||(e.data->>'decision')
          when e.data->>'refund_ok' is distinct from e.old_data->>'refund_ok' and e.data->>'refund_ok' is not null then case when e.data->>'refund_ok'='true' then 'Customer confirmed the refund' else 'Customer disputed the refund' end
          when e.data->>'refund_utr' is distinct from e.old_data->>'refund_utr' and e.data->>'refund_utr' is not null then 'Studio submitted refund proof'
          when e.data->>'case_opened_at' is distinct from e.old_data->>'case_opened_at' then 'Studio cancelled and opened the case'
          when e.data->>'never_received' is distinct from e.old_data->>'never_received' then 'Studio says the advance never arrived'
          when e.data->>'received_at' is distinct from e.old_data->>'received_at' then case when e.data->>'received_at' is null then 'Studio undid "received"' else 'Studio confirmed the advance arrived' end end) order by e.id)
        from public.advance_events e where e.booking_id=b.id) history
    from public.booking_advances a join public.bookings b on b.id=a.booking_id join public.studios s on s.id=b.studio_id left join public.booking_cancels c on c.booking_id=b.id
    where b.user_id=auth.uid() or s.owner_id=auth.uid() or public.is_admin()
  ) x
$$;

create function public.block_overdue_studio() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if exists(select 1 from public.booking_advances a join public.bookings b on b.id=a.booking_id left join public.booking_cancels c on c.booking_id=b.id
    where b.studio_id=new.studio_id and b.status in ('cancelled','declined') and a.refund_utr is null and not a.never_received and coalesce(a.decision,'not_refunded')='not_refunded'
    and coalesce(a.decided_at,a.case_opened_at,c.at) < now()-interval '48 hours') then
    raise exception 'This studio is not taking new bookings right now.';
  end if;
  return new;
end $$;
create trigger block_overdue_studio before insert on public.bookings for each row execute function public.block_overdue_studio();

do $d$ declare f text; g text; begin
  f := pg_get_functiondef('public.guard_advance_cancel'::regproc);
  g := replace(f,'auth.uid() is not null','auth.uid() is not null and coalesce(current_setting(''app.case'',true),'''')<>''1'''); if g=f then raise exception 'p1'; end if; execute g;
  f := pg_get_functiondef('public.studio_refund'::regproc);
  g := regexp_replace(f,'\mbegin\M','begin if p_utr is not null then return ''Refresh the app and use the Refunds tab.''; end if;'); if g=f then raise exception 'p2'; end if; execute g;
  f := pg_get_functiondef('public.answer_refund'::regproc);
  g := regexp_replace(f,'\mbegin\M','begin if not p_got then return ''Refresh the app and use the Refunds tab.''; end if;'); if g=f then raise exception 'p3'; end if; execute g;
  f := pg_get_functiondef('public.refund_followups'::regproc);
  g := replace(f,'not a.never_received and','not a.never_received and a.decision is null and'); if g=f then raise exception 'p4'; end if; execute g;
end $d$;

create policy read_case_proof on storage.objects for select to authenticated using (bucket_id='report-proof' and exists(
  select 1 from public.booking_advances a join public.bookings b on b.id=a.booking_id where (a.proof_path=name or a.dispute_path=name) and (b.user_id=auth.uid() or public.manages(b.studio_id))));
revoke all on function public.case_open(uuid,text), public.case_refund(uuid,text,date,text), public.case_dispute(uuid,text,text), public.case_decide(uuid,text,text), public.refund_cases(), public.block_overdue_studio() from public, anon, authenticated;
grant execute on function public.case_open(uuid,text), public.case_refund(uuid,text,date,text), public.case_dispute(uuid,text,text), public.case_decide(uuid,text,text), public.refund_cases() to authenticated;;
