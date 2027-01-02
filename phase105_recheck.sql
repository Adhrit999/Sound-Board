-- Phase 105: a studio block covers every room; listing text refuses phone numbers and links.
create or replace function public.studio_block_guard() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'booking_messages' then
    if not new.from_studio and exists (select 1 from public.bookings b
        join public.studios s on s.id = b.studio_id
        join public.studio_blocks k on k.user_id = b.user_id
        join public.studios ks on ks.id = k.studio_id and coalesce(ks.parent_id, ks.id) = coalesce(s.parent_id, s.id)
        where b.id = new.booking_id and b.status <> 'confirmed') then
      raise exception 'This studio is not taking messages from your account.';
    end if;
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if new.booking_date = old.booking_date and new.time_slot = old.time_slot then return new; end if;
  end if;
  if exists (select 1 from public.studios s
      join public.studios ks on coalesce(ks.parent_id, ks.id) = coalesce(s.parent_id, s.id)
      join public.studio_blocks k on k.studio_id = ks.id
      where s.id = new.studio_id and k.user_id = new.user_id) then
    raise exception 'This studio is not taking bookings from your account.';
  end if;
  return new;
end $$;

create or replace function public.guard_studio_text() returns trigger language plpgsql security definer set search_path = public as $$
declare t text := concat_ws(' | ', new.title, new.description, new.address, new.room_name,
  array_to_string(new.services,' '), array_to_string(new.genres,' '), array_to_string(new.gear_tags,' | '), new.addons::text);
begin
  if public.has_abuse(t) then raise exception 'Please remove inappropriate words from the listing.'; end if;
  if auth.uid() is not null and not public.is_admin() then
    if (tg_op = 'INSERT' or (new.title, new.description, new.address, new.room_name, new.gear_tags, new.addons)
          is distinct from (old.title, old.description, old.address, old.room_name, old.gear_tags, old.addons))
       and t ~* '((\d[ ().-]{0,2}){10,}|https?://|www\.|wa\.me|[a-z0-9._-]+@[a-z]{2,})' then
      raise exception 'Please remove phone numbers, links and payment IDs from the listing.';
    end if;
    new.cover_photo_url := case when tg_op='UPDATE' then old.cover_photo_url end;
  end if;
  return new;
end $$;
