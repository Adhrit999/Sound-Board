-- Phase 12. Already applied to the live project.
alter table public.bookings drop constraint if exists bookings_time_slot_format;
alter table public.bookings add constraint bookings_time_slot_format check (time_slot ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$');
update storage.buckets set file_size_limit = 5242880, allowed_mime_types = array['image/jpeg','image/png','image/webp'] where id = 'studio-photos';
alter table public.studios add column if not exists phone text, add column if not exists hours text,
  add column if not exists capacity text, add column if not exists slots text[];
alter table public.studio_applications drop constraint if exists studio_applications_user_id_key;
create unique index if not exists studio_applications_one_open on public.studio_applications (user_id) where status <> 'rejected';

create or replace function public.publish_on_verify()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.verified and not coalesce(old.verified,false) and new.status = 'draft' then new.status := 'published'; end if;
  return new;
end; $$;
drop trigger if exists studios_publish_on_verify on public.studios;
create trigger studios_publish_on_verify before update on public.studios for each row execute function public.publish_on_verify();

create or replace function public.admin_approve_application(p_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare a public.studio_applications; v_email text; v_studio uuid;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only the founder can approve applications.'; end if;
  select * into a from public.studio_applications where id = p_id and status = 'new' for update;
  if not found then raise exception 'This application was already handled.'; end if;
  select email into v_email from public.profiles where id = a.user_id;
  perform public.admin_add_to_whitelist(v_email);
  insert into public.studios (owner_id, title, address, price_per_hour, services, genres, verified, status, phone)
  values (a.user_id, a.studio_name, a.area, 500, '{}', '{}', false, 'draft', a.phone) returning id into v_studio;
  update public.studio_applications set status = 'approved' where id = p_id;
  return v_studio;
end; $$;
revoke execute on function public.admin_approve_application(uuid) from public, anon;
grant execute on function public.admin_approve_application(uuid) to authenticated;

drop function if exists public.studio_listings();
create function public.studio_listings()
returns table (id uuid, title text, description text, address text, price numeric, services text[], genres text[], verified boolean, lat double precision, lng double precision, cover text, phone text, hours text, capacity text, slots text[])
language sql stable security definer set search_path = public, extensions as $$
  select s.id, s.title::text, s.description::text, s.address::text, s.price_per_hour::numeric, s.services::text[], s.genres::text[], s.verified,
    st_y(s.location::geometry), st_x(s.location::geometry),
    coalesce(s.cover_photo_url, (select p.url from public.studio_photos p where p.studio_id = s.id limit 1))::text,
    s.phone, s.hours, s.capacity, s.slots
  from public.studios s where s.status = 'published' or s.owner_id = auth.uid() or coalesce(public.is_admin(), false);
$$;
grant execute on function public.studio_listings() to anon, authenticated;
