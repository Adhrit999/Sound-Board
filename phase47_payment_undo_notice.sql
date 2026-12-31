-- Applied 31 Dec 2026. Do not run again.
create or replace function public.notify_payment_undo() returns trigger language plpgsql security definer set search_path = public as $$
declare v_where text;
begin
  select s.title || ' · ' || new.booking_date || ' · ' || new.time_slot into v_where from public.studios s where s.id = new.studio_id;
  if old.payment_status = 'paid' and new.payment_status = 'unpaid' then
    insert into public.notifications(user_id,title,body) values (new.user_id, 'Payment marked as not received',
      v_where || '. If you already paid, do not pay again. Report it from the booking chat.');
  end if;
  if old.status = 'confirmed' and new.status = 'cancelled' and auth.uid() is not null and auth.uid() <> new.user_id then
    insert into public.notifications(user_id,title,body) values (new.user_id, 'Did you still attend?',
      v_where || ' was cancelled. If you played there anyway, tell Sound Board through Help.');
  end if;
  return new;
end $$;
revoke all on function public.notify_payment_undo() from public, anon, authenticated;
drop trigger if exists notify_payment_undo on public.bookings;
create trigger notify_payment_undo after update on public.bookings for each row execute function public.notify_payment_undo();
