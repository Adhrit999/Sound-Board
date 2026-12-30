-- Staff roles: viewer (read only), editor (replies, requests, check-in, blocked slots), manager (also advances and codes).
alter table public.studio_staff add column role text not null default 'editor' check (role in ('viewer','editor','manager'));

create function public.staff_can(p_studio uuid, p_level text) returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.studio_staff t where t.studio_id=p_studio and t.user_id=auth.uid()
    and case p_level when 'editor' then t.role in ('editor','manager') when 'manager' then t.role='manager' else false end) $$;

create function public.set_staff_role(p_studio uuid, p_user uuid, p_role text) returns void language plpgsql security definer set search_path=public as $$
begin
  if not coalesce(public.manages(p_studio),false) then raise exception 'Only the owner can manage staff.'; end if;
  update public.studio_staff set role=p_role where studio_id=p_studio and user_id=p_user;
end $$;

drop function public.list_staff(uuid);
create function public.list_staff(p_studio uuid) returns table(user_id uuid, name text, email text, role text) language sql stable security definer set search_path=public as $$
  select p.id, coalesce(p.full_name,'')::text, p.email::text, t.role from public.studio_staff t join public.profiles p on p.id=t.user_id
  where t.studio_id=p_studio and public.manages(p_studio) order by t.added_at $$;

do $$
declare f record; d text;
begin
  for f in select * from (values
    ('guard_booking', 'public.is_staff(old.studio_id)', 'public.staff_can(old.studio_id,''editor'')'),
    ('check_in_v2', 'public.is_staff(b.studio_id)', 'public.staff_can(b.studio_id,''editor'')'),
    ('send_message', 'studio_side := b.user_id is distinct from auth.uid();', 'studio_side := b.user_id is distinct from auth.uid();
  if studio_side and not (coalesce(public.manages(b.studio_id),false) or public.staff_can(b.studio_id,''editor'')) then return ''Your role is view only.''; end if;'),
    ('confirm_advance', 'not coalesce(public.manages(b.studio_id),false)', 'not (coalesce(public.manages(b.studio_id),false) or public.staff_can(b.studio_id,''manager''))'),
    ('chat_coupon', 'not coalesce(public.manages(b.studio_id),false)', 'not (coalesce(public.manages(b.studio_id),false) or public.staff_can(b.studio_id,''manager''))'),
    ('advance_info', 'public.manages(b.studio_id)', '(public.manages(b.studio_id) or public.staff_can(b.studio_id,''manager''))'),
    ('chat_header', '''studio_id'', s.id,', '''studio_id'', s.id, ''my_role'', case when public.manages(s.id) then ''owner'' else (select t.role from public.studio_staff t where t.studio_id=s.id and t.user_id=auth.uid()) end,')
  ) v(name, old, new) loop
    d := pg_get_functiondef(('public.'||f.name)::regproc);
    if position(f.old in d) = 0 then raise exception '% not patched', f.name; end if;
    execute replace(d, f.old, f.new);
  end loop;
end $$;

alter policy "blocked: staff" on public.studio_blocked_slots using (public.staff_can(studio_id,'editor')) with check (public.staff_can(studio_id,'editor'));

revoke all on function public.staff_can(uuid,text), public.set_staff_role(uuid,uuid,text), public.list_staff(uuid) from public, anon;
grant execute on function public.staff_can(uuid,text), public.set_staff_role(uuid,uuid,text), public.list_staff(uuid) to authenticated;
