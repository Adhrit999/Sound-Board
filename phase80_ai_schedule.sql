-- Reviews and booking notes may be numbers or emoji only ("2-4", "👍").
create or replace function public.ai_text() returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare v text := to_jsonb(new)->>tg_argv[1];
begin
  if tg_op='UPDATE' and v is not distinct from to_jsonb(old)->>tg_argv[1] then return new; end if;
  if btrim(coalesce(v,''))='' or v='ACCOUNT DELETION REQUEST' then return new; end if;
  if public.looks_mashed(v) and (tg_argv[0] not in ('studio review','booking note') or v ~ '[[:alpha:]]') then
    raise exception 'That looks like random typing. Please write it in words.'; end if;
  insert into ai_checks(kind,ref,content) values (tg_argv[0], coalesce(to_jsonb(new)->>'id', to_jsonb(new)->>'user_id'), jsonb_build_object('text',v));
  return new;
end $$;

create or replace function public.ai_name() returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare v text := to_jsonb(new)->>tg_argv[0];
begin
  if tg_op='UPDATE' and v is not distinct from to_jsonb(old)->>tg_argv[0] then return new; end if;
  if public.looks_mashed(v) then raise exception 'That name looks like random typing.'; end if;
  return new;
end $$;
revoke execute on function public.ai_name() from public, anon, authenticated;
create trigger zz_ai_name before update of username on public.profiles for each row execute function public.ai_name('username');
create trigger zz_ai_name before insert on public.studio_applications for each row execute function public.ai_name('studio_name');

select cron.schedule('moderate','15 seconds', $$
  select net.http_post(
    url := 'https://jolbbqojlfbfkehvvana.supabase.co/functions/v1/moderate',
    headers := jsonb_build_object('Content-Type','application/json','x-push-secret',(select secret from public.push_config where id=1)),
    body := '{}'::jsonb)
  where exists(select 1 from public.ai_checks where status='queued') or not (select enabled from public.ai_config where id=1)
$$);
