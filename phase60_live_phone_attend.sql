-- Live updates, studio phone for the founder, booking link on the attendance notice.
alter table public.notifications add column if not exists booking_id uuid;

create or replace function public.notify_payment_undo() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v_where text;
begin
  select s.title || ' · ' || new.booking_date || ' · ' || new.time_slot into v_where from public.studios s where s.id = new.studio_id;
  if old.payment_status = 'paid' and new.payment_status = 'unpaid' then
    insert into public.notifications(user_id,title,body) values (new.user_id, 'Payment marked as not received',
      v_where || '. If you already paid, do not pay again. Report it from the booking chat.');
  end if;
  if old.status = 'confirmed' and new.status = 'cancelled' and auth.uid() is not null and auth.uid() <> new.user_id then
    insert into public.notifications(user_id,title,body,booking_id) values (new.user_id, 'Did you still attend?',
      v_where || ' was cancelled by the studio. If you played there anyway, tap Get help.', new.id);
  end if;
  return new;
end $$;

create or replace function public.studio_phone(p_studio text) returns text language sql stable security definer set search_path = public, pg_temp as $$
  select k.phone from public.studio_contacts k join public.studios s on s.id::text = k.studio_id::text
  where s.id::text = p_studio and (public.is_admin() or s.owner_id = auth.uid()) $$;
revoke all on function public.studio_phone(text) from public, anon;
grant execute on function public.studio_phone(text) to authenticated;

do $$ declare t text; begin
  foreach t in array array['studio_blocked_slots','coupons','studio_photos','commission_payments','commission_terms','platform_settings','studio_staff'] loop
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
