-- Already applied live. Only the founder can list expired proof files.
create or replace function public.expired_evidence() returns setof text language sql stable security definer set search_path=public,pg_temp as $$
  select name from storage.objects where bucket_id='report-proof' and public.is_admin() and public.evidence_expired(name) limit 100 $$;
