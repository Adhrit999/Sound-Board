-- APPLIED to the live database (31 Dec 2026). Do not run again.
alter table public.booking_advances add column turned_away_at timestamptz, add column turned_away_note text, add column studio_note text;
alter table public.booking_advances drop constraint booking_advances_decision_check;
alter table public.booking_advances add constraint booking_advances_decision_check check (decision in ('refunded','not_refunded','no_payment','inconclusive','no_refund_due'));
update storage.buckets set allowed_mime_types=array['image/png','image/jpeg','image/webp','application/pdf'] where id='report-proof';

-- When a studio stops taking new bookings. Uploading proof after the 48 hours does not lift it.
create function public.case_blocks(p_booking uuid) returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((select a.refund_ok is distinct from true and (
      a.decision='not_refunded'
      or (a.decision is null and b.status in ('cancelled','declined') and not a.never_received and (
            (a.refund_utr is null and greatest(coalesce(a.case_opened_at,c.at),a.claimed_at) < now()-interval '48 hours')
         or (a.refund_utr is not null and a.refunded_at > greatest(coalesce(a.case_opened_at,c.at),a.claimed_at)+interval '48 hours')
         or (a.refund_ok is false and a.dispute_path is not null))))
    from public.booking_advances a join public.bookings b on b.id=a.booking_id left join public.booking_cancels c on c.booking_id=b.id
    where a.booking_id=p_booking), false)
$$;

create or replace function public.block_overdue_studio() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if exists(select 1 from public.booking_advances a join public.bookings b on b.id=a.booking_id where b.studio_id=new.studio_id and public.case_blocks(b.id)) then
    raise exception 'This studio is not taking new bookings right now.';
  end if;
  return new;
end $$;

create or replace function public.case_refund(p_booking uuid, p_utr text, p_paid_on date, p_proof text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  select * into a from public.booking_advances where booking_id=p_booking for update;
  if a.booking_id is null or a.refund_utr is not null or coalesce(a.decision,'not_refunded')<>'not_refunded'
     or (a.decision is null and b.status not in ('cancelled','declined')) then return 'No refund is due on this case.'; end if;
  if coalesce(trim(p_utr),'') !~ '^[0-9]{12}$' or trim(p_utr) is not distinct from a.utr then return 'Enter the 12-digit reference of the refund itself.'; end if;
  if p_paid_on is null or p_paid_on > (now() at time zone 'Asia/Kolkata')::date then return 'Enter the date you paid.'; end if;
  if p_proof is null or not starts_with(p_proof, auth.uid()::text||'/')
     or not exists(select 1 from storage.objects where bucket_id='report-proof' and name=p_proof) then return 'Attach proof of the payment.'; end if;
  begin
    update public.booking_advances set refund_utr=trim(p_utr), refunded_at=now(), paid_on=p_paid_on, proof_path=p_proof, refund_ok=null, never_received=false where booking_id=p_booking;
  exception when unique_violation then return 'That reference was already used.'; end;
  insert into public.notifications(user_id,title,body) values (b.user_id,'Refund proof submitted','Check your bank account, then respond under Refunds.');
  return '';
end $$;

-- The statement is now optional.
create or replace function public.case_dispute(p_booking uuid, p_note text, p_proof text default null) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or b.user_id is distinct from auth.uid() then return 'This is not your booking.'; end if;
  if p_proof is not null and (not starts_with(p_proof, auth.uid()::text||'/')
     or not exists(select 1 from storage.objects where bucket_id='report-proof' and name=p_proof)) then return 'That file cannot be used.'; end if;
  if p_proof is null and length(trim(coalesce(p_note,''))) < 10 then return 'Describe what you checked (at least 10 characters).'; end if;
  update public.booking_advances set refund_ok=false, dispute_path=p_proof, dispute_note=left(trim(coalesce(p_note,'')),500)
    where booking_id=p_booking and refund_utr is not null and refund_ok is null and coalesce(decision,'not_refunded')='not_refunded';
  if not found then return 'There is no refund waiting for your answer.'; end if;
  insert into public.chat_reports(booking_id,reporter_id,about_studio,body) values (p_booking, auth.uid(), true, 'Refund disputed. Open the case under Refunds.');
  return '';
end $$;

-- A customer whose money arrives after disputing can still close the case.
do $d$ declare f text := pg_get_functiondef('public.answer_refund'::regproc); g text; begin
  g := replace(f, 'refund_ok is null returning', '(refund_ok is null or refund_ok is false) returning');
  if g=f then raise exception 'answer_refund not patched'; end if;
  execute g;
end $d$;

create function public.case_turned_away(p_booking uuid, p_note text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; v_owner uuid; v_now timestamp := now() at time zone 'Asia/Kolkata';
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or b.user_id is distinct from auth.uid() then return 'This is not your booking.'; end if;
  if b.status not in ('confirmed','completed') or b.checked_in_at is not null or b.booking_date+b.time_slot::time > v_now or b.booking_date <= v_now::date-30 then
    return 'This session cannot be reported this way.'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then return 'Describe what happened (at least 10 characters).'; end if;
  update public.booking_advances set turned_away_at=now(), turned_away_note=left(trim(p_note),500)
    where booking_id=p_booking and (ever_received or utr is not null) and refund_utr is null and decision is null and turned_away_at is null;
  if not found then return 'No open advance on this booking. Use Report a problem.'; end if;
  insert into public.chat_reports(booking_id,reporter_id,about_studio,body) values (p_booking, auth.uid(), true, 'Customer says they were turned away. Open the case under Refunds.');
  select owner_id into v_owner from public.studios where id=b.studio_id;
  if v_owner is not null then insert into public.notifications(user_id,title,body) values (v_owner,'A customer says they were turned away','Add your side under Refunds.'); end if;
  return '';
end $$;

create function public.case_reply(p_booking uuid, p_note text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then return 'Write at least 10 characters.'; end if;
  update public.booking_advances set studio_note=left(trim(p_note),500) where booking_id=p_booking and turned_away_at is not null and decision is null and studio_note is null;
  if not found then return 'There is nothing waiting for your reply.'; end if;
  return '';
end $$;

create or replace function public.case_decide(p_booking uuid, p_outcome text, p_note text) returns text language plpgsql security definer set search_path=public as $$
begin
  if not coalesce(public.is_admin(),false) then return 'Only Sound Board can decide a case.'; end if;
  if p_outcome is null or p_outcome not in ('refunded','not_refunded','no_payment','inconclusive','no_refund_due') then return 'Choose an outcome.'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then return 'Write what you checked (at least 10 characters).'; end if;
  update public.booking_advances set decision=p_outcome, decided_note=trim(p_note), decided_at=now(),
    refund_utr=case when p_outcome='not_refunded' then null else refund_utr end,
    refund_ok=case when p_outcome='not_refunded' then null else refund_ok end,
    never_received=case when p_outcome='not_refunded' then false else never_received end
    where booking_id=p_booking;
  if not found then return 'Case not found.'; end if;
  insert into public.notifications(user_id,title,body)
    select u,'Sound Board decided your refund case','See the decision under Refunds.' from public.bookings b join public.studios s on s.id=b.studio_id cross join lateral (values (b.user_id),(s.owner_id)) v(u) where b.id=p_booking and u is not null;
  return '';
end $$;

do $d$ declare f text := pg_get_functiondef('public.refund_cases'::regproc); g text; h text; begin
  g := replace(f, 'a.decided_note, b.status booking_status,', 'a.decided_note, b.status booking_status, a.turned_away_note, a.studio_note, a.turned_away_at is not null turned_away, public.case_blocks(b.id) blocking,');
  if g=f then raise exception 'p1'; end if;
  h := replace(g, 'case when a.decision in (''refunded'',''no_payment'') or a.refund_ok then ''closed''', 'case when a.decision in (''refunded'',''no_payment'',''inconclusive'',''no_refund_due'') or a.refund_ok then ''closed''
        when a.turned_away_at is not null and a.decision is null then ''review''');
  if h=g then raise exception 'p2'; end if;
  g := replace(h, 'when b.status not in (''cancelled'',''declined'') then ''active''', 'when b.status not in (''cancelled'',''declined'') and a.decision is distinct from ''not_refunded'' then ''active''');
  if g=h then raise exception 'p3'; end if;
  h := replace(g, 'when e.action=''insert'' then ''Advance recorded''', 'when e.action=''insert'' then ''Advance recorded''
          when e.data->>''turned_away_at'' is distinct from e.old_data->>''turned_away_at'' then ''Customer reported being turned away''
          when e.data->>''studio_note'' is distinct from e.old_data->>''studio_note'' then ''Studio replied''');
  if h=g then raise exception 'p4'; end if;
  execute h;
end $d$;

-- Retention: a file can be deleted 90 days after everything that uses it is settled. Unused uploads after 7 days.
create function public.evidence_expired(p_name text) returns boolean language sql stable security definer set search_path=public as $$
  select coalesce(public.is_admin(),false)
    and not exists(select 1 from public.booking_advances a where (a.proof_path=p_name or a.dispute_path=p_name) and (
      not coalesce(a.decision in ('refunded','no_payment','inconclusive','no_refund_due') or a.refund_ok, false)
      or coalesce(a.decided_at,(select max(e.at) from public.advance_events e where e.booking_id=a.booking_id), now()) > now()-interval '90 days'
      or exists(select 1 from public.chat_reports r where r.booking_id=a.booking_id and r.resolved_at is null)))
    and not exists(select 1 from public.chat_reports r where r.proof=p_name and (r.resolved_at is null or r.resolved_at > now()-interval '90 days'))
    and exists(select 1 from storage.objects o where o.bucket_id='report-proof' and o.name=p_name and (o.created_at < now()-interval '7 days'
      or exists(select 1 from public.booking_advances a where a.proof_path=p_name or a.dispute_path=p_name)
      or exists(select 1 from public.chat_reports r where r.proof=p_name)))
$$;
create function public.expired_evidence() returns setof text language sql stable security definer set search_path=public as $$
  select name from storage.objects where bucket_id='report-proof' and public.evidence_expired(name) limit 100
$$;
create policy delete_expired_proof on storage.objects for delete to authenticated using (bucket_id='report-proof' and public.evidence_expired(name));

revoke all on function public.case_blocks(uuid), public.case_turned_away(uuid,text), public.case_reply(uuid,text), public.evidence_expired(text), public.expired_evidence() from public, anon, authenticated;
grant execute on function public.case_turned_away(uuid,text), public.case_reply(uuid,text), public.evidence_expired(text), public.expired_evidence() to authenticated;
