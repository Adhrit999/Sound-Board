-- New and edited reviews need some text. Old rows are left alone (not valid).
alter table public.reviews add constraint reviews_comment_not_blank
  check (comment is not null and comment ~ '\S') not valid;
