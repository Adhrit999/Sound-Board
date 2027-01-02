-- Phase 82: starter questions for AI Help, and friendlier refusal text.
-- Only the AI's cleaned-up wording is stored (never what a person typed), and a question
-- shows only after 3 different people have asked it.
create table if not exists public.help_faq (
  question text not null, user_id uuid not null, asked_at timestamptz not null default now(),
  primary key (question, user_id));
alter table public.help_faq enable row level security;
revoke all on public.help_faq from anon, authenticated;

create or replace function public.help_log(p_user uuid, p_q text) returns void language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  if p_q is null or length(p_q) not between 12 and 60 or p_q !~ '^[A-Z][A-Za-z ,''-]+\?$' or public.is_junk(p_q) then return; end if;
  delete from help_faq where asked_at < now() - interval '90 days';
  insert into help_faq(question, user_id) values (p_q, p_user)
    on conflict (question, user_id) do update set asked_at = now();
end $$;

create or replace function public.help_known() returns text[] language sql stable security definer set search_path to 'public','pg_temp' as $$
  select coalesce(array_agg(question), '{}') from (
    select question from help_faq group by question order by count(*) desc, question limit 40) x $$;

create or replace function public.help_chips() returns text[] language sql stable security definer set search_path to 'public','pg_temp' as $$
  select array_agg(q order by rank, n desc, q) from (
    select q, min(rank) rank, max(n) n from (
      select question q, 0 rank, count(*) n from help_faq group by question having count(*) >= 3
      union all
      select * from (values ('How do I book a studio?', 1, 4::bigint), ('Can I cancel or reschedule?', 1, 3),
        ('How do I pay the studio?', 1, 2), ('How do I leave a review?', 1, 1)) d
    ) a group by q order by rank, n desc, q limit 4) t $$;

revoke all on function public.help_log(uuid,text), public.help_known() from public, anon, authenticated;
grant execute on function public.help_log(uuid,text), public.help_known() to service_role;
revoke all on function public.help_chips() from public, anon;
grant execute on function public.help_chips() to authenticated;

-- 25 questions per person per day (was 10); 300 in total stays
create or replace function public.help_take(p_user uuid) returns boolean language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  perform pg_advisory_xact_lock(hashtext('help_take'));
  delete from help_uses where created_at < now() - interval '1 day';
  if (select count(*) from help_uses where user_id=p_user) >= 25 or (select count(*) from help_uses) >= 300 then return false; end if;
  insert into help_uses(user_id) values (p_user);
  return true;
end $$;

create or replace function public.ai_text() returns trigger language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare v text := to_jsonb(new)->>tg_argv[1]; is_on boolean; is_strict boolean; passed boolean;
  sorry constant text := 'Sorry, I didn’t quite catch that. Could you describe it in a few more words?';
begin
  if tg_op='UPDATE' and v is not distinct from to_jsonb(old)->>tg_argv[1] then return new; end if;
  if btrim(coalesce(v,''))='' or v='ACCOUNT DELETION REQUEST' then return new; end if;
  if public.is_junk(v) and (tg_argv[0] not in ('studio review','booking note') or v ~ '[[:alpha:]]') then raise exception '%', sorry; end if;
  select enabled, strict into is_on, is_strict from ai_config where id=1;
  if is_on and tg_argv[0] <> 'booking note' and auth.uid() is not null then
    select ok into passed from ai_passes where user_id=auth.uid() and kind=tg_argv[0] and hash=ai_hash(v)
      and created_at > now() - interval '1 hour' order by id desc limit 1;
    if passed then return new; end if;
    if passed is false then raise exception '%', sorry; end if;
    if is_strict then raise exception 'Something went wrong on our side. Please refresh the page and try again.'; end if;
  end if;
  insert into ai_checks(kind,ref,content) values (tg_argv[0], coalesce(to_jsonb(new)->>'id', to_jsonb(new)->>'user_id'), jsonb_build_object('text',v));
  return new;
end $$;
