-- APPLIED to the live database (31 Dec 2026). Do not run again.
-- Every evidence file is recorded, so replaced files cannot be deleted while a case is open.
create table public.case_files(id bigint generated always as identity primary key, booking_id uuid not null references public.bookings(id) on delete cascade,
  side text not null check (side in ('customer','studio')), kind text not null check (kind in ('receipt','statement','extra')),
  path text unique, note text, at timestamptz not null default now());
alter table public.case_files enable row level security;
revoke all on public.case_files from anon, authenticated;

-- A customer's unconfirmed payment claim can no longer block a studio by itself.
create or replace function public.case_blocks(p_booking uuid) returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((select a.refund_ok is distinct from true and (
      a.decision='not_refunded'
      or (coalesce(a.decision,'inconclusive')='inconclusive' and b.status in ('cancelled','declined') and not a.never_received and (
            ((a.ever_received or a.case_opened_at is not null) and (
                 (a.refund_utr is null and greatest(coalesce(a.case_opened_at,c.at),a.claimed_at) < now()-interval '48 hours')
              or (a.refund_utr is not null and a.refunded_at > greatest(coalesce(a.case_opened_at,c.at),a.claimed_at)+interval '48 hours')))
         or (a.refund_ok is false and (a.dispute_path is not null or exists(select 1 from public.case_files f where f.booking_id=b.id and f.side='customer' and f.path is not null))))))
    from public.booking_advances a join public.bookings b on b.id=a.booking_id left join public.booking_cancels c on c.booking_id=b.id
    where a.booking_id=p_booking), false)
$$;

create or replace function public.case_refund(p_booking uuid, p_utr text, p_paid_on date, p_proof text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  select * into a from public.booking_advances where booking_id=p_booking for update;
  if a.booking_id is null or a.refund_utr is not null or coalesce(a.decision,'inconclusive') not in ('not_refunded','inconclusive')
     or (a.decision is distinct from 'not_refunded' and b.status not in ('cancelled','declined')) then return 'No refund is due on this case.'; end if;
  if coalesce(trim(p_utr),'') !~ '^[0-9]{12}$' or trim(p_utr) is not distinct from a.utr then return 'Enter the 12-digit reference of the refund itself.'; end if;
  if p_paid_on is null or p_paid_on > (now() at time zone 'Asia/Kolkata')::date then return 'Enter the date you paid.'; end if;
  if p_proof is null or not starts_with(p_proof, auth.uid()::text||'/')
     or not exists(select 1 from storage.objects where bucket_id='report-proof' and name=p_proof) then return 'Attach proof of the payment.'; end if;
  if exists(select 1 from public.case_files where path=p_proof) then return 'That file was already used. Attach the receipt for this refund.'; end if;
  begin
    update public.booking_advances set refund_utr=trim(p_utr), refunded_at=now(), paid_on=p_paid_on, proof_path=p_proof, refund_ok=null, never_received=false where booking_id=p_booking;
  exception when unique_violation then return 'That reference was already used.'; end;
  insert into public.case_files(booking_id,side,kind,path) values (p_booking,'studio','receipt',p_proof);
  insert into public.notifications(user_id,title,body) values (b.user_id,'Refund proof submitted','Check your bank account, then respond under Refunds.');
  return '';
end $$;

create or replace function public.case_dispute(p_booking uuid, p_note text, p_proof text default null) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or b.user_id is distinct from auth.uid() then return 'This is not your booking.'; end if;
  if p_proof is not null and (not starts_with(p_proof, auth.uid()::text||'/') or exists(select 1 from public.case_files where path=p_proof)
     or not exists(select 1 from storage.objects where bucket_id='report-proof' and name=p_proof)) then return 'That file cannot be used.'; end if;
  if p_proof is null and length(trim(coalesce(p_note,''))) < 10 then return 'Describe what you checked (at least 10 characters).'; end if;
  update public.booking_advances set refund_ok=false, dispute_path=p_proof, dispute_note=left(trim(coalesce(p_note,'')),500)
    where booking_id=p_booking and refund_utr is not null and refund_ok is null and coalesce(decision,'inconclusive') in ('not_refunded','inconclusive');
  if not found then return 'There is no refund waiting for your answer.'; end if;
  if p_proof is not null then insert into public.case_files(booking_id,side,kind,path) values (p_booking,'customer','statement',p_proof); end if;
  insert into public.chat_reports(booking_id,reporter_id,about_studio,body) values (p_booking, auth.uid(), true, 'Refund disputed. Open the case under Refunds.');
  return '';
end $$;

-- Either side can add evidence while the case is open. Only that side and the founder see it.
create function public.case_add_evidence(p_booking uuid, p_note text, p_proof text default null) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances; v_side text;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is not null and b.user_id=auth.uid() then v_side:='customer';
  elsif b.id is not null and coalesce(public.manages(b.studio_id),false) then v_side:='studio';
  else return 'This is not your case.'; end if;
  select * into a from public.booking_advances where booking_id=p_booking for update;
  if a.booking_id is null or a.refund_ok or coalesce(a.decision,'inconclusive') in ('refunded','no_payment','no_refund_due')
     or (b.status not in ('cancelled','declined') and a.turned_away_at is null and a.decision is null) then return 'This case is not open.'; end if;
  if p_proof is not null and (not starts_with(p_proof, auth.uid()::text||'/') or exists(select 1 from public.case_files where path=p_proof)
     or not exists(select 1 from storage.objects where bucket_id='report-proof' and name=p_proof)) then return 'That file cannot be used.'; end if;
  if p_proof is null and length(trim(coalesce(p_note,''))) < 10 then return 'Attach a file or write at least 10 characters.'; end if;
  if (select count(*) from public.case_files where booking_id=p_booking and side=v_side and kind='extra') >= 5 then return 'You have added the most allowed on this case.'; end if;
  insert into public.case_files(booking_id,side,kind,path,note) values (p_booking,v_side,'extra',p_proof,left(trim(coalesce(p_note,'')),500));
  insert into public.notifications(user_id,title,body) select id,'New evidence on a refund case','Open it under Refunds.' from public.profiles where role='founder';
  return '';
end $$;

create or replace function public.case_reply(p_booking uuid, p_note text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then return 'Write at least 10 characters.'; end if;
  update public.booking_advances set studio_note=left(trim(p_note),500) where booking_id=p_booking and turned_away_at is not null and coalesce(decision,'inconclusive')='inconclusive' and studio_note is null;
  if not found then return 'There is nothing waiting for your reply.'; end if;
  return '';
end $$;

-- Inconclusive keeps the case open. It cannot be used to lift an earlier "studio must refund".
create or replace function public.case_decide(p_booking uuid, p_outcome text, p_note text) returns text language plpgsql security definer set search_path=public as $$
begin
  if not coalesce(public.is_admin(),false) then return 'Only Sound Board can decide a case.'; end if;
  if p_outcome is null or p_outcome not in ('refunded','not_refunded','no_payment','inconclusive','no_refund_due') then return 'Choose an outcome.'; end if;
  if length(trim(coalesce(p_note,''))) < 10 then return 'Write what you checked, or what you still need (at least 10 characters).'; end if;
  if p_outcome='inconclusive' and exists(select 1 from public.booking_advances where booking_id=p_booking and decision='not_refunded') then
    return 'You already decided the studio must refund. Choose a final outcome to change that.'; end if;
  update public.booking_advances set decision=p_outcome, decided_note=trim(p_note), decided_at=now(),
    refund_utr=case when p_outcome='not_refunded' then null else refund_utr end,
    refund_ok=case when p_outcome='not_refunded' then null else refund_ok end,
    never_received=case when p_outcome='not_refunded' then false else never_received end
    where booking_id=p_booking;
  if not found then return 'Case not found.'; end if;
  insert into public.notifications(user_id,title,body)
    select u, case when p_outcome='inconclusive' then 'Sound Board needs more evidence' else 'Sound Board decided your refund case' end, 'See the note under Refunds.'
    from public.bookings b join public.studios s on s.id=b.studio_id cross join lateral (values (b.user_id),(s.owner_id)) v(u) where b.id=p_booking and u is not null;
  return '';
end $$;

create or replace function public.refund_cases() returns jsonb language sql stable security definer set search_path=public as $$
  select coalesce(jsonb_agg(x order by x.opened desc),'[]') from (
    select b.id, s.title studio, b.booking_date, b.time_slot, a.amount, a.utr, a.refund_utr, a.paid_on, a.proof_path,
      case when b.user_id=auth.uid() or public.is_admin() then a.dispute_path end dispute_path, a.dispute_note, a.case_reason reason, a.decision, a.decided_note, b.status booking_status,
      a.turned_away_note, a.studio_note, a.turned_away_at is not null turned_away, public.case_blocks(b.id) blocking,
      b.user_id=auth.uid() is_customer, coalesce(s.owner_id=auth.uid(),false) is_studio, public.is_admin() is_admin, a.ever_received,
      coalesce(a.case_opened_at,c.at,a.claimed_at) opened,
      case when a.decision in ('refunded','no_payment','no_refund_due') or a.refund_ok then 'closed'
        when a.decision='inconclusive' then 'review'
        when a.turned_away_at is not null and a.decision is null then 'review'
        when b.status not in ('cancelled','declined') and a.decision is distinct from 'not_refunded' then 'active'
        when a.refund_ok is false then 'disputed'
        when a.never_received then 'review'
        when a.refund_utr is null then 'due'
        when a.refunded_at < now()-interval '72 hours' then 'review' else 'proof' end state,
      (select jsonb_agg(jsonb_build_object('side',f.side,'path',f.path,'note',f.note,'at',f.at) order by f.id) from public.case_files f
        where f.booking_id=b.id and f.kind='extra' and (public.is_admin() or (f.side='customer' and b.user_id=auth.uid()) or (f.side='studio' and s.owner_id=auth.uid()))) files,
      (select jsonb_agg(jsonb_build_object('at',e.at,'what',case when e.action='insert' then 'Advance recorded'
          when e.data->>'turned_away_at' is distinct from e.old_data->>'turned_away_at' then 'Customer reported being turned away'
          when e.data->>'studio_note' is distinct from e.old_data->>'studio_note' then 'Studio replied'
          when e.data->>'decided_at' is distinct from e.old_data->>'decided_at' then 'Sound Board: '||replace(e.data->>'decision','_',' ')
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

create or replace function public.evidence_expired(p_name text) returns boolean language sql stable security definer set search_path=public as $$
  with used as (
    select booking_id from public.case_files where path=p_name
    union select booking_id from public.booking_advances where proof_path=p_name or dispute_path=p_name)
  select coalesce(public.is_admin(),false)
    and not exists(select 1 from used u left join public.booking_advances a on a.booking_id=u.booking_id where
      not coalesce(a.decision in ('refunded','no_payment','no_refund_due') or a.refund_ok, false)
      or coalesce((select max(e.at) from public.advance_events e where e.booking_id=u.booking_id), now()) > now()-interval '90 days'
      or exists(select 1 from public.chat_reports r where r.booking_id=u.booking_id and r.resolved_at is null))
    and not exists(select 1 from public.chat_reports r where r.proof=p_name and (r.resolved_at is null or r.resolved_at > now()-interval '90 days'))
    and exists(select 1 from storage.objects o where o.bucket_id='report-proof' and o.name=p_name and (o.created_at < now()-interval '7 days'
      or exists(select 1 from used) or exists(select 1 from public.chat_reports r where r.proof=p_name)))
$$;

create table public.evidence_deletions(id bigint generated always as identity primary key, path text not null, deleted_by uuid, at timestamptz not null default now());
alter table public.evidence_deletions enable row level security;
revoke all on public.evidence_deletions from anon, authenticated;
create function public.log_evidence_delete() returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into public.evidence_deletions(path,deleted_by) values (old.name, auth.uid());
  return old;
end $$;
create trigger log_evidence_delete after delete on storage.objects for each row when (old.bucket_id='report-proof') execute function public.log_evidence_delete();
create function public.deletion_log() returns table(path text, at timestamptz) language sql stable security definer set search_path=public as $$
  select d.path, d.at from public.evidence_deletions d where public.is_admin() order by d.id desc limit 20
$$;

-- No more than 10 proof uploads a day for each account.
create function public.proof_upload_ok() returns boolean language sql stable security definer set search_path=public as $$
  select count(*) < 10 from storage.objects where bucket_id='report-proof' and owner_id=auth.uid()::text and created_at > now()-interval '1 day'
$$;
create policy proof_upload_limit on storage.objects as restrictive for insert to authenticated with check (bucket_id<>'report-proof' or public.proof_upload_ok());

-- A profile's email always matches the sign-in email.
create function public.stamp_profile_email() returns trigger language plpgsql security definer set search_path=public as $$
begin
  new.email := coalesce((select email from auth.users where id=new.id), new.email);
  return new;
end $$;
create trigger stamp_profile_email before insert or update on public.profiles for each row execute function public.stamp_profile_email();

-- The app reads advances only through functions. TRUNCATE ignores row rules, so nobody signed in or out needs it.
revoke select on public.booking_advances from authenticated;
do $d$ declare t record; begin
  for t in select tablename from pg_tables where schemaname='public' and tableowner=current_user loop
    execute format('revoke truncate on public.%I from anon, authenticated', t.tablename);
  end loop;
end $d$;
alter default privileges in schema public revoke truncate on tables from anon, authenticated;

revoke all on function public.case_add_evidence(uuid,text,text), public.log_evidence_delete(), public.deletion_log(), public.proof_upload_ok(), public.stamp_profile_email() from public, anon, authenticated;
grant execute on function public.case_add_evidence(uuid,text,text), public.deletion_log(), public.proof_upload_ok() to authenticated;

-- phase56b: the storage rule must not read booking_advances directly, because users no longer can.
create function public.can_read_receipt(p_name text) returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.booking_advances a join public.bookings b on b.id=a.booking_id
    where a.proof_path=p_name and (b.user_id=auth.uid() or public.manages(b.studio_id)))
$$;
revoke all on function public.can_read_receipt(text) from public, anon;
grant execute on function public.can_read_receipt(text) to authenticated;
drop policy read_case_proof on storage.objects;
create policy read_case_proof on storage.objects for select to authenticated using (bucket_id='report-proof' and public.can_read_receipt(name));

-- phase56c
do $d$ declare f text := pg_get_functiondef('public.refund_cases'::regproc); g text; begin
  g := replace(f, 'a.refund_utr, a.paid_on,', 'a.refund_utr, a.refund_ok, a.paid_on,');
  if g=f then raise exception 'refund_cases not patched'; end if;
  execute g;
end $d$;
