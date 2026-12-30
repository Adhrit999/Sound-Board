-- Remembers which achievement popups a person has already seen. Applied 30 Dec 2026.
alter table public.profiles add column if not exists seen_badges text[] not null default '{}';
grant select (seen_badges), update (seen_badges) on public.profiles to authenticated;
