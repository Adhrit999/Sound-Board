-- Already applied live, do not rerun.
-- phase101_upgrades (20270102073345)
alter table public.bookings drop constraint if exists bookings_hours_check;
alter table public.bookings add constraint bookings_hours_check check (hours between 1 and 12);
do $m$ declare d text; begin
  d := pg_get_functiondef('public.taken_slots(uuid,date,text[],integer)'::regprocedure);
  execute replace(d, '1), 4))', '1), 12))');
  d := pg_get_functiondef('public.booking_price(uuid,text,integer,text,boolean)'::regprocedure);
  d := replace(d, 'not between 1 and 4', 'not between 1 and 12');
  execute replace(d, 'studio_id = p_studio)', 'studio_id = p_studio or studio_id = (select parent_id from public.studios where id = p_studio))');
end $m$;
update public.studios set vacation_from = null, vacation_to = null where vacation_from is not null;
do $m$ declare d text; begin
  d := pg_get_functiondef('public.slot_busy(uuid,date,text,integer,uuid)'::regprocedure);
  execute replace(d, ' or coalesce(p_date between s.vacation_from and s.vacation_to, false)', '');
  execute (select string_agg('revoke execute on function ' || oid::regprocedure || ' from public, anon, authenticated', ';') from pg_proc where proname = 'studio_set_vacation' and pronamespace = 'public'::regnamespace);
end $m$;
alter table public.studios add column if not exists parent_id uuid references public.studios(id) on delete cascade;
alter table public.studios add column if not exists room_name text;
do $m$ declare d text; f text; begin
  foreach f in array array['public.guard_studio()', 'public.ai_hold_studio()'] loop
    d := pg_get_functiondef(f::regprocedure);
    execute regexp_replace(d, '\mbegin\M', E'begin\n  if current_setting(''app.sync'', true) = ''1'' then return new; end if;');
  end loop;
  d := pg_get_functiondef('public.dashboard_bookings(uuid)'::regprocedure);
  execute replace(d, 'b.studio_id = p_studio_id)', 'b.studio_id = p_studio_id or s.parent_id = p_studio_id)');
end $m$;

create or replace function public.add_room(p_studio uuid, p_price numeric) returns uuid
language plpgsql security definer set search_path to 'public', 'extensions', 'pg_temp' as $$
declare p public.studios; r public.studios; n int; label text;
begin
  select * into p from public.studios where id = p_studio and parent_id is null for update;
  if p.id is null or not (coalesce(public.is_founder(), false) or coalesce(p.owner_id = auth.uid(), false)) then raise exception 'Only the studio owner can add a room.'; end if;
  if p_price is null or p_price not between 1 and 100000 then raise exception 'Price must be from 1 to 100000.'; end if;
  select count(*) into n from public.studios where parent_id = p.id;
  if n >= 5 then raise exception 'A studio can have up to 6 rooms.'; end if;
  select 'Room ' || c into label from unnest(array['B','C','D','E','F']) c
    where not exists (select 1 from public.studios where parent_id = p.id and room_name = 'Room ' || c) order by c limit 1;
  r := p;
  r.id := gen_random_uuid(); r.parent_id := p.id; r.room_name := label; r.price_per_hour := p_price;
  r.title := left(p.title, 70) || ' – ' || label; r.slug := null; r.slot_prices := '{}'; r.audio_urls := '{}';
  r.created_at := now(); r.updated_at := now();
  perform set_config('app.sync', '1', true);
  insert into public.studios select r.*;
  update public.studios set room_name = 'Room A' where id = p.id and room_name is null;
  perform set_config('app.sync', '0', true);
  insert into public.studio_contacts select (jsonb_populate_record(c, jsonb_build_object('studio_id', r.id))).* from public.studio_contacts c where c.studio_id = p.id on conflict do nothing;
  insert into public.commission_terms select (jsonb_populate_record(c, jsonb_build_object('studio_id', r.id))).* from public.commission_terms c where c.studio_id = p.id on conflict do nothing;
  insert into public.studio_staff select (jsonb_populate_record(c, jsonb_build_object('studio_id', r.id))).* from public.studio_staff c where c.studio_id = p.id on conflict do nothing;
  insert into public.studio_blocks select (jsonb_populate_record(c, jsonb_build_object('studio_id', r.id))).* from public.studio_blocks c where c.studio_id = p.id on conflict do nothing;
  return r.id;
end $$;

create or replace function public.remove_room(p_room uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r public.studios;
begin
  select * into r from public.studios where id = p_room and parent_id is not null;
  if r.id is null or not (coalesce(public.is_founder(), false) or coalesce(r.owner_id = auth.uid(), false)) then raise exception 'Only the studio owner can remove a room.'; end if;
  if exists (select 1 from public.bookings where studio_id = r.id) then raise exception 'This room has booking history, so it cannot be removed.'; end if;
  delete from public.commission_terms where studio_id = r.id;
  delete from public.studios where id = r.id;
end $$;

create or replace function public.sync_rooms() returns trigger
language plpgsql security definer set search_path to 'public', 'extensions', 'pg_temp' as $$
begin
  if new.parent_id is null and (new.owner_id, new.status, new.verified, new.paused, new.title) is distinct from (old.owner_id, old.status, old.verified, old.paused, old.title) then
    perform set_config('app.sync', '1', true);
    update public.studios set owner_id = new.owner_id, status = new.status, verified = new.verified, paused = new.paused,
      title = left(new.title, 70) || ' – ' || room_name where parent_id = new.id;
    perform set_config('app.sync', '0', true);
  end if;
  return null;
end $$;
create trigger zz_sync_rooms after update on public.studios for each row execute function public.sync_rooms();

create or replace function public.mirror_to_rooms() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare sid uuid; room uuid;
begin
  if tg_op = 'DELETE' then sid := old.studio_id; else sid := new.studio_id; end if;
  for room in select id from public.studios where parent_id = sid loop
    execute format('delete from public.%I where studio_id = $1', tg_table_name) using room;
    execute format('insert into public.%1$I select (jsonb_populate_record(c, jsonb_build_object(''studio_id'', $1))).* from public.%1$I c where c.studio_id = $2', tg_table_name) using room, sid;
  end loop;
  return null;
end $$;
create trigger zz_rooms after insert or update or delete on public.studio_staff for each row execute function public.mirror_to_rooms();
create trigger zz_rooms after insert or update or delete on public.studio_blocks for each row execute function public.mirror_to_rooms();

drop function public.studio_listings();
create function public.studio_listings()
returns table(id uuid, title text, description text, address text, price numeric, services text[], genres text[], verified boolean, lat double precision, lng double precision, cover text, phone text, hours text, capacity text, slots text[], parent_id uuid, room_name text)
language sql stable security definer set search_path to 'public', 'extensions' as $$
  select s.id, s.title::text, s.description::text, s.address::text, s.price_per_hour::numeric, s.services::text[], s.genres::text[], s.verified,
    st_y(s.location::geometry), st_x(s.location::geometry),
    coalesce(s.cover_photo_url, (select p.url from public.studio_photos p where p.studio_id = s.id and p.approved limit 1))::text,
    s.phone, s.hours, s.capacity, s.slots, s.parent_id, s.room_name
  from public.studios s where s.status = 'published' or s.owner_id = auth.uid() or coalesce(public.is_admin(), false);
$$;
grant execute on function public.studio_listings() to anon, authenticated;

create or replace function public.guard_application_ai() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare c record; passed boolean;
begin
  if auth.uid() is null then return new; end if;
  if public.looks_mashed(new.studio_name) or public.looks_mashed(new.area) or new.studio_name ~* '([[:alpha:]]{3,6})\1\1' then
    raise exception 'Write your real studio name and area.'; end if;
  select enabled, strict into c from public.ai_config where id = 1;
  if c.enabled then
    select ok into passed from public.ai_passes where user_id = auth.uid() and kind = 'studio application'
      and hash = public.ai_hash('Studio name: ' || new.studio_name || E'\nArea: ' || new.area) and created_at > now() - interval '1 hour' order by id desc limit 1;
    if passed is false then raise exception 'That does not look like a real studio name and area. Please check them.'; end if;
    if passed is null and c.strict then raise exception 'We could not check your application. Refresh the page and try again.'; end if;
  end if;
  return new;
end $$;
create trigger zz_ai_application before insert on public.studio_applications for each row execute function public.guard_application_ai();

create or replace function public.founder_wipe_studio(p_studio uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare ids uuid[]; name text;
begin
  if not coalesce(public.is_founder(), false) then raise exception 'Founder only.'; end if;
  select title into name from public.studios where id = p_studio;
  if name is null then raise exception 'Studio not found.'; end if;
  select array_agg(id) into ids from public.studios where id = p_studio or parent_id = p_studio;
  if exists (select 1 from public.bookings where studio_id = any(ids) and (status in ('confirmed','completed') or payment_status = 'paid'))
     or exists (select 1 from public.commission_payments where studio_id = any(ids)) then
    raise exception 'This studio has confirmed or completed bookings, so wiping it would change your revenue. Pause it instead.'; end if;
  delete from public.commission_terms where studio_id = any(ids);
  delete from public.studios where id = p_studio;
  delete from public.studio_applications where lower(studio_name) = lower(name);
end $$;

create or replace function public.request_review(p_studio uuid) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare s public.studios;
begin
  select * into s from public.studios where id = p_studio and owner_id = auth.uid() and status = 'draft';
  if s.id is null then raise exception 'This studio is not waiting to be listed.'; end if;
  if length(btrim(coalesce(s.description,''))) < 30 or coalesce(btrim(s.hours),'') = ''
     or not exists (select 1 from public.studio_photos where studio_id = s.id) then raise exception 'Add a description, hours and a photo first.'; end if;
  if exists (select 1 from public.notifications where title = 'Studio ready to review' and body like s.title || ' %' and created_at > now() - interval '12 hours') then
    raise exception 'Already sent. We will check it soon.'; end if;
  insert into public.notifications(user_id, title, body) select id, 'Studio ready to review', s.title || ' has its details and photos. Verify it to list it.' from public.profiles where role = 'founder';
end $$;

revoke execute on function public.add_room(uuid,numeric), public.remove_room(uuid), public.founder_wipe_studio(uuid), public.request_review(uuid) from public, anon;
grant execute on function public.add_room(uuid,numeric), public.remove_room(uuid), public.founder_wipe_studio(uuid), public.request_review(uuid) to authenticated;
revoke execute on function public.sync_rooms(), public.mirror_to_rooms(), public.guard_application_ai() from public, anon, authenticated;

create or replace function public.notification_12h() returns trigger
language plpgsql set search_path to 'public', 'pg_temp' as $$
declare m text;
begin
  for m in select distinct (regexp_matches(coalesce(new.title,'') || ' ' || coalesce(new.body,''), '\m(?:[01][0-9]|2[0-3]):[0-5][0-9](?::00)?\M(?!\s*[AP]M)', 'g'))[1] loop
    new.title := regexp_replace(new.title, '\m' || m || '\M(?!\s*[AP]M)', to_char(m::time, 'FMHH12:MI AM'), 'g');
    new.body := regexp_replace(new.body, '\m' || m || '\M(?!\s*[AP]M)', to_char(m::time, 'FMHH12:MI AM'), 'g');
  end loop;
  return new;
end $$;
create trigger zz_12h before insert on public.notifications for each row execute function public.notification_12h();

-- phase101_application_check_fix (20270102073402)
do $m$ declare d text; begin
  d := pg_get_functiondef('public.guard_application_ai()'::regprocedure);
  d := replace(d, 'declare c record; passed boolean;', 'declare c public.ai_config; passed boolean;');
  d := replace(d, 'select enabled, strict into c from public.ai_config where id = 1;', 'select * into c from public.ai_config where id = 1;');
  execute d;
end $m$;

-- phase101_application_check_fix2 (20270102073424)
do $m$ begin
  execute replace(pg_get_functiondef('public.guard_application_ai()'::regprocedure), 'and c.strict then', 'and (to_jsonb(c)->>''strict'')::boolean then');
end $m$;
