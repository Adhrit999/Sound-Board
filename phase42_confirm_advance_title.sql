-- Already applied to the live database. Recorded here so the repo matches it.
-- confirm_advance failed with 'column reference "title" is ambiguous'.
CREATE OR REPLACE FUNCTION public.confirm_advance(p_booking uuid, p_action text)
 RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare b public.bookings; v_title text; n int;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not (coalesce(public.manages(b.studio_id),false) or public.staff_can(b.studio_id,'manager')) then return 'Only the studio can do that.'; end if;
  if p_action = 'received' then
    if b.status not in ('pending','confirmed','completed') then return 'This booking is not active.'; end if;
    insert into public.booking_advances(booking_id, amount, received_at) values (p_booking, round(b.price*0.5), now())
      on conflict (booking_id) do update set received_at=now() where booking_advances.received_at is null;
    v_title := 'Advance received';
  elsif p_action = 'undo' then update public.booking_advances set received_at=null where booking_id=p_booking and received_at is not null; v_title := 'Advance marked as not received';
  else return 'Unknown action.'; end if;
  get diagnostics n = row_count;
  if n = 0 then return 'Nothing to change. Reopen the booking.'; end if;
  insert into public.notifications(user_id,title,body) select b.user_id, v_title, s.title||' · '||b.booking_date||' · '||b.time_slot from public.studios s where s.id=b.studio_id;
  return '';
end $function$;
