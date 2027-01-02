-- Phase 88 hardening. APPLIED live; do not rerun.
-- A user could store any number of any strings in their own badge lists (never shown unless earned).
alter table public.profiles
  add constraint badge_lists_small check (
    coalesce(cardinality(featured_badges),0) <= 2 and coalesce(cardinality(seen_badges),0) <= 30
    and coalesce(pg_column_size(featured_badges),0) + coalesce(pg_column_size(seen_badges),0) < 2000
  ) not valid;

-- Old review list, replaced by studio_reviews_v2; nothing in the site calls it.
revoke execute on function public.studio_reviews(uuid) from public, anon, authenticated;
