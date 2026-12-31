-- Phase 64 (applied live 31 December 2026). Record only: do not run again.
-- guard_studio(): only the founder can change cover_photo_url.
-- public_badges(uuid): private profiles are visible only to the owner and founder.
do $do$
declare d text; n text;
begin
  d := pg_get_functiondef('public.guard_studio()'::regprocedure);
  n := replace(d, 'new.owner_id is distinct from old.owner_id',
                  'new.owner_id is distinct from old.owner_id or new.cover_photo_url is distinct from old.cover_photo_url');
  n := replace(n, 'Only the founder can publish a studio or change its owner.',
                  'Only the founder can publish a studio, change its owner or set its cover photo.');
  if n = d then raise exception 'guard_studio not changed'; end if;
  execute n;
  d := pg_get_functiondef('public.public_badges(uuid)'::regprocedure);
  n := replace(d, 'where p.id=p_user', 'where p.id=p_user and (p.profile_public or p_user=auth.uid() or public.is_admin())');
  if n = d then raise exception 'public_badges not changed'; end if;
  execute n;
end $do$;

alter policy "studio-photos: public read" on storage.objects
  using (bucket_id = 'studio-photos' and exists (select 1 from public.studios s
    where s.id::text = (storage.foldername(objects.name))[1] and (s.owner_id = auth.uid() or public.is_admin())));
