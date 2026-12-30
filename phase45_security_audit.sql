-- Already applied to the live database. Do not rerun. Saved here for the record.
drop policy "blocked_slots: public read" on public.studio_blocked_slots;
create policy blocked_read_team on public.studio_blocked_slots for select to authenticated using (public.manages(studio_id) or public.is_staff(studio_id));
revoke all on public.studio_blocked_slots from anon;
revoke execute on function public.public_badges(uuid) from public, anon;
grant execute on function public.public_badges(uuid) to authenticated;
revoke execute on function public.claim_advance(uuid,text), public.guard_personal_coupon() from public, anon, authenticated;
create or replace function public.enforce_session() returns void language plpgsql security definer set search_path=public as $$
declare path text := coalesce(current_setting('request.path', true),'');
begin
  if path ~* '(spatial_ref_sys|st_estimatedextent)' then raise sqlstate 'PT403' using message = 'Not available.'; end if;
  if path in ('/rpc/session_current','/rpc/claim_session') then return; end if;
  if not public.session_ok() then raise sqlstate 'PT401' using message = 'Signed in on another device.'; end if;
end $$;
