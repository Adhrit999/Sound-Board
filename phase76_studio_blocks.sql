-- Studio-level blocks, one review per person per studio, review reports, notification links. Applied live; do not rerun.
create table public.studio_blocks (
  studio_id uuid not null references public.studios(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (studio_id, user_id));
alter table public.studio_blocks enable row level security;
revoke all on public.studio_blocks from anon, authenticated;

-- A block stops new bookings, reschedules, waitlist places and chat outside a confirmed booking. It never touches reviews.
create function public.studio_block_guard() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_table_name = 'booking_messages' then
    if not new.from_studio and exists (select 1 from public.bookings b join public.studio_blocks k on k.studio_id = b.studio_id and k.user_id = b.user_id
        where b.id = new.booking_id and b.status <> 'confirmed') then
      raise exception 'This studio is not taking messages from your account.';
    end if;
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if new.booking_date = old.booking_date and new.time_slot = old.time_slot then return new; end if;
  end if;
  if exists (select 1 from public.studio_blocks where studio_id = new.studio_id and user_id = new.user_id) then
    raise exception 'This studio is not taking bookings from your account.';
  end if;
  return new;
end $$;
revoke all on function public.studio_block_guard() from public, anon, authenticated;
create trigger studio_block_guard before insert or update on public.bookings for each row execute function public.studio_block_guard();
create trigger studio_block_guard before insert on public.waitlist for each row execute function public.studio_block_guard();
create trigger studio_block_guard before insert on public.booking_messages for each row execute function public.studio_block_guard();

create function public.studio_set_block(p_studio uuid, p_user uuid, p_on boolean) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not coalesce(public.manages(p_studio), false) then raise exception 'Only the studio owner can do that.'; end if;
  if not p_on then delete from public.studio_blocks where studio_id = p_studio and user_id = p_user; return; end if;
  if not exists (select 1 from public.bookings where studio_id = p_studio and user_id = p_user) then raise exception 'Only someone who has booked this studio can be blocked.'; end if;
  if exists (select 1 from public.profiles where id = p_user and role = 'founder')
     or exists (select 1 from public.studios where id = p_studio and owner_id = p_user) then raise exception 'That account cannot be blocked.'; end if;
  insert into public.studio_blocks(studio_id, user_id) values (p_studio, p_user) on conflict do nothing;
  if not found then return; end if;
  update public.bookings set status = 'declined' where studio_id = p_studio and user_id = p_user and status = 'pending';
  delete from public.waitlist where studio_id = p_studio and user_id = p_user;
  insert into public.notifications(user_id, title, body)
    select p.id, 'A studio blocked a customer', s.title || ' blocked ' || coalesce((select email from public.profiles where id = p_user), 'a user')
    from public.profiles p, public.studios s where p.role = 'founder' and s.id = p_studio and p.id <> auth.uid();
end $$;

create function public.studio_block_list(p_studio uuid) returns table (user_id uuid, name text) language sql stable security definer set search_path = public, pg_temp as $$
  select k.user_id, coalesce(p.username, nullif(split_part(p.full_name, ' ', 1), ''), 'Musician')
  from public.studio_blocks k join public.profiles p on p.id = k.user_id where k.studio_id = p_studio and public.manages(p_studio) order by k.created_at desc $$;

create function public.studio_review_list(p_studio uuid) returns table (id uuid, user_id uuid, name text, rating integer, comment text, blocked boolean)
language sql stable security definer set search_path = public, pg_temp as $$
  select r.id, r.user_id, coalesce(p.username, nullif(split_part(p.full_name, ' ', 1), ''), 'Musician'), r.rating, r.comment,
    exists (select 1 from public.studio_blocks k where k.studio_id = r.studio_id and k.user_id = r.user_id)
  from public.reviews r join public.profiles p on p.id = r.user_id
  where r.studio_id = p_studio and public.manages(p_studio) order by r.created_at desc limit 100 $$;

-- One review per person per studio, so repeat bookings cannot be used to pile on.
create unique index reviews_one_per_studio on public.reviews (studio_id, user_id);

create function public.studio_report_review(p_review uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.reviews; msg text;
begin
  select * into r from public.reviews where id = p_review;
  if not found or not coalesce(public.manages(r.studio_id), false) then raise exception 'Only the studio owner can report this review.'; end if;
  msg := 'REVIEW REPORT ' || r.id || ': ' || r.rating || '/5 "' || left(r.comment, 300) || '"';
  if exists (select 1 from public.feedback where message = msg and not resolved) then raise exception 'Already reported.'; end if;
  insert into public.feedback(user_id, message) values (auth.uid(), msg);
end $$;

create function public.admin_remove_review(p_review uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.reviews;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Founder only.'; end if;
  delete from public.reviews where id = p_review returning * into r;
  if not found then return; end if;
  update public.feedback set resolved = true where message like 'REVIEW REPORT ' || p_review || ':%';
  insert into public.notifications(user_id, title, body)
    select r.user_id, 'Your review was removed', s.title || '. It broke the review rules.' from public.studios s where s.id = r.studio_id;
end $$;

revoke all on function public.studio_set_block(uuid, uuid, boolean), public.studio_block_list(uuid), public.studio_review_list(uuid),
  public.studio_report_review(uuid), public.admin_remove_review(uuid) from public, anon;
grant execute on function public.studio_set_block(uuid, uuid, boolean), public.studio_block_list(uuid), public.studio_review_list(uuid),
  public.studio_report_review(uuid), public.admin_remove_review(uuid) to authenticated;

-- Notifications that name a booking ("Studio · date · time") remember which one, so they can be opened.
create function public.link_notification() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.booking_id is null and new.body like '% · %' then
    select b.id into new.booking_id from public.bookings b join public.studios s on s.id = b.studio_id
    where starts_with(new.body, s.title || ' · ' || b.booking_date || ' · ' || b.time_slot)
      and (b.user_id = new.user_id or s.owner_id = new.user_id
        or exists (select 1 from public.studio_staff t where t.studio_id = s.id and t.user_id = new.user_id)
        or exists (select 1 from public.profiles p where p.id = new.user_id and p.role = 'founder'))
    order by b.created_at desc limit 1;
  end if;
  return new;
end $$;
revoke all on function public.link_notification() from public, anon, authenticated;
create trigger link_notification before insert on public.notifications for each row execute function public.link_notification();

update public.notifications n set booking_id = (select b.id from public.bookings b join public.studios s on s.id = b.studio_id
  where starts_with(n.body, s.title || ' · ' || b.booking_date || ' · ' || b.time_slot) and (b.user_id = n.user_id or s.owner_id = n.user_id)
  order by b.created_at desc limit 1)
where n.booking_id is null and n.body like '% · %';

create or replace function public.ban_appeal(p_text text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if length(trim(coalesce(p_text,''))) < 10 then raise exception 'Write at least a sentence.'; end if;
  update public.banned_users set appeal = left(trim(p_text), 1000), appealed_at = now() where user_id = auth.uid() and appealed_at is null;
  if not found then raise exception 'You have already sent your appeal.'; end if;
  insert into public.notifications(user_id, title, body)
  select p.id, 'Ban appeal', coalesce((select email from public.profiles where id = auth.uid()),'A user') || ' · tap to read it.'
  from public.profiles p where p.role = 'founder';
end $$;
