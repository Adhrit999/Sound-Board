-- Phase 7. Already applied to the live project.
create or replace function public.send_announcement(p_title text, p_body text)
returns integer language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only the founder can send announcements.'; end if;
  if coalesce(trim(p_title),'') = '' or length(p_title) > 80 or length(coalesce(p_body,'')) > 500 then
    raise exception 'Add a title (up to 80 characters) and a message up to 500.';
  end if;
  insert into public.notifications (user_id, title, body) select id, trim(p_title), trim(p_body) from public.profiles;
  get diagnostics n = row_count;
  return n;
end; $$;
revoke execute on function public.send_announcement(text, text) from public, anon;
grant execute on function public.send_announcement(text, text) to authenticated;
