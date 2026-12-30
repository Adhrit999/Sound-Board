-- New sign-in alerts for studio owners, staff and the founder. Already applied; do not rerun.
create or replace function public.claim_session() returns void language plpgsql security definer set search_path=public as $$
declare uid uuid := auth.uid(); sid text := auth.jwt()->>'session_id'; old text; ua text;
begin
  if uid is null or sid is null or not public.session_ok() then return; end if;
  select session_id into old from public.active_sessions where user_id=uid for update;
  insert into public.active_sessions values (uid, sid) on conflict (user_id) do update set session_id=excluded.session_id;
  -- alert only people who run a studio or the site, and only when the login really changed
  if old is null or old = sid then return; end if;
  if not (coalesce(public.is_admin(),false)
      or exists(select 1 from public.studios where owner_id=uid)
      or exists(select 1 from public.studio_staff where user_id=uid)) then return; end if;
  select user_agent into ua from auth.sessions where id::text=sid;
  insert into public.notifications(user_id, title, body) values (uid, 'New sign-in to your account',
    case when ua ilike '%iphone%' then 'iPhone' when ua ilike '%ipad%' then 'iPad' when ua ilike '%android%' then 'Android device'
         when ua ilike '%windows%' then 'Windows computer' when ua ilike '%mac os%' then 'Apple computer' else 'A device' end
    || ', ' || to_char(now() at time zone 'Asia/Kolkata', 'DD Mon, HH12:MI AM')
    || '. Not you? Change your Google password and turn on 2-Step Verification.');
end $$;
