-- Phase 19. Profile email always matches the sign-in email (staff and owners are matched by it).
create or replace function public.guard_profile() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null then new.email := (select email from auth.users where id = new.id); end if;
  return new;
end $$;
revoke execute on function public.guard_profile() from public, anon, authenticated;
drop trigger if exists profiles_guard on public.profiles;
create trigger profiles_guard before insert or update on public.profiles for each row execute function public.guard_profile();
