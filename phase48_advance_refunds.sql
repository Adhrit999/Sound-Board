-- ALREADY APPLIED to the live database. Kept for the record; do not rerun.
alter table public.booking_advances add column if not exists refund_utr text, add column if not exists refunded_at timestamptz, add column if not exists refund_ok boolean, add column if not exists never_received boolean not null default false;

create or replace function public.guard_advance_cancel() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if new.status in ('cancelled','declined') and old.status not in ('cancelled','declined') and auth.uid() is not null
     and auth.uid() <> old.user_id and not public.is_admin()
     and exists(select 1 from public.booking_advances a where a.booking_id=old.id and a.refund_utr is null and not a.never_received) then
    raise exception 'This customer paid an advance. Go to Home, then Advances and refunds, to refund and cancel.';
  end if;
  return new;
end $$;
revoke all on function public.guard_advance_cancel() from public, anon, authenticated;
drop trigger if exists guard_advance_cancel on public.bookings;
create trigger guard_advance_cancel before update on public.bookings for each row execute function public.guard_advance_cancel();

create or replace function public.studio_refund(p_booking uuid, p_utr text default null) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances; v_where text;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  select * into a from public.booking_advances where booking_id=p_booking;
  if a.booking_id is null or a.refund_utr is not null or a.never_received then return 'Nothing to refund on this booking.'; end if;
  if p_utr is null then
    if a.received_at is not null then return 'You already confirmed this advance arrived.'; end if;
    update public.booking_advances set never_received=true where booking_id=p_booking;
    insert into public.chat_reports(booking_id,reporter_id,about_studio,body) values (p_booking, auth.uid(), false, 'Studio says the advance never arrived. Customer reference: '||coalesce(a.utr,'none'));
  else
    if trim(p_utr) !~ '^[0-9]{12}$' or trim(p_utr) = a.utr then return 'Enter the 12-digit reference number of the refund itself.'; end if;
    update public.booking_advances set refund_utr=trim(p_utr), refunded_at=now() where booking_id=p_booking;
  end if;
  if b.status in ('pending','confirmed') then update public.bookings set status='cancelled' where id=p_booking; end if;
  select s.title||' · '||b.booking_date||' · '||b.time_slot into v_where from public.studios s where s.id=b.studio_id;
  insert into public.notifications(user_id,title,body) values (b.user_id,
    case when p_utr is null then 'Studio says your advance did not arrive' else 'Your advance was refunded' end,
    v_where||'. Check Advances and refunds on Home.');
  return '';
end $$;

create or replace function public.answer_refund(p_booking uuid, p_got boolean) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; a public.booking_advances;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or auth.uid() is null or b.user_id is distinct from auth.uid() then return 'This is not your booking.'; end if;
  update public.booking_advances set refund_ok=p_got where booking_id=p_booking and refund_utr is not null and refund_ok is null returning * into a;
  if a.booking_id is null then return 'Already answered.'; end if;
  if not p_got then
    insert into public.chat_reports(booking_id,reporter_id,about_studio,body) values (p_booking, auth.uid(), true, 'Refund not received. Advance reference: '||coalesce(a.utr,'none')||'. Studio refund reference: '||a.refund_utr);
  end if;
  return '';
end $$;

create or replace function public.my_refunds() returns table(booking_id uuid, mine boolean, studio text, booking_date date, time_slot text, amount numeric, status text, refund_utr text, refund_ok boolean, never_received boolean, received boolean)
language sql stable security definer set search_path=public as $$
  select b.id, b.user_id=auth.uid(), s.title::text, b.booking_date, b.time_slot::text, a.amount::numeric, b.status::text, a.refund_utr, a.refund_ok, a.never_received, a.received_at is not null
  from public.booking_advances a join public.bookings b on b.id=a.booking_id join public.studios s on s.id=b.studio_id
  where auth.uid() is not null and (b.user_id=auth.uid() or coalesce(public.manages(b.studio_id),false))
    and (b.status in ('cancelled','declined') or (b.status='confirmed' and b.booking_date >= (now() at time zone 'Asia/Kolkata')::date and b.user_id is distinct from auth.uid()))
    and a.refund_ok is distinct from true
  order by b.booking_date desc limit 20
$$;
revoke all on function public.studio_refund(uuid,text), public.answer_refund(uuid,boolean), public.my_refunds() from public, anon;
grant execute on function public.studio_refund(uuid,text), public.answer_refund(uuid,boolean), public.my_refunds() to authenticated;
