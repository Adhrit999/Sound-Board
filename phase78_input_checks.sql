-- phase78: limits on listing text, one phone rule, founder told about owner edits. Applied live; do not rerun.

create or replace function public.clean_mobile(p text) returns text language sql immutable set search_path = public, pg_temp as $$
  select case when d ~ '^[6-9][0-9]{9}$' then d when d ~ '^91[6-9][0-9]{9}$' then substr(d, 3) end
  from (select regexp_replace(coalesce(p,''), '[ ()+-]', '', 'g') d) x $$;

create or replace function public.set_studio_phone(p_studio uuid, p_phone text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null or not coalesce(public.manages(p_studio),false) then return 'Only the studio can do that.'; end if;
  if coalesce(trim(p_phone),'')='' then delete from public.studio_contacts where studio_id=p_studio; return ''; end if;
  if public.clean_mobile(p_phone) is null then return 'Enter a 10-digit mobile number.'; end if;
  insert into public.studio_contacts values (p_studio, public.clean_mobile(p_phone)) on conflict (studio_id) do update set phone=excluded.phone;
  return '';
end $$;

create or replace function public.guard_application_input() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if public.clean_mobile(new.phone) is null then raise exception 'Enter a 10-digit mobile number.'; end if;
  new.phone := public.clean_mobile(new.phone);
  new.studio_name := btrim(new.studio_name); new.area := btrim(new.area);
  if new.studio_name !~ '[[:alpha:]]' or new.area !~ '[[:alpha:]]' then raise exception 'Write the studio name and area in words.'; end if;
  return new;
end $$;
create trigger guard_application_input before insert on public.studio_applications for each row execute function public.guard_application_input();

-- Only changed fields are checked, so older rows and freshly approved drafts keep working.
create or replace function public.guard_studio_fields() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare d text;
begin
  if new.title is distinct from old.title and (length(btrim(coalesce(new.title,''))) not between 2 and 80 or new.title !~ '[[:alpha:]]') then
    raise exception 'The studio name needs 2 to 80 characters.'; end if;
  if new.description is distinct from old.description then
    d := btrim(coalesce(new.description,''));
    if d <> '' and (length(d) not between 30 and 1000 or
       (select count(distinct w) from regexp_split_to_table(lower(d), '\s+') w) < 5) then
      raise exception 'Write a description of 30 to 1000 characters with at least 5 different words, or leave it blank.'; end if;
  end if;
  if new.address is distinct from old.address and length(btrim(coalesce(new.address,''))) not between 10 and 200 then
    raise exception 'The address needs 10 to 200 characters.'; end if;
  if new.hours is distinct from old.hours and length(coalesce(new.hours,'')) > 80 then raise exception 'Keep hours under 80 characters.'; end if;
  if new.capacity is distinct from old.capacity and length(coalesce(new.capacity,'')) > 60 then raise exception 'Keep capacity under 60 characters.'; end if;
  if new.price_per_hour is distinct from old.price_per_hour and coalesce(new.price_per_hour,0) not between 1 and 100000 then
    raise exception 'Price must be from 1 to 100000.'; end if;
  return new;
end $$;
create trigger guard_studio_fields before update on public.studios for each row execute function public.guard_studio_fields();

create or replace function public.notify_listing_edit() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare changed text[] := '{}'; history text := ''; msg text;
begin
  if auth.uid() is null or coalesce(public.is_admin(), false) then return null; end if;
  if new.title is distinct from old.title then changed := changed || 'name'::text; history := history || 'Name: ' || coalesce(old.title,'') || ' → ' || coalesce(new.title,'') || E'\n'; end if;
  if coalesce(new.description,'') <> coalesce(old.description,'') then changed := changed || 'description'::text; history := history || 'Description: ' || coalesce(old.description,'') || ' → ' || coalesce(new.description,'') || E'\n'; end if;
  if new.address is distinct from old.address then changed := changed || 'address'::text; history := history || 'Address: ' || coalesce(old.address,'') || ' → ' || coalesce(new.address,'') || E'\n'; end if;
  if new.price_per_hour is distinct from old.price_per_hour or new.slot_prices is distinct from old.slot_prices then changed := changed || 'price'::text; history := history || 'Price: ' || old.price_per_hour || ' → ' || new.price_per_hour || E'\n'; end if;
  if cardinality(changed) = 0 then return null; end if;
  insert into public.audit_log (actor, action, detail) values (auth.uid(), 'Listing edited: ' || new.title, history);
  msg := new.title || ' changed: ' || array_to_string(changed, ', ') || '. See Activity for old and new.';
  insert into public.notifications (user_id, title, body)
  select p.id, 'Listing edited', msg from public.profiles p where p.role = 'founder'
    and not exists (select 1 from public.notifications n where n.user_id = p.id and n.title = 'Listing edited' and n.body = msg and not n.read);
  return null;
end $$;
revoke execute on function public.notify_listing_edit() from public, anon, authenticated;
create trigger notify_listing_edit after update on public.studios for each row execute function public.notify_listing_edit();

-- Two versions of studio_phone made the app's call ambiguous. The uuid one stays.
drop function if exists public.studio_phone(text);
