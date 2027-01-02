-- Already applied live, do not rerun.
create or replace function public.notify_referrer() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare ref uuid;
begin
  if new.referral_code is null then return null; end if;
  select id into ref from public.profiles where referral_code = new.referral_code and id <> new.user_id;
  if ref is null then return null; end if;
  begin
    if tg_op = 'INSERT' then
      insert into public.notifications(user_id, title, body) values (ref, 'Your invite worked', 'A friend booked with your code. Your 5% reward unlocks when they check in (up to 2 rewards).');
    elsif old.checked_in_at is null and new.checked_in_at is not null then
      insert into public.notifications(user_id, title, body) values (ref, 'Your friend checked in', 'Your invite is complete. A 5% reward applies to a coming booking, up to 2 rewards in total.');
    end if;
  exception when others then null;
  end;
  return null;
end $$;
revoke execute on function public.notify_referrer() from public, anon, authenticated;
create trigger zz_notify_referrer after insert or update of checked_in_at on public.bookings for each row execute function public.notify_referrer();
