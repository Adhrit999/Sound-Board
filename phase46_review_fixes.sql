-- Review fixes. Already applied to the live database; no need to run it again.
-- UNDO: rerun staff_decide from phase18 and claim_session from phase44.

-- 1. Viewers were already stopped by guard_booking; check the role here too, not only in the trigger.
create or replace function public.staff_decide(p_booking uuid, p_status text) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_status not in ('confirmed','declined') then raise exception 'Choose accept or decline.'; end if;
  update public.bookings b set status = p_status where b.id = p_booking and b.status = 'pending' and public.staff_can(b.studio_id,'editor');
  if not found then raise exception 'That request was already handled, or you no longer have access.'; end if;
end; $$;

-- 2. Two logins claiming at once could leave the older one holding the account.
--    Claims for one account now wait their turn, and the age check happens after the wait.
create or replace function public.claim_session() returns void language plpgsql security definer set search_path=public as $$
declare uid uuid := auth.uid(); sid text := auth.jwt()->>'session_id'; old text; ua text;
begin
  if uid is null or sid is null then return; end if;
  perform pg_advisory_xact_lock(hashtextextended('claim_session:' || uid::text, 0));
  if not public.session_ok() then return; end if;
  select session_id into old from public.active_sessions where user_id=uid;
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
