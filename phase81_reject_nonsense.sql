-- Phase 81: nonsense is refused before it is saved. Studio listing edits are still held for the founder.
create table if not exists public.ai_passes (
  id bigint generated always as identity primary key,
  user_id uuid not null, kind text not null, hash text not null, ok boolean not null,
  created_at timestamptz not null default now());
alter table public.ai_passes enable row level security;
revoke all on public.ai_passes from anon, authenticated;
create index if not exists ai_passes_user on public.ai_passes(user_id, created_at desc);
-- strict turns on by itself the first time the new front end asks for a check
alter table public.ai_config add column if not exists strict boolean not null default false;

create or replace function public.is_junk(t text) returns boolean language sql immutable set search_path to 'public','pg_temp' as $$
  select public.looks_mashed(t) or coalesce(t,'') ~* '^\s*([[:alpha:]]{2,8})(\s*\1)+[[:space:][:punct:]]*$' $$;

create or replace function public.ai_hash(t text) returns text language sql immutable set search_path to 'public','pg_temp' as $$
  select md5(regexp_replace(coalesce(t,''), '^\s+|\s+$', '', 'g')) $$;

create or replace function public.ai_can_check(p_user uuid) returns boolean language sql security definer set search_path to 'public','pg_temp' as $$
  select count(*) < 60 from ai_passes where user_id = p_user and created_at > now() - interval '1 day' $$;

create or replace function public.ai_record(p_user uuid, p_kind text, p_text text, p_ok boolean) returns void language sql security definer set search_path to 'public','pg_temp' as $$
  update ai_config set strict = true where id = 1;
  delete from ai_passes where created_at < now() - interval '2 days';
  insert into ai_passes(user_id, kind, hash, ok) values (p_user, p_kind, ai_hash(p_text), p_ok) $$;

revoke all on function public.ai_can_check(uuid), public.ai_record(uuid,text,text,boolean) from public, anon, authenticated;
grant execute on function public.ai_can_check(uuid), public.ai_record(uuid,text,text,boolean) to service_role;

create or replace function public.ai_text() returns trigger language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare v text := to_jsonb(new)->>tg_argv[1]; is_on boolean; is_strict boolean; passed boolean;
begin
  if tg_op='UPDATE' and v is not distinct from to_jsonb(old)->>tg_argv[1] then return new; end if;
  if btrim(coalesce(v,''))='' or v='ACCOUNT DELETION REQUEST' then return new; end if;
  if public.is_junk(v) and (tg_argv[0] not in ('studio review','booking note') or v ~ '[[:alpha:]]') then
    raise exception 'That does not look like real text. Please write it in words.'; end if;
  select enabled, strict into is_on, is_strict from ai_config where id=1;
  if is_on and tg_argv[0] <> 'booking note' and auth.uid() is not null then
    select ok into passed from ai_passes where user_id=auth.uid() and kind=tg_argv[0] and hash=ai_hash(v)
      and created_at > now() - interval '1 hour' order by id desc limit 1;
    if passed then return new; end if;
    if passed is false then raise exception 'That does not look like real text. Please write it in words.'; end if;
    if is_strict then raise exception 'Could not check your text. Refresh the page and try again.'; end if;
  end if;
  insert into ai_checks(kind,ref,content) values (tg_argv[0], coalesce(to_jsonb(new)->>'id', to_jsonb(new)->>'user_id'), jsonb_build_object('text',v));
  return new;
end $$;

-- only studio listings are ever held for the founder
create or replace function public.ai_decide(p_id bigint, p_ok boolean, p_note text) returns void language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare k text;
begin
  select kind into k from ai_checks where id=p_id and status='queued' for update;
  if k is null then return; end if;
  if p_ok and k='studio listing' then perform ai_apply(p_id); end if;
  update ai_checks set status=case when p_ok then 'ok' when k='studio listing' then 'held' else 'dismissed' end, note=left(p_note,300) where id=p_id;
  if not p_ok and k='studio listing' then insert into notifications(user_id,title,body)
    select id,'Text needs a look: '||k,'Open your Founder workspace, then Support.' from profiles where role='founder'; end if;
end $$;
update public.ai_checks set status='dismissed' where status='flagged' and kind<>'studio listing';
