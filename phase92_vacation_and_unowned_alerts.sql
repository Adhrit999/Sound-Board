-- Phase 92: vacation mode, founder alerts for unowned studios, chat anti-bypass.

-- 1. Vacation. slot_busy() feeds search, availability, booking and reschedule checks.
alter table public.studios add column if not exists vacation_from date, add column if not exists vacation_to date;
alter table public.studios drop constraint if exists studios_vacation_ok;
alter table public.studios add constraint studios_vacation_ok check (
  (vacation_from is null and vacation_to is null) or
  (vacation_from is not null and vacation_to is not null and vacation_to - vacation_from between 0 and 180));

create or replace function public.slot_busy(p_studio uuid, p_date date, p_time text, p_hours integer, p_ignore uuid default null)
returns boolean language sql stable security definer set search_path to 'public','pg_temp' as $$
  select exists (select 1 from public.studios s where s.id = p_studio
           and (extract(dow from p_date)::int = any(s.closed_days) or coalesce(p_date between s.vacation_from and s.vacation_to, false)))
      or exists (select 1 from public.bookings b where b.studio_id = p_studio and b.booking_date = p_date
           and b.status in ('pending','confirmed') and b.id is distinct from p_ignore
           and (p_date + p_time::time) < (b.booking_date + b.time_slot::time) + make_interval(hours => b.hours)
           and (b.booking_date + b.time_slot::time) < (p_date + p_time::time) + make_interval(hours => p_hours))
      or exists (select 1 from public.studio_blocked_slots x where x.studio_id = p_studio and x.blocked_date = p_date
           and (x.start_time is null or x.end_time is null
             or ((p_date + p_time::time) < (p_date + x.end_time) and (p_date + x.start_time) < (p_date + p_time::time) + make_interval(hours => p_hours))));
$$;

create or replace function public.studio_set_vacation(p_studio uuid, p_from date, p_to date)
returns void language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare today date := (now() at time zone 'Asia/Kolkata')::date; v_title text;
begin
  if auth.uid() is null or not coalesce(public.manages(p_studio), false) then raise exception 'Only the studio owner can set a vacation.'; end if;
  if (p_from is null) <> (p_to is null) then raise exception 'Pick both dates.'; end if;
  if p_from is not null and (p_to < p_from or p_to < today or p_to - p_from > 180) then
    raise exception 'Pick an end date from today onwards, up to 180 days after the start.'; end if;
  update public.studios set vacation_from = p_from, vacation_to = p_to where id = p_studio returning title into v_title;
  if not coalesce(public.is_admin(), false) then
    insert into public.notifications(user_id, title, body)
    select id, case when p_from is null then 'Studio vacation ended' else 'Studio vacation set' end,
           v_title || coalesce(' · ' || p_from || ' to ' || p_to, '')
    from public.profiles where role = 'founder';
  end if;
end $$;
revoke all on function public.studio_set_vacation(uuid,date,date) from public, anon;
grant execute on function public.studio_set_vacation(uuid,date,date) to authenticated;

-- 2. Unowned studios: requests, cancellations and reschedules go to the founder.
create or replace function public.notify_booking()
returns trigger language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare v_title text; v_owner uuid; v_label text;
begin
  select s.title, s.owner_id into v_title, v_owner from public.studios s where s.id = new.studio_id;
  if tg_op = 'INSERT' then
    if new.status = 'pending' then
      insert into public.notifications (user_id, title, body)
      select u, 'New booking request', v_title || ' · ' || new.booking_date || ' · ' || new.time_slot
      from (select v_owner as u where v_owner is not null
            union select id from public.profiles where role = 'founder' and v_owner is null) r;
    end if;
  elsif new.status is distinct from old.status and new.status in ('confirmed','declined') then
    v_label := 'Booking ' || new.status;
    if new.status = 'declined' and (new.booking_date + new.time_slot::time) <= (now() at time zone 'Asia/Kolkata') then
      v_label := 'Request expired';
    end if;
    insert into public.notifications (user_id, title, body)
    values (new.user_id, v_label, v_title || ' · ' || new.booking_date || ' · ' || new.time_slot);
  end if;
  return new;
end $$;

create or replace function public.notify_cancel()
returns trigger language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare v_title text; v_owner uuid; v_when text := new.booking_date || ' · ' || new.time_slot;
begin
  select s.title, s.owner_id into v_title, v_owner from public.studios s where s.id = new.studio_id;
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    if auth.uid() is distinct from new.user_id then
      insert into public.notifications (user_id, title, body) values (new.user_id, 'Booking cancelled', v_title || ' · ' || v_when);
    end if;
    insert into public.notifications (user_id, title, body)
    select u, 'Booking cancelled', v_title || ' · ' || v_when
    from (select v_owner as u where v_owner is not null
          union select id from public.profiles where role = 'founder' and v_owner is null) r
    where u is distinct from auth.uid();
  elsif (new.booking_date <> old.booking_date or new.time_slot <> old.time_slot) and auth.uid() = new.user_id and v_owner is not null then
    insert into public.notifications (user_id, title, body) values (v_owner, 'Booking rescheduled', v_title || ' · ' || v_when);
  end if;
  return new;
end $$;

-- 3. Chat anti-bypass.
-- Checking copy only: compatibility forms (fullwidth, fancy fonts), invisible characters, other scripts' digits.
create or replace function public.chat_normalize(t text)
returns text language sql immutable set search_path to 'public' as $$
  select translate(
    regexp_replace(lower(normalize(coalesce(t,''), NFKC)),
      '[\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180E\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u206F\u20D0-\u20FF\u3164\uFE00-\uFE0F\uFEFF\uFFA0\U000E0000-\U000E007F]', '', 'g'),
    '०१२३४५६७८९০১২৩৪৫৬৭৮৯੦੧੨੩੪੫੬੭੮੯૦૧૨૩૪૫૬૭૮૯௦௧௨௩௪௫௬௭௮௯౦౧౨౩౪౫౬౭౮౯೦೧೨೩೪೫೬೭೮೯൦൧൨൩൪൫൬൭൮൯٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹асеорхуі',
    repeat('0123456789', 10) || 'aceopxyi')
$$;

-- Number words become digits, times/dates/prices are masked, then digit groups are joined.
create or replace function public.chat_digits(t text)
returns text language plpgsql immutable set search_path to 'public' as $$
declare d text := regexp_replace(t, '[\u2010-\u2015\u2212]', '-', 'g'); w text[]; i int;
begin
  w := array['zero|shunya|sunya','one|ek','two','three|teen','four|char','five|paanch|panch','six|chhe|cheh','seven|saat','eight|aath','nine|nau'];
  for i in 1..10 loop d := regexp_replace(d, '(?<![a-z])(' || w[i] || ')(?![a-z])', (i-1)::text, 'g'); end loop;
  d := regexp_replace(d, '\mtriple\s*(\d)', '\1\1\1', 'g');
  d := regexp_replace(d, '\mdouble\s*(\d)', '\1\1', 'g');
  d := regexp_replace(d, '(?<=\d)o(?=[\do])', '0', 'g');
  d := regexp_replace(d, '(?<=\d)o(?![a-z])', '0', 'g');
  d := regexp_replace(d, '(?<=\d)[a-z](?=\d)', '', 'g');
  d := regexp_replace(d, '\m(20\d\d-[01]\d-[0-3]\d|\d{1,2}[/-]\d{1,2}[/-]20\d\d)\M', ' x ', 'g');
  d := regexp_replace(d, '\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+20\d\d\M', ' x ', 'g');
  d := regexp_replace(d, '(?<![\d.:])([01]?\d|2[0-3])[:.](00|15|30|45)(?![.:]?\d)', ' x ', 'g');
  d := regexp_replace(d, '(?<![\d,])([1-9],?)?\d00\s*(-|to)\s*([1-9],?)?\d00(?![\d,])', ' x ', 'g');
  d := regexp_replace(d, '(₹|\mrs\.?|\minr)\s*\d{1,3}(00|50)(?!\d)', ' x ', 'g');
  d := regexp_replace(d, '(?<!\d)\d{1,3}(00|50)\s*(rs\M|rupees|inr\M|/-|/hr|per hour)', ' x ', 'g');
  return regexp_replace(d, '(?<=\d)[^a-z0-9₹]+(?=\d)', '', 'g');
end $$;

create or replace function public.chat_problem(p_body text)
returns text language plpgsql immutable set search_path to 'public' as $$
declare t text := public.chat_normalize(p_body); j text; both_ text; why text;
begin
  why := public.message_problem(t); if why <> '' then return why; end if;
  if public.chat_digits(t) ~ '\d{7,}' then return 'Phone numbers are not allowed here.'; end if;
  j := regexp_replace(t, '(?<=\m\w)[\s._*-]+(?=\w\M)', '', 'g');  -- "w h a t s a p p"
  both_ := t || ' | ' || j;
  if both_ ~ '\.(ly|gg|xyz|app|link|site|online|club|tv|info|biz|shop)\M' or t ~ '\mdot\s*(com|co\s*dot\s*in)\M' then
    return 'Links, emails and UPI IDs are not allowed here.'; end if;
  if both_ ~ '\m(whats ?app|watsapp|whatsap|wapp|telegram|instagram|insta|snapchat|discord|facebook|messenger|skype|gmail|yahoo|hotmail|linkedin)\M'
     or t ~ '\m((my|ur|your) (ig|fb|snap)|(ig|fb|snap) (id|handle))\M'
     or t ~ '\m(call|text|ping|msg|message|dm|sms) me\M'
     or t ~ '\m(my|your|ur) ((phone|mobile|contact|cell) )?(number|num)\M'
     or t ~ '\m(phone|mobile|contact) (no|num|number|details)\M'
     or t ~ '\m(book|deal)( with)?( me| us)? (directly|direct)\M'
     or t ~ '\m(outside|off|skip|avoid|bypass) (of )?(the )?(sound ?board|app|platform|website)\M'
     or t ~ '\mcancel (it |this |the booking )?and (pay|come|book)\M' then
    return 'Keep the conversation and booking on Sound Board.'; end if;
  if t ~ '\m(otp|cvv|net ?banking|password|card (number|details)|aadhaa?r|pan card)\M' then
    return 'Never share passwords, codes, card or ID details in chat.'; end if;
  if t ~ '\m(i ?(will|''ll|’ll|am going to|m going to)? ?(kill|stab|shoot|beat|hurt) (you|u)|jaan se maar|maar dunga|kill yourself|kys)\M' then
    return 'Threats are not allowed. This chat can be reported.'; end if;
  if t ~ '\m(cocaine|mdma|heroin|ganja|charas|lsd|meth)\M' then return 'Illegal items are not allowed here.'; end if;
  if public.has_abuse(t) or t ~ '\m(boli ?maga|sule ?maga|randike|horny|sext(ing)?)\M' then return 'Please keep it respectful.'; end if;
  return '';
end $$;

-- A number split over several messages from the same person.
create or replace function public.chat_split_number(p_booking uuid, p_msg text)
returns boolean language plpgsql stable security definer set search_path to 'public','pg_temp' as $$
declare cur text := public.chat_digits(public.chat_normalize(p_msg)); prev text; tail text; part text := '(?<!\d)\d{4,6}(?!\d)';
begin
  if cur !~ '\d' then return false; end if;
  select public.chat_digits(public.chat_normalize(body)) into prev from public.booking_messages
   where booking_id = p_booking and sender_id = auth.uid() and created_at > now() - interval '2 minutes'
   order by id desc limit 1;
  if cur ~ part and prev ~ part then return true; end if;
  -- short, number-only style pieces over 10 minutes
  if length(regexp_replace(cur, '[^a-z]', '', 'g')) > 6 then return false; end if;
  select string_agg(regexp_replace(d, '\D', '', 'g'), '' order by id) into tail from (
    select id, public.chat_digits(public.chat_normalize(body)) as d from public.booking_messages
     where booking_id = p_booking and sender_id = auth.uid() and created_at > now() - interval '10 minutes'
     order by id desc limit 12) x
   where length(regexp_replace(d, '[^a-z]', '', 'g')) <= 6;
  return length(coalesce(tail,'') || regexp_replace(cur, '\D', '', 'g')) >= 8 and tail is not null and tail <> '';
end $$;

revoke all on function public.chat_normalize(text), public.chat_digits(text), public.chat_problem(text), public.chat_split_number(uuid,text) from public, anon, authenticated;

create or replace function public.send_message(p_booking uuid, p_body text)
returns text language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare b public.bookings; s public.studios; msg text := trim(coalesce(p_body,'')); why text; studio_side boolean;
begin
  if auth.uid() is null or not public.chat_open(p_booking) then return 'This chat is closed.'; end if;
  if btrim(public.chat_normalize(msg)) = '' then return 'Write a message first.'; end if;
  if length(msg) > 300 then return 'Keep it under 300 characters.'; end if;
  why := public.chat_problem(msg); if why <> '' then return why; end if;
  perform pg_advisory_xact_lock(hashtext(auth.uid()::text));
  if (select count(*) from public.booking_messages where sender_id=auth.uid() and created_at > now()-interval '10 minutes') >= 15 then return 'Too many messages. Wait a few minutes.'; end if;
  if msg = (select body from public.booking_messages where booking_id=p_booking and sender_id=auth.uid() order by id desc limit 1) then return 'You already sent that.'; end if;
  if public.chat_split_number(p_booking, msg) then return 'Phone numbers are not allowed here.'; end if;
  select * into b from public.bookings where id=p_booking;
  select * into s from public.studios where id=b.studio_id;
  studio_side := b.user_id is distinct from auth.uid();
  if studio_side and not (coalesce(public.manages(b.studio_id),false) or public.staff_can(b.studio_id,'editor')) then return 'Your role is view only.'; end if;
  insert into public.booking_messages(booking_id, sender_id, from_studio, body) values (p_booking, auth.uid(), studio_side, msg);
  insert into public.notifications(user_id, title, body)
    select u, 'New message', s.title||' · '||b.booking_date||' · '||b.time_slot
    from (select b.user_id as u where studio_side
          union select s.owner_id where not studio_side
          union select id from public.profiles where role='founder' and not studio_side and s.owner_id is null
          union select t.user_id from public.studio_staff t where not studio_side and t.studio_id=b.studio_id and t.role in ('editor','manager')) r
    where u is not null and u <> auth.uid()
      and not exists(select 1 from public.notifications n where n.user_id=r.u and n.title='New message' and n.body=s.title||' · '||b.booking_date||' · '||b.time_slot and not n.read);
  return '';
end $$;
