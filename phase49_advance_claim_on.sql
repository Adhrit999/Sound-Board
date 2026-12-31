-- ALREADY APPLIED to the live database. Customers can record an advance reference again.
grant execute on function public.claim_advance(uuid, text) to authenticated;
