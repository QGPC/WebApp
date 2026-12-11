-- 106-pattern-web-links.sql
-- Run once in the Supabase SQL editor, after 105. Safe to run again.
-- A pattern in the Comfort Quilts or Stars and Stitches Pattern Library can be a PDF or a web link
-- (https only), never both. Adds the column link_url and returns it from the two list functions.

begin;

alter table public.comfort_patterns add column if not exists link_url text;
alter table public.stars_patterns   add column if not exists link_url text;

alter table public.comfort_patterns drop constraint if exists comfort_patterns_link_check;
alter table public.comfort_patterns add constraint comfort_patterns_link_check
  check (link_url is null or (pdf_path is null and link_url ~ '^https://[^[:space:]]+$' and length(link_url) <= 500));
alter table public.stars_patterns drop constraint if exists stars_patterns_link_check;
alter table public.stars_patterns add constraint stars_patterns_link_check
  check (link_url is null or (pdf_path is null and link_url ~ '^https://[^[:space:]]+$' and length(link_url) <= 500));

drop function if exists public.comfort_patterns_list();
create function public.comfort_patterns_list()
returns table (id uuid, name text, size_name text, level text, pdf_path text, photo_path text,
               kits_left int, mine boolean, is_new boolean, received boolean, link_url text)
language sql stable security definer set search_path = public as $$
  select p.id, p.name, p.size_name, p.level, p.pdf_path, p.photo_path,
         greatest(0, p.kits_available - (select count(*) from public.comfort_kit_claims c
                                          where c.pattern_id = p.id and c.handed_out_at is null))::int,
         exists (select 1 from public.comfort_kit_claims c where c.pattern_id = p.id and c.member_id = public.current_member_id()),
         p.created_at > now() - interval '30 days',
         exists (select 1 from public.comfort_kit_claims c where c.pattern_id = p.id and c.member_id = public.current_member_id()
                   and c.handed_out_at is not null),
         p.link_url
  from public.comfort_patterns p
  where public.can_see_members_area() or public.can_manage_comfort()
  order by p.name
$$;
revoke all on function public.comfort_patterns_list() from public, anon;
grant execute on function public.comfort_patterns_list() to authenticated;

drop function if exists public.stars_patterns_list();
create function public.stars_patterns_list()
returns table (id uuid, name text, size_name text, level text, pdf_path text, photo_path text,
               kits_left int, mine boolean, is_new boolean, received boolean, link_url text)
language sql stable security definer set search_path = public as $$
  select p.id, p.name, p.size_name, p.level, p.pdf_path, p.photo_path,
         greatest(0, p.kits_available - (select count(*) from public.stars_kit_claims c
                                          where c.pattern_id = p.id and c.handed_out_at is null))::int,
         exists (select 1 from public.stars_kit_claims c where c.pattern_id = p.id and c.member_id = public.current_member_id()),
         p.created_at > now() - interval '30 days',
         exists (select 1 from public.stars_kit_claims c where c.pattern_id = p.id and c.member_id = public.current_member_id()
                   and c.handed_out_at is not null),
         p.link_url
  from public.stars_patterns p
  where public.can_see_members_area() or public.can_manage_stars()
  order by p.name
$$;
revoke all on function public.stars_patterns_list() from public, anon;
grant execute on function public.stars_patterns_list() to authenticated;

commit;

notify pgrst, 'reload schema';
