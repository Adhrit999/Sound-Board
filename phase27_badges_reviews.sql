-- Copied from Supabase migration history (20261230035402). Already applied: do not run again.
delete from public.reviews where btrim(coalesce(comment,''))='';
alter table public.reviews add constraint reviews_need_text check (btrim(coalesce(comment,''))<>'');
alter table public.profiles add column if not exists featured_badges text[] not null default '{}' check (cardinality(featured_badges)<=2);
create or replace function public.public_badges(p_user uuid) returns jsonb language sql stable security definer set search_path=public as $$
with done as (select * from public.bookings where user_id=p_user and status='completed'),
v as (select jsonb_build_object(
  'done',(select count(*) from done), 'seen',(select count(distinct studio_id) from done), 'hrs',(select coalesce(sum(hours),0) from done),
  'most',(select coalesce(max(c),0) from (select count(*) c from done group by studio_id) x),
  'series',(select coalesce(max(c),0) from (select count(*) c from done where series_id is not null group by series_id) y),
  'long',(select count(*) from done where hours>=4), 'night',(select count(*) from done where time_slot>='21:00'),
  'early',(select count(*) from done where time_slot<'11:00' or booking_date - created_at::date >= 7),
  'revs',(select count(*) from public.reviews where user_id=p_user)) j),
e as (select coalesce(array_agg(n order by o),'{}') a from v, (values
  (1,'Regular Face','most',3),(2,'Studio Loyal','most',10),(3,'Resident Artist','most',25),(4,'Weekly Ritual','series',4),
  (5,'First Soundcheck','done',1),(6,'Scene Hopper','seen',3),(7,'City Scout','seen',6),(8,'Scene Legend','seen',10),
  (9,'Warm-Up Set','hrs',5),(10,'EP Grind','hrs',25),(11,'Album Marathon','hrs',50),(12,'Endurance','long',1),
  (13,'Night Owl','night',1),(14,'Early Bird','early',1),(15,'Trusted Critic','revs',3)) b(o,n,k,need) where (v.j->>k)::numeric>=need)
select jsonb_build_object('name', coalesce(nullif(split_part(p.full_name,' ',1),''),'Musician'), 'earned', to_jsonb(e.a),
  'featured', to_jsonb(array(select f from unnest(p.featured_badges) f where f = any(e.a))),
  'progress', case when p_user=auth.uid() then v.j else '{}'::jsonb end)
from public.profiles p, v, e where p.id=p_user $$;
revoke all on function public.public_badges(uuid) from public;
grant execute on function public.public_badges(uuid) to anon, authenticated;
create or replace function public.studio_reviews_v2(p_studio_id uuid) returns table(name text, rating int, comment text, uid uuid, badges jsonb) language sql stable security definer set search_path=public as $$
  select coalesce(nullif(split_part(p.full_name,' ',1),''),'Musician'), r.rating, r.comment, p.id, public.public_badges(p.id)->'featured'
  from public.reviews r join public.profiles p on p.id=r.user_id where r.studio_id=p_studio_id order by r.created_at desc limit 30 $$;
revoke all on function public.studio_reviews_v2(uuid) from public;
grant execute on function public.studio_reviews_v2(uuid) to anon, authenticated;
do $$ begin perform public.public_badges(id) from public.profiles; end $$;
