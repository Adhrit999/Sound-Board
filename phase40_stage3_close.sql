-- Stronger word filter (digits-for-letters, stretched and spaced letters, slurs).
create or replace function public.has_abuse(t text) returns boolean language sql immutable set search_path=public as $$
  with a as (select translate(lower(coalesce(t,'')),'@013457$!','aoieastsi') as x),
  b as (select x, regexp_replace(regexp_replace(x,'(?<=\m\w)[\s._*-]+(?=\w\M)','','g'),'(\w)\1{2,}','\1\1','g') as y from a)
  select (x||' '||y) ~ '(n+i+g{2,}(a|e|u)|f+a+g{2,}o|f+u+c+k|motherf|madarch|beh?[ae]nch[ou]d|bhench|bhosd|chut[iy]y|lawd[ae]|lund\M)'
      or (x||' '||y) ~ '\m(shit\w*|bitch\w*|asshole\w*|bastard\w*|cunt\w*|porn\w*|nudes?|dick(head)?s?|pussy|slut\w*|whore\w*|retard\w*|rape\w*|randi|gandu|harami|chink|kike)\M'
  from b $$;
do $$ declare d text := pg_get_functiondef('public.message_problem'::regproc); begin
  d := regexp_replace(d, 'if t ~ ''\\m\(fuck[^\n]*then', 'if public.has_abuse(t) then');
  if position('has_abuse' in d) = 0 then raise exception 'filter not patched'; end if;
  execute d; end $$;

-- Founder is no longer handed out by email address at sign-up.
do $$ declare d text := pg_get_functiondef('public.handle_new_user'::regproc); begin
  d := replace(d, 'case when new.email = ''khannaadhrit@gmail.com'' then ''founder'' else ''user'' end', '''user''');
  if position('khannaadhrit' in d) > 0 then raise exception 'founder not patched'; end if;
  execute d; end $$;

-- A weekly series cut below two sessions stops being a series.
do $$ declare d text := pg_get_functiondef('public.series_drop'::regproc); begin
  d := replace(d, '+ public.addons_sum(b.addons)', '+ public.addons_sum(b.addons), series_id = null');
  if position('series_id = null' in d) = 0 then raise exception 'series not patched'; end if;
  execute d; end $$;

-- Read receipts.
create table public.chat_reads(booking_id uuid references public.bookings(id) on delete cascade, user_id uuid, last_id bigint not null, primary key(booking_id,user_id));
alter table public.chat_reads enable row level security;
revoke all on public.chat_reads from anon, authenticated;
create function public.mark_read(p_booking uuid) returns bigint language plpgsql security definer set search_path=public as $$
begin
  if public.chat_header(p_booking) is null then return 0; end if;
  insert into public.chat_reads select p_booking, auth.uid(), coalesce(max(id),0) from public.booking_messages where booking_id=p_booking
    on conflict (booking_id,user_id) do update set last_id=excluded.last_id;
  return coalesce((select max(last_id) from public.chat_reads where booking_id=p_booking and user_id<>auth.uid()),0);
end $$;

-- A one-use code for one customer, sent in their chat.
alter table public.coupons add column for_user uuid;
create function public.chat_coupon(p_booking uuid, p_percent int) returns text language plpgsql security definer set search_path=public as $$
declare b public.bookings; c text;
begin
  select * into b from public.bookings where id=p_booking;
  if b.id is null or not coalesce(public.manages(b.studio_id),false) or b.user_id=auth.uid() then return 'Only the studio can do that.'; end if;
  if not public.chat_open(p_booking) then return 'This chat is closed.'; end if;
  if p_percent is null or p_percent not between 1 and 50 then return 'Choose 1 to 50 percent.'; end if;
  if (select count(*) from public.coupons where studio_id=b.studio_id and for_user=b.user_id and created_at > now()-interval '1 day') >= 2 then return 'This customer already got two codes today.'; end if;
  c := 'SB' || translate(upper(substr(md5(gen_random_uuid()::text),1,8)),'0123456789','GHJKLMNPQR');
  insert into public.coupons(studio_id, code, percent, expires, max_uses, for_user) values (b.studio_id, c, p_percent, current_date+30, 1, b.user_id);
  insert into public.booking_messages(booking_id, sender_id, from_studio, body) values (p_booking, auth.uid(), true, 'Your personal code is '||c||': '||p_percent||'% off your next booking here, valid 30 days.');
  return '';
end $$;
create function public.guard_personal_coupon() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if new.coupon_code is not null and exists(select 1 from public.coupons where upper(code)=upper(new.coupon_code) and studio_id=new.studio_id and for_user is not null and for_user<>new.user_id) then raise exception 'That code belongs to another customer.'; end if;
  return new;
end $$;
create trigger bookings_aa_personal_coupon before insert on public.bookings for each row execute function public.guard_personal_coupon();

-- One reminder to the studio when an advance is still unconfirmed after 30 minutes.
create table public.advance_reminders(booking_id uuid primary key references public.bookings(id) on delete cascade);
alter table public.advance_reminders enable row level security;
revoke all on public.advance_reminders from anon, authenticated;
create function public.remind_advances() returns void language sql security definer set search_path=public as $$
  with due as (
    insert into public.advance_reminders select b.id from public.bookings b join public.studio_upi u on u.studio_id=b.studio_id
    where b.status in ('pending','confirmed') and b.payment_status<>'paid' and b.created_at < now()-interval '30 minutes' and b.booking_date >= current_date
      and not exists(select 1 from public.booking_advances a where a.booking_id=b.id and a.received_at is not null)
    on conflict do nothing returning booking_id)
  insert into public.notifications(user_id,title,body) select s.owner_id, 'Advance not confirmed yet', s.title||' · '||b.booking_date||' · '||b.time_slot
  from due join public.bookings b on b.id=due.booking_id join public.studios s on s.id=b.studio_id where s.owner_id is not null $$;
revoke all on function public.remind_advances() from public, anon, authenticated;
revoke all on function public.mark_read(uuid), public.chat_coupon(uuid,int) from public, anon;
grant execute on function public.mark_read(uuid), public.chat_coupon(uuid,int) to authenticated;
select cron.schedule('advance-reminders','*/15 * * * *','select public.remind_advances()');

do $$ declare d text := pg_get_functiondef('public.chat_header'::regproc); begin
  d := replace(d, '''studio_id'', s.id,', '''studio_id'', s.id, ''when'', b.booking_date||'' at ''||b.time_slot, ''status'', b.status,');
  execute d; end $$;
do $$ declare d text := pg_get_functiondef('public.my_chats'::regproc); begin
  d := replace(d, 'm.body, m.id', 'case when public.has_abuse(m.body) then ''Message hidden'' else m.body end, m.id');
  execute d; end $$;
