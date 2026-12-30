-- Stage 2: 50% advance by the studio's own UPI, and a filtered chat on each booking.
-- Sound Board never holds the money; the studio confirms it arrived.
create table public.studio_upi(
  studio_id uuid primary key references public.studios(id) on delete cascade,
  upi_id text not null check (upi_id ~ '^[A-Za-z0-9._-]{2,64}@[A-Za-z][A-Za-z0-9.]{1,32}$'));
alter table public.studio_upi enable row level security;
revoke all on public.studio_upi from anon, authenticated;
grant select, insert, update, delete on public.studio_upi to authenticated;
create policy manage_upi on public.studio_upi for all to authenticated using (public.manages(studio_id)) with check (public.manages(studio_id));

create table public.booking_advances(
  booking_id uuid primary key references public.bookings(id) on delete cascade,
  amount numeric not null check (amount > 0),
  utr text not null unique check (utr ~ '^[0-9]{12}$'),
  claimed_at timestamptz not null default now(),
  received_at timestamptz);
alter table public.booking_advances enable row level security;
revoke all on public.booking_advances from anon, authenticated;
grant select on public.booking_advances to authenticated;
create policy read_advance on public.booking_advances for select to authenticated using (
  exists(select 1 from public.bookings b where b.id=booking_id and (b.user_id=auth.uid() or public.manages(b.studio_id))));

create table public.booking_messages(
  id bigint generated always as identity primary key,
  booking_id uuid not null references public.bookings(id) on delete cascade,
  sender_id uuid not null,
  from_studio boolean not null,
  body text not null check (length(body) between 1 and 300),
  created_at timestamptz not null default now());
create index on public.booking_messages(booking_id, id);
create index on public.booking_messages(sender_id, created_at);
alter table public.booking_messages enable row level security;
revoke all on public.booking_messages from anon, authenticated;
grant select on public.booking_messages to authenticated;
create policy read_messages on public.booking_messages for select to authenticated using (
  exists(select 1 from public.bookings b where b.id=booking_id and (b.user_id=auth.uid() or public.manages(b.studio_id) or public.is_staff(b.studio_id))));

-- Open until 24 hours after the session ends.
create function public.chat_open(p_booking uuid) returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.bookings b where b.id=p_booking
    and (b.user_id=auth.uid() or public.manages(b.studio_id) or public.is_staff(b.studio_id))
    and b.status in ('pending','confirmed','completed')
    and (now() at time zone 'Asia/Kolkata') < b.booking_date + b.time_slot::time + make_interval(hours => b.hours + 24))
$$;

-- Returns why a message is not allowed, or '' if it is fine.
create function public.message_problem(p_body text) returns text language plpgsql immutable set search_path=public as $$
declare t text := lower(coalesce(p_body,'')); digits text;
begin
  if t ~ '@' or t ~ '(https?:|www\.|\.(com|in|me|io|co|net|org)\M)' then return 'Links, emails and UPI IDs are not allowed here.'; end if;
  if t ~ '\m(whats ?app|wa ?me|telegram|instagram|insta|snapchat|discord)\M' then return 'Keep the conversation on Sound Board.'; end if;
  digits := regexp_replace(t, '\m\d{1,2}[/-]\d{1,2}[/-]\d{2,4}\M', ' ', 'g');
  digits := regexp_replace(digits, '(?<=\d)[\s._()*-]+(?=\d)', '', 'g');
  if digits ~ '\d{7,}' or t ~ '((zero|one|two|three|four|five|six|seven|eight|nine)\W*){6,}' then return 'Phone numbers are not allowed here.'; end if;
  if t ~ '\m(fuck\w*|shit\w*|bitch\w*|asshole\w*|bastard\w*|cunt\w*|madarchod\w*|behenchod\w*|bhenchod\w*|bhosd\w*|chutiy\w*|randi|gandu|harami)\M' then return 'Please keep it respectful.'; end if;
  return '';
end $$;

create function public.send_message(p_booking uuid, p_body text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; s public.studios; msg text := trim(coalesce(p_body,'')); why text; studio_side boolean;
begin
  if auth.uid() is null or not public.chat_open(p_booking) then return 'This chat is closed.'; end if;
  if msg = '' then return 'Write a message first.'; end if;
  if length(msg) > 300 then return 'Keep it under 300 characters.'; end if;
  why := public.message_problem(msg); if why <> '' then return why; end if;
  perform pg_advisory_xact_lock(hashtext(auth.uid()::text));
  if (select count(*) from public.booking_messages where sender_id=auth.uid() and created_at > now()-interval '10 minutes') >= 15 then return 'Too many messages. Wait a few minutes.'; end if;
  if msg = (select body from public.booking_messages where booking_id=p_booking and sender_id=auth.uid() order by id desc limit 1) then return 'You already sent that.'; end if;
  -- Also catch a number split across this sender's recent messages.
  if public.message_problem(concat_ws(' ', (select string_agg(body, ' ' order by id) from (select id, body from public.booking_messages where booking_id=p_booking and sender_id=auth.uid() and body ~ '^[\d\s.-]+$' order by id desc limit 3) x), msg)) <> '' and msg ~ '^[\d\s.-]+$' then return 'Phone numbers are not allowed here.'; end if;
  select * into b from public.bookings where id=p_booking;
  select * into s from public.studios where id=b.studio_id;
  studio_side := b.user_id is distinct from auth.uid();
  insert into public.booking_messages(booking_id, sender_id, from_studio, body) values (p_booking, auth.uid(), studio_side, msg);
  insert into public.notifications(user_id, title, body)
    select u, 'New message', s.title||' · '||b.booking_date||' · '||b.time_slot
    from (select b.user_id as u where studio_side
          union select s.owner_id where not studio_side
          union select t.user_id from public.studio_staff t where not studio_side and t.studio_id=b.studio_id) r
    where u is not null and u <> auth.uid()
      and not exists(select 1 from public.notifications n where n.user_id=r.u and n.title='New message' and n.body=s.title||' · '||b.booking_date||' · '||b.time_slot and not n.read);
  return '';
end $$;

create function public.advance_info(p_booking uuid) returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('upi', u.upi_id, 'studio', s.title, 'status', b.status,
    'amount', coalesce(a.amount, round(b.price * 0.5)), 'utr', a.utr, 'claimed', a.booking_id is not null, 'received', a.received_at is not null, 'paid', b.payment_status='paid')
  from public.bookings b join public.studios s on s.id=b.studio_id
  left join public.studio_upi u on u.studio_id=b.studio_id left join public.booking_advances a on a.booking_id=b.id
  where b.id=p_booking and (b.user_id=auth.uid() or public.manages(b.studio_id))
$$;

create function public.claim_advance(p_booking uuid, p_utr text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; s public.studios;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or b.user_id is distinct from auth.uid() then return 'This is not your booking.'; end if;
  if b.status <> 'confirmed' or b.payment_status = 'paid' then return 'The advance can be paid once the studio accepts.'; end if;
  if not exists(select 1 from public.studio_upi where studio_id=b.studio_id) then return 'This studio has not set up UPI yet.'; end if;
  if coalesce(trim(p_utr),'') !~ '^[0-9]{12}$' then return 'Enter the 12-digit UPI reference number (UTR).'; end if;
  if exists(select 1 from public.booking_advances where booking_id=p_booking) then return 'Already submitted.'; end if;
  begin
    insert into public.booking_advances(booking_id, amount, utr) values (p_booking, round(b.price*0.5), trim(p_utr));
  exception when unique_violation then return 'That reference number was already used.'; end;
  select * into s from public.studios where id=b.studio_id;
  if s.owner_id is not null then insert into public.notifications(user_id,title,body) values (s.owner_id, 'Advance to check', s.title||' · '||b.booking_date||' · '||b.time_slot); end if;
  return '';
end $$;

create function public.confirm_advance(p_booking uuid, p_action text) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; title text; n int;
begin
  select * into b from public.bookings where id=p_booking for update;
  if b.id is null or auth.uid() is null or not coalesce(public.manages(b.studio_id),false) then return 'Only the studio can do that.'; end if;
  if p_action = 'received' then update public.booking_advances set received_at=now() where booking_id=p_booking and received_at is null; title := 'Advance received';
  elsif p_action = 'reject' then delete from public.booking_advances where booking_id=p_booking and received_at is null; title := 'Advance not found: check the reference';
  elsif p_action = 'undo' then update public.booking_advances set received_at=null where booking_id=p_booking and received_at is not null; title := 'Advance marked as not received';
  else return 'Unknown action.'; end if;
  get diagnostics n = row_count;
  if n = 0 then return 'Nothing to change. Reopen the booking.'; end if;
  insert into public.notifications(user_id,title,body) select b.user_id, title, s.title||' · '||b.booking_date||' · '||b.time_slot from public.studios s where s.id=b.studio_id;
  return '';
end $$;

revoke all on function public.chat_open(uuid), public.message_problem(text), public.send_message(uuid,text), public.advance_info(uuid), public.claim_advance(uuid,text), public.confirm_advance(uuid,text) from public, anon;
grant execute on function public.chat_open(uuid), public.send_message(uuid,text), public.advance_info(uuid), public.claim_advance(uuid,text), public.confirm_advance(uuid,text) to authenticated;
