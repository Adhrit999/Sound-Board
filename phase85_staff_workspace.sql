-- Phase 85. Already applied to the live database. Do not rerun.
create or replace function public.is_staff(p_studio uuid) returns boolean language sql stable security definer set search_path to 'public','pg_temp' as $$
  select exists (select 1 from public.studio_staff t where t.studio_id=p_studio and t.user_id=auth.uid())
    and not exists (select 1 from public.banned_users b where b.user_id=auth.uid()) $$;

create or replace function public.staff_can(p_studio uuid, p_level text) returns boolean language sql stable security definer set search_path to 'public','pg_temp' as $$
  select exists(select 1 from public.studio_staff t where t.studio_id=p_studio and t.user_id=auth.uid()
    and case p_level when 'editor' then t.role in ('editor','manager') when 'manager' then t.role='manager' else false end)
    and not exists (select 1 from public.banned_users b where b.user_id=auth.uid()) $$;

create or replace function public.my_staff_role(p_studio uuid) returns text language sql stable security definer set search_path to 'public','pg_temp' as $$
  select t.role from public.studio_staff t where t.studio_id=p_studio and t.user_id=auth.uid() $$;
revoke all on function public.my_staff_role(uuid) from public, anon;
grant execute on function public.my_staff_role(uuid) to authenticated;

create or replace function public.guard_studio() returns trigger language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.status is distinct from old.status or new.owner_id is distinct from old.owner_id or new.cover_photo_url is distinct from old.cover_photo_url or new.paused is distinct from old.paused then
      raise exception 'Only the founder can publish or pause a studio, change its owner or set its cover photo.';
    end if;
    if new.audio_urls is distinct from old.audio_urls and exists (
      select 1 from unnest(new.audio_urls) u where not (u = any(coalesce(old.audio_urls,'{}')))
        and (u is null or not starts_with(u,'https://jolbbqojlfbfkehvvana.supabase.co/storage/v1/object/public/studio-audio/'||new.id||'/')
          or u !~ '/[A-Za-z0-9_-]+\.(mp3|wav)$')) then
      raise exception 'Upload the sample through Sound Board.';
    end if;
  end if;
  return new;
end $$;

-- Without a read rule, removing a sample deleted nothing in storage.
create policy audio_team_read on storage.objects for select to authenticated using (
  bucket_id='studio-audio' and exists (select 1 from public.studios s where s.id::text=(storage.foldername(objects.name))[1] and (s.owner_id=auth.uid() or public.is_admin())));

-- New staff start as View only (applied live as phase85_staff_default_viewer).
alter table public.studio_staff alter column role set default 'viewer';
