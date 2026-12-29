-- Phase 13. Already applied to the live project.
alter table public.feedback add column if not exists resolved boolean not null default false;
drop policy if exists "feedback: founder update" on public.feedback;
create policy "feedback: founder update" on public.feedback for update using (public.is_admin()) with check (public.is_admin());
grant update (resolved) on public.feedback to authenticated;

create table if not exists public.audit_log (
  id bigint generated always as identity primary key,
  actor uuid, action text not null, detail text, created_at timestamptz not null default now());
alter table public.audit_log enable row level security;
drop policy if exists "audit: founder read" on public.audit_log;
create policy "audit: founder read" on public.audit_log for select using (public.is_admin());
revoke all on public.audit_log from anon, authenticated;
grant select on public.audit_log to authenticated;

create or replace function public.write_audit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'bookings' then
    if new.status is distinct from old.status or new.payment_status is distinct from old.payment_status then
      insert into public.audit_log (actor, action, detail) values (auth.uid(), 'Booking ' || left(new.id::text,8),
        old.status || ' → ' || new.status || ', payment ' || new.payment_status);
    end if;
  elsif new.verified is distinct from old.verified or new.owner_id is distinct from old.owner_id or new.price_per_hour is distinct from old.price_per_hour then
    insert into public.audit_log (actor, action, detail) values (auth.uid(), 'Studio ' || new.title,
      'verified ' || coalesce(new.verified,false) || ', price ' || new.price_per_hour || case when new.owner_id is distinct from old.owner_id then ', owner changed' else '' end);
  end if;
  return new;
end; $$;
revoke execute on function public.write_audit() from public, anon, authenticated;
drop trigger if exists bookings_audit on public.bookings;
create trigger bookings_audit after update on public.bookings for each row execute function public.write_audit();
drop trigger if exists studios_audit on public.studios;
create trigger studios_audit after update on public.studios for each row execute function public.write_audit();
