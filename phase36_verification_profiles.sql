-- Stage 3. Applied 30 Dec 2026. Do not run again.
alter table public.profiles add column profile_public boolean not null default true;
create or replace function public.is_vip(p uuid) returns boolean language sql stable set search_path=public as $$ select false $$;
revoke execute on function public.set_vip(text,integer) from authenticated;

create function public.is_verified(p uuid) returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.bookings where user_id=p and checked_in_at is not null) $$;
revoke all on function public.is_verified(uuid) from public, anon, authenticated;
create function public.my_status() returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('verified', public.is_verified(auth.uid()) or public.is_admin(), 'username', p.username, 'public', p.profile_public) from public.profiles p where p.id=auth.uid() $$;

do $$ declare d text; begin
  d := pg_get_functiondef('public.limit_rows()'::regprocedure);
  d := regexp_replace(d, '\(case when public\.is_vip\(auth\.uid\(\)\) then 8 else 3 end\) then\s+raise exception ''You have reached your limit of upcoming bookings\. Cancel one or wait until it is done\.'';',
    '(case when public.is_verified(auth.uid()) then 3 else 1 end) then
      raise exception ''%'', case when public.is_verified(auth.uid()) then ''You have reached your limit of upcoming bookings. Cancel one or wait until it is done.'' else ''Until you attend your first session you can have one booking at a time.'' end;');
  if position('is_verified' in d) = 0 then raise exception 'limit_rows did not match'; end if;
  execute d;
  d := pg_get_functiondef('public.book_series(uuid,date,text,integer,integer,text,text)'::regprocedure);
  d := replace(d, 'perform pg_advisory_xact_lock(hashtext(''series''', 'if not (public.is_verified(auth.uid()) or public.is_admin()) then raise exception ''Weekly repeat unlocks after your first attended session.''; end if;
  perform pg_advisory_xact_lock(hashtext(''series''');
  if position('is_verified' in d) = 0 then raise exception 'book_series did not match'; end if;
  execute d;
end $$;

create function public.has_abuse(t text) returns boolean language sql immutable set search_path=public as $$
  select lower(coalesce(t,'')) ~ '\m(fuck\w*|shit\w*|bitch\w*|asshole\w*|bastard\w*|cunt\w*|porn\w*|nude\w*|madarchod\w*|behenchod\w*|bhenchod\w*|bhosd\w*|chutiy\w*|randi|gandu|harami)\M' $$;

create unique index profiles_username_unique on public.profiles (lower(username)) where username is not null;
create function public.guard_username() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if new.username is not null and (tg_op='INSERT' or new.username is distinct from old.username) then
    if new.username !~ '^[A-Za-z0-9_.]{3,20}$' or new.username ~ '\d{7,}' or public.has_abuse(translate(new.username,'_.','  '))
       or (not public.is_admin() and lower(new.username) ~ '(soundboard|sound_board|sound\.board|admin|founder|support)') then
      raise exception 'Use 3 to 20 letters, numbers, dots or underscores, and keep it appropriate.';
    end if;
  end if;
  return new;
end $$;
revoke execute on function public.guard_username() from public, anon, authenticated;
create trigger profiles_guard_username before insert or update on public.profiles for each row execute function public.guard_username();

create function public.set_username(p_name text) returns text language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null then return 'Sign in first.'; end if;
  update public.profiles set username=trim(p_name) where id=auth.uid();
  return '';
exception when unique_violation then return 'That username is taken.';
  when raise_exception then return sqlerrm;
end $$;

create function public.public_profile(p_user uuid default null, p_username text default null) returns jsonb language sql stable security definer set search_path=public as $$
  select jsonb_build_object('username', p.username, 'name', coalesce(nullif(split_part(p.full_name,' ',1),''),'Musician'),
    'genres', to_jsonb(coalesce(p.genres,'{}')), 'verified', public.is_verified(p.id), 'badges', public.public_badges(p.id)->'earned',
    'studios', (select coalesce(jsonb_agg(distinct s.title),'[]') from public.bookings b join public.studios s on s.id=b.studio_id where b.user_id=p.id and b.checked_in_at is not null),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('studio', s.title, 'rating', r.rating, 'comment', r.comment) order by r.created_at desc),'[]') from public.reviews r join public.studios s on s.id=r.studio_id where r.user_id=p.id))
  from public.profiles p
  where auth.uid() is not null and (p.id=p_user or lower(p.username)=lower(trim(p_username))) and (p.profile_public or p.id=auth.uid() or public.is_admin())
  limit 1 $$;

do $$ declare d text; begin
  d := pg_get_functiondef('public.studio_reviews_v2(uuid)'::regprocedure);
  d := replace(d, 'coalesce(nullif(split_part(p.full_name,'' '',1),''''),''Musician'')', 'coalesce(p.username, nullif(split_part(p.full_name,'' '',1),''''),''Musician'')');
  d := replace(d, 'r.comment, p.id,', 'r.comment, case when auth.uid() is not null and p.profile_public then p.id end,');
  if position('profile_public' in d) = 0 then raise exception 'studio_reviews_v2 did not match'; end if;
  execute d;
end $$;

create function public.guard_review_text() returns trigger language plpgsql security definer set search_path=public as $$
declare why text := public.message_problem(new.comment);
begin
  if why <> '' then raise exception '%', why; end if;
  return new;
end $$;
revoke execute on function public.guard_review_text() from public, anon, authenticated;
create trigger reviews_guard_text before insert or update of comment on public.reviews for each row execute function public.guard_review_text();

create function public.guard_studio_text() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if public.has_abuse(concat_ws(' ', new.title, new.description, new.address, array_to_string(new.services,' '), array_to_string(new.genres,' '))) then
    raise exception 'Please remove inappropriate words from the listing.'; end if;
  if auth.uid() is not null and not public.is_admin() then
    new.cover_photo_url := case when tg_op='UPDATE' then old.cover_photo_url end; end if;
  return new;
end $$;
revoke execute on function public.guard_studio_text() from public, anon, authenticated;
create trigger studios_guard_text before insert or update on public.studios for each row execute function public.guard_studio_text();

alter table public.studio_photos add column approved boolean not null default false;
create function public.guard_photo() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.url not like 'https://jolbbqojlfbfkehvvana.supabase.co/storage/v1/object/public/studio-photos/' || new.studio_id || '/%' then raise exception 'Upload the photo through Sound Board.'; end if;
    new.approved := case when tg_op='UPDATE' and new.url=old.url then old.approved else false end;
  end if;
  return new;
end $$;
revoke execute on function public.guard_photo() from public, anon, authenticated;
create trigger photos_guard before insert or update on public.studio_photos for each row execute function public.guard_photo();
create policy approved_photos_only on public.studio_photos as restrictive for select to public using (approved or public.is_admin() or exists(select 1 from public.studios s where s.id=studio_id and s.owner_id=auth.uid()));
create policy no_photo_swap on storage.objects as restrictive for insert to public with check (bucket_id <> 'studio-photos' or not exists(select 1 from public.studio_photos p where p.approved and p.url like '%/studio-photos/' || name));
do $$ declare d text; begin
  d := pg_get_functiondef('public.studio_listings()'::regprocedure);
  d := replace(d, 'where p.studio_id = s.id limit 1', 'where p.studio_id = s.id and p.approved limit 1');
  if position('p.approved' in d) = 0 then raise exception 'studio_listings did not match'; end if;
  execute d;
end $$;

revoke all on function public.my_status(), public.set_username(text), public.public_profile(uuid,text) from public, anon;
grant execute on function public.my_status(), public.set_username(text), public.public_profile(uuid,text) to authenticated;
