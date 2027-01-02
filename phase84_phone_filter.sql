-- Phase 84. Already applied to the live database. Do not rerun.
create or replace function public.message_problem(p_body text) returns text language plpgsql immutable set search_path to 'public' as $$
declare t text := lower(coalesce(p_body,'')); digits text;
begin
  if t ~ '@' or t ~ '(https?:|www\.|\.(com|in|me|io|co|net|org)\M)' then return 'Links, emails and UPI IDs are not allowed here.'; end if;
  if t ~ '\m(whats ?app|wa ?me|telegram|instagram|insta|snapchat|discord)\M' then return 'Keep the conversation on Sound Board.'; end if;
  digits := regexp_replace(t, '\m(20\d\d-[01]\d-[0-3]\d|\d{1,2}[/-]\d{1,2}[/-]20\d\d)\M', ' x ', 'g');
  digits := regexp_replace(digits, '(?<![\d.:])([01]?\d|2[0-3])[:.](00|15|30|45)(?![.:]?\d)', ' x ', 'g');
  digits := regexp_replace(digits, '(?<![\d,])([1-9],?)?\d00\s*(-|to)\s*([1-9],?)?\d00(?![\d,])', ' x ', 'g');
  digits := regexp_replace(digits, '(?<=\d)[\s._()*,/|-]+(?=\d)', '', 'g');
  if digits ~ '\d{7,}' or t ~ '((zero|one|two|three|four|five|six|seven|eight|nine)\W*){6,}' then return 'Phone numbers are not allowed here.'; end if;
  if public.has_abuse(t) then return 'Please keep it respectful.'; end if;
  return '';
end $$;
