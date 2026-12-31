-- Indian 10-digit mobile numbers only; live slot signal for every customer.
delete from public.studio_contacts where phone !~ '^(\+91[ -]?)?[6-9][0-9]{4} ?[0-9]{5}$';

create or replace function public.hide_studio_phone() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare d text;
begin
  if coalesce(trim(new.phone),'') <> '' then
    d := regexp_replace(new.phone, '[ +-]', '', 'g');
    if d ~ '^91[6-9][0-9]{9}$' then d := substr(d, 3); end if;
    if d !~ '^[6-9][0-9]{9}$' then raise exception 'Enter a 10-digit mobile number.'; end if;
    insert into public.studio_contacts values (new.id, d) on conflict (studio_id) do update set phone = excluded.phone;
  end if;
  new.phone := null;
  return new;
end $$;

-- Says only "this studio's times changed": no customer, date or booking details.
create table if not exists public.slot_changes (studio_id uuid primary key, changed_at timestamptz not null default now());
alter table public.slot_changes enable row level security;
revoke all on public.slot_changes from anon, authenticated;
grant select on public.slot_changes to anon, authenticated;
drop policy if exists slot_changes_read on public.slot_changes;
create policy slot_changes_read on public.slot_changes for select using (true);

create or replace function public.touch_slots() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.slot_changes(studio_id) values (coalesce(new.studio_id, old.studio_id))
  on conflict (studio_id) do update set changed_at = now();
  return null;
end $$;
revoke all on function public.touch_slots() from public, anon, authenticated;
drop trigger if exists touch_slots on public.bookings;
create trigger touch_slots after insert or update or delete on public.bookings for each row execute function public.touch_slots();
drop trigger if exists touch_slots on public.studio_blocked_slots;
create trigger touch_slots after insert or update or delete on public.studio_blocked_slots for each row execute function public.touch_slots();
alter publication supabase_realtime add table public.slot_changes;

create or replace function public.notify_payment_undo() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v_where text;
begin
  select s.title || ' · ' || new.booking_date || ' · ' || new.time_slot into v_where from public.studios s where s.id = new.studio_id;
  if old.payment_status = 'paid' and new.payment_status = 'unpaid' then
    insert into public.notifications(user_id,title,body) values (new.user_id, 'Payment marked as not received',
      v_where || '. If you already paid, do not pay again. Report it from the booking chat.');
  end if;
  if old.status = 'confirmed' and new.status = 'cancelled' and auth.uid() is not null and auth.uid() <> new.user_id then
    insert into public.notifications(user_id,title,body,booking_id) values (new.user_id, 'Cancelled by the studio',
      v_where || ' was cancelled. If the session still took place, please let us know.', new.id);
  end if;
  return new;
end $$;
update public.notifications set title = 'Cancelled by the studio' where title = 'Did you still attend?';
