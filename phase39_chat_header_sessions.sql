-- Member profiles off; customer trust card for studios; latest login wins.
revoke execute on function public.public_profile(uuid,text), public.search_members(text) from authenticated;

create function public.chat_header(p_booking uuid) returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('studio_id', s.id, 'studio', s.title, 'as_studio', b.user_id is distinct from auth.uid(),
    'customer', coalesce(p.username, nullif(split_part(p.full_name,' ',1),''), 'Customer'), 'verified', public.is_verified(b.user_id),
    'attended', (select count(*) from public.bookings x where x.user_id=b.user_id and x.checked_in_at is not null),
    'cancelled', (select count(*) from public.bookings x where x.user_id=b.user_id and x.status='cancelled'))
  from public.bookings b join public.studios s on s.id=b.studio_id left join public.profiles p on p.id=b.user_id
  where b.id=p_booking and (b.user_id=auth.uid() or public.manages(b.studio_id) or public.is_staff(b.studio_id)) $$;

create table public.active_sessions(user_id uuid primary key references auth.users(id) on delete cascade, session_id text not null);
alter table public.active_sessions enable row level security;
revoke all on public.active_sessions from anon, authenticated;
create function public.claim_session() returns void language sql security definer set search_path=public as $$
  insert into public.active_sessions select auth.uid(), auth.jwt()->>'session_id' where auth.uid() is not null and auth.jwt()->>'session_id' is not null
  on conflict (user_id) do update set session_id=excluded.session_id $$;
create function public.session_current() returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((select session_id = auth.jwt()->>'session_id' from public.active_sessions where user_id=auth.uid()), true) $$;
revoke all on function public.chat_header(uuid), public.claim_session(), public.session_current() from public, anon;
grant execute on function public.chat_header(uuid), public.claim_session(), public.session_current() to authenticated;
