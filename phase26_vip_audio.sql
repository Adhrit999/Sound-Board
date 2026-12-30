alter table public.profiles add column if not exists vip_until timestamptz;
alter table public.studios add column if not exists audio_urls text[] not null default '{}' check (cardinality(audio_urls) <= 2);
create or replace function public.is_vip(p uuid) returns boolean language sql stable security definer set search_path=public as $$
  select coalesce((select vip_until > now() from public.profiles where id=p), false) $$;
revoke all on function public.is_vip(uuid) from public, anon, authenticated;
create or replace function public.guard_vip() returns trigger language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    new.vip_until := case when tg_op='UPDATE' then old.vip_until end;
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_vip on public.profiles;
create trigger profiles_guard_vip before insert or update on public.profiles for each row execute function public.guard_vip();
create or replace function public.set_vip(p_email text, p_days int) returns void language plpgsql security definer set search_path=public as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only the founder can do that.'; end if;
  update public.profiles set vip_until = case when p_days > 0 then now() + make_interval(days => p_days) end where lower(email)=lower(trim(p_email));
  if not found then raise exception 'No member has that email.'; end if;
end $$;
revoke all on function public.set_vip(text,int) from public, anon;
grant execute on function public.set_vip(text,int) to authenticated;
do $p$
declare d text; n text; r record;
begin
  for r in select * from (values
    ('loyal_price', 'case when not s.loyalty_enabled', 'case when public.is_vip(p_user) then 15 when not s.loyalty_enabled'),
    ('book_series', 'p_weeks not in (2, 4)', 'p_weeks not in (2, 4) and not (p_weeks = 8 and public.is_vip(auth.uid()))'),
    ('limit_rows', '>= 3 then', '>= (case when public.is_vip(auth.uid()) then 8 else 3 end) then'),
    ('limit_rows', 'You already have 3 upcoming bookings.', 'You have reached your limit of upcoming bookings.')) v(f, a, b)
  loop
    d := pg_get_functiondef(('public.' || r.f)::regproc); n := replace(d, r.a, r.b);
    if n = d then raise exception 'patch failed: %', r.f; end if; execute n;
  end loop;
end $p$;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('studio-audio', 'studio-audio', true, 5242880, array['audio/mpeg','audio/wav']) on conflict (id) do nothing;
drop policy if exists "studio audio upload" on storage.objects;
create policy "studio audio upload" on storage.objects for insert to authenticated with check (bucket_id='studio-audio'
  and exists (select 1 from public.studios s where s.id::text=(storage.foldername(storage.objects.name))[1] and (s.owner_id=auth.uid() or public.is_admin())));
