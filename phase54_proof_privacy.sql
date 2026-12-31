-- APPLIED to the live database (31 Dec 2026). Do not run again.
-- The studio may open its own payment proof, never the customer's statement.
drop policy read_case_proof on storage.objects;
create policy read_case_proof on storage.objects for select to authenticated using (bucket_id='report-proof' and exists(
  select 1 from public.booking_advances a join public.bookings b on b.id=a.booking_id
  where a.proof_path=name and (b.user_id=auth.uid() or public.manages(b.studio_id))));
do $d$ declare f text := pg_get_functiondef('public.refund_cases'::regproc); g text; begin
  g := replace(f, 'a.dispute_path,', 'case when b.user_id=auth.uid() or public.is_admin() then a.dispute_path end dispute_path,');
  if g=f then raise exception 'refund_cases not patched'; end if;
  execute g;
end $d$;
