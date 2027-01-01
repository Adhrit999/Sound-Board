-- Optional replies to support messages and reports, and notices for actions that were silent. Applied live; do not rerun.
alter table public.feedback add column if not exists reply text, add column if not exists replied_at timestamptz;

create or replace function public.support_answer(p_id uuid, p_reply text, p_resolve boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare f public.feedback; r text := nullif(trim(coalesce(p_reply,'')),'');
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  if r is null and not p_resolve then raise exception 'Write a reply first.'; end if;
  if length(r) > 500 then raise exception 'Keep the reply under 500 characters.'; end if;
  select * into f from public.feedback where id = p_id for update;
  if not found then raise exception 'That message no longer exists.'; end if;
  if r is null and f.resolved then return; end if;
  update public.feedback set resolved = resolved or p_resolve, reply = coalesce(r, reply),
    replied_at = case when r is null then replied_at else now() end where id = p_id;
  insert into public.notifications(user_id, title, body) values (f.user_id,
    case when r is null then 'Your support message was resolved' else 'Reply from Sound Board' end,
    coalesce(r, 'You wrote: ' || left(f.message, 120)));
end $$;

create or replace function public.report_answer(p_id bigint, p_reply text, p_resolve boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.chat_reports; r text := nullif(trim(coalesce(p_reply,'')),'');
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  if r is null and not p_resolve then raise exception 'Write a reply first.'; end if;
  if length(r) > 300 then raise exception 'Keep the reply under 300 characters.'; end if;
  select * into c from public.chat_reports where id = p_id for update;
  if not found then raise exception 'That report no longer exists.'; end if;
  if r is null and c.resolved_at is not null then return; end if;
  update public.chat_reports set acknowledged_at = coalesce(acknowledged_at, now()),
    resolved_at = case when p_resolve then coalesce(resolved_at, now()) else resolved_at end,
    resolve_note = coalesce(r, resolve_note) where id = p_id;
  if not c.system then
    insert into public.notifications(user_id, title, body) values (c.reporter_id,
      case when r is null then 'Your report was resolved' else 'Reply about your report' end,
      coalesce(r, 'You reported: ' || left(c.body, 120)));
  end if;
end $$;
revoke all on function public.support_answer(uuid,text,boolean), public.report_answer(bigint,text,boolean) from public, anon;
grant execute on function public.support_answer(uuid,text,boolean), public.report_answer(bigint,text,boolean) to authenticated;

create or replace function public.notify_silent_actions() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare uid uuid; t text; b text;
begin
  if tg_table_name = 'studio_applications' then
    if new.status is distinct from old.status and new.status in ('approved','rejected') then
      uid := new.user_id; t := 'Studio application ' || new.status; b := new.studio_name;
    end if;
  elsif tg_table_name = 'studio_photos' then
    if tg_op = 'UPDATE' then
      if new.approved and not old.approved then
        select owner_id, 'Studio photo approved', title into uid, t, b from public.studios where id = new.studio_id;
      end if;
    elsif not old.approved and coalesce(public.is_admin(), false) then
      select owner_id, 'Studio photo not approved', title into uid, t, b from public.studios where id = old.studio_id;
    end if;
  elsif tg_table_name = 'studios' then
    if new.verified and not coalesce(old.verified, false) then uid := new.owner_id; t := 'Your studio is verified'; b := new.title; end if;
  elsif tg_table_name = 'commission_payments' then
    if tg_op = 'INSERT' or new.amount is distinct from old.amount then
      select owner_id, 'Commission received', title || ' · ₹' || round(new.amount) into uid, t, b from public.studios where id = new.studio_id;
    end if;
  elsif tg_table_name = 'banned_users' then
    uid := old.user_id; t := 'Your account is active again'; b := 'The suspension has been lifted.';
    if not exists (select 1 from public.profiles where id = uid) then uid := null; end if;
  end if;
  if uid is not null and uid is distinct from auth.uid() then
    insert into public.notifications(user_id, title, body) values (uid, t, b);
  end if;
  return null;
end $$;
revoke all on function public.notify_silent_actions() from public, anon, authenticated;
drop trigger if exists notify_application_result on public.studio_applications;
create trigger notify_application_result after update on public.studio_applications for each row execute function public.notify_silent_actions();
drop trigger if exists notify_photo_result on public.studio_photos;
create trigger notify_photo_result after update or delete on public.studio_photos for each row execute function public.notify_silent_actions();
drop trigger if exists notify_verified on public.studios;
create trigger notify_verified after update on public.studios for each row execute function public.notify_silent_actions();
drop trigger if exists notify_commission on public.commission_payments;
create trigger notify_commission after insert or update on public.commission_payments for each row execute function public.notify_silent_actions();
drop trigger if exists notify_unban on public.banned_users;
create trigger notify_unban after delete on public.banned_users for each row execute function public.notify_silent_actions();
