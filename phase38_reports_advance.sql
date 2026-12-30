-- Studio confirms the advance without a UTR; chat reports with private screenshot proof.
alter table public.booking_advances alter column utr drop not null;
create or replace function public.confirm_advance(p_booking uuid, p_action text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; title text; n int;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  if p_action = 'received' then
    if b.status not in ('pending','confirmed','completed') then return 'This booking is not active.'; end if;
    insert into public.booking_advances(booking_id, amount, received_at) values (p_booking, round(b.price*0.5), now())
      on conflict (booking_id) do update set received_at=now() where booking_advances.received_at is null;
    title := 'Advance received';
  elsif p_action = 'undo' then update public.booking_advances set received_at=null where booking_id=p_booking and received_at is not null; title := 'Advance marked as not received';
  else return 'Unknown action.'; end if;
  get diagnostics n = row_count;
  if n = 0 then return 'Nothing to change. Reopen the booking.'; end if;
  insert into public.notifications(user_id,title,body) select b.user_id, title, s.title||' · '||b.booking_date||' · '||b.time_slot from public.studios s where s.id=b.studio_id;
  return '';
end $$;

create table public.chat_reports(
  id bigint generated always as identity primary key,
  booking_id uuid not null references public.bookings(id) on delete cascade,
  reporter_id uuid not null,
  about_studio boolean not null,
  body text not null check (length(trim(body)) between 10 and 1000),
  proof text,
  created_at timestamptz not null default now(),
  resolved_at timestamptz);
alter table public.chat_reports enable row level security;
revoke all on public.chat_reports from anon, authenticated;
grant select, update(resolved_at) on public.chat_reports to authenticated;
create policy read_reports on public.chat_reports for select to authenticated using (reporter_id=auth.uid() or public.is_admin());
create policy resolve_reports on public.chat_reports for update to authenticated using (public.is_admin()) with check (public.is_admin());

create function public.file_report(p_booking uuid, p_body text, p_proof text default null) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings;
begin
  select * into b from public.bookings where id=p_booking;
  if auth.uid() is null or b.id is null or not coalesce(b.user_id=auth.uid() or public.manages(b.studio_id) or public.is_staff(b.studio_id), false) then return 'You cannot report this booking.'; end if;
  if length(trim(coalesce(p_body,''))) not between 10 and 1000 then return 'Describe what happened in 10 to 1000 characters.'; end if;
  if p_proof is not null and not starts_with(p_proof, auth.uid()::text||'/') then return 'That screenshot cannot be used.'; end if;
  perform pg_advisory_xact_lock(hashtext('report'||auth.uid()::text));
  if (select count(*) from public.chat_reports where reporter_id=auth.uid() and created_at > now()-interval '1 day') >= 5 then return 'You have sent 5 reports today. Try again tomorrow.'; end if;
  insert into public.chat_reports(booking_id, reporter_id, about_studio, body, proof) values (p_booking, auth.uid(), coalesce(b.user_id=auth.uid(),false), trim(p_body), p_proof);
  return '';
end $$;
revoke all on function public.file_report(uuid,text,text) from public, anon;
grant execute on function public.file_report(uuid,text,text) to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values ('report-proof','report-proof',false,5242880,array['image/png','image/jpeg','image/webp']);
create policy report_proof_add on storage.objects for insert to authenticated with check (bucket_id='report-proof' and (storage.foldername(name))[1]=auth.uid()::text);
create policy report_proof_read on storage.objects for select to authenticated using (bucket_id='report-proof' and ((storage.foldername(name))[1]=auth.uid()::text or public.is_admin()));
