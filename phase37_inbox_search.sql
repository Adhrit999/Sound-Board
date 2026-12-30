-- Live member search and the Messages tab.
create function public.search_members(p_q text) returns table(username text, verified boolean)
language sql stable security definer set search_path=public as $$
  select p.username, public.is_verified(p.id) from public.profiles p
  where auth.uid() is not null and length(trim(p_q)) >= 1 and p.profile_public and p.username is not null
    and starts_with(lower(p.username), lower(trim(p_q)))
  order by lower(p.username) limit 8 $$;

create function public.my_chats() returns table(booking_id uuid, studio text, booking_date date, time_slot text, as_studio boolean, is_open boolean, last_body text, last_id bigint, last_mine boolean)
language sql stable security definer set search_path=public as $$
  select b.id, s.title::text, b.booking_date, b.time_slot::text, b.user_id is distinct from auth.uid(), public.chat_open(b.id),
    m.body, m.id, m.sender_id = auth.uid()
  from public.bookings b join public.studios s on s.id=b.studio_id
  left join lateral (select body, id, sender_id from public.booking_messages where booking_id=b.id order by id desc limit 1) m on true
  where (b.user_id=auth.uid() or public.manages(b.studio_id) or public.is_staff(b.studio_id))
    and (m.id is not null or public.chat_open(b.id))
  order by m.id desc nulls last, b.booking_date desc limit 100 $$;

revoke all on function public.search_members(text), public.my_chats() from public, anon;
grant execute on function public.search_members(text), public.my_chats() to authenticated;
