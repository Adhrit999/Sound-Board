-- Phase 63: fixes from the role-based access test.

-- 1. Photo links must be a plain file name in the studio's own folder.
--    A "?v=1" suffix let an approved photo be swapped without re-approval.
create or replace function public.guard_photo() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare prefix text;
begin
  if auth.uid() is not null and not public.is_admin() then
    prefix := 'https://jolbbqojlfbfkehvvana.supabase.co/storage/v1/object/public/studio-photos/' || new.studio_id || '/';
    if not starts_with(new.url, prefix) or substr(new.url, length(prefix) + 1) !~ '^[A-Za-z0-9_.-]+$' then
      raise exception 'Upload the photo through Sound Board.';
    end if;
    new.approved := case when tg_op = 'UPDATE' and new.url = old.url then old.approved else false end;
  end if;
  return new;
end $$;

-- 2 and 3. Small edits to two existing booking guards.
do $do$
declare d text; n text;
begin
  -- Only the founder or the system may move a booking to a different account.
  d := pg_get_functiondef('public.guard_owner()'::regprocedure);
  n := regexp_replace(d, '\mbegin\M', $x$begin
  if auth.uid() is not null and not public.is_admin() and coalesce(current_setting('app.sys',true),'') <> '1'
     and new.user_id is distinct from old.user_id then
    raise exception 'A booking cannot be moved to another account.';
  end if;$x$);
  if n = d then raise exception 'guard_owner not changed'; end if;
  execute n;

  -- Customers cannot write the studio's note when creating a booking.
  d := pg_get_functiondef('public.guard_booking()'::regprocedure);
  n := replace(d, $a$if not staff and new.status is distinct from 'pending'$a$,
                  $b$if not staff then new.owner_note := null; end if;
    if not staff and new.status is distinct from 'pending'$b$);
  if n = d then raise exception 'guard_booking not changed'; end if;
  execute n;
end $do$;

-- 4. A page view can only be logged as yourself, or anonymously.
alter policy "page_views: anyone can log" on public.page_views
  with check (user_id is null or user_id = auth.uid());
