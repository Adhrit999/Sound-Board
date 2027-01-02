-- Phase 86. Already applied to the live database. Do not rerun.
create or replace function public.ai_resolve(p_id bigint, p_ok boolean) returns void language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare c public.ai_checks; s public.studios;
begin
  if not public.is_founder() then raise exception 'Founder only.'; end if;
  select * into c from public.ai_checks where id=p_id and status in ('held','flagged') for update;
  if c.id is null then raise exception 'That was already handled or replaced by a newer edit.'; end if;
  if p_ok then perform public.ai_apply(p_id); end if;
  update public.ai_checks set status=case when p_ok then 'ok' else 'dismissed' end where id=p_id;
  if c.kind='studio listing' and c.status='held' then
    select * into s from public.studios where id=c.row_id;
    if s.owner_id is not null and s.owner_id<>auth.uid() then
      insert into public.notifications(user_id,title,body) values (s.owner_id,
        case when p_ok then 'Your listing change was approved' else 'Your listing change was not approved' end,
        s.title || case when p_ok then ' · The new text is now live.' else ' · The old text stays live. You can edit it and try again.' end);
    end if;
  end if;
end $$;
