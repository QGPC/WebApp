-- =====================================================================
-- 100-quilts-needing-work-photos.sql  (run once in the Supabase SQL editor, after 99)
-- Lets the Comfort Quilts Chair and the Stars and Stitches Chair add a photo to
-- a quilt on their Quilts Needing Work list. Photos are kept in the existing
-- private buckets (comfort-patterns, stars-patterns) under needing-work/, so
-- the existing file rules, backups and Reset the Site already cover them.
-- Width and height need no change here: they are saved in size_name.
-- Safe to run twice.
-- =====================================================================
begin;

alter table public.quilts_needing_work       add column if not exists photo_path text;
alter table public.stars_quilts_needing_work add column if not exists photo_path text;

-- The list functions gain one column, so they have to be dropped and made again.
drop function if exists public.quilts_nw_list();
create function public.quilts_nw_list()
returns table (id uuid, name text, size_name text, need text, note text, added_at timestamptz,
               claimed boolean, mine boolean, claimed_by_name text, claimed_at timestamptz, seen_by_chair boolean,
               photo_path text)
language sql stable security definer set search_path = public as $$
  select q.id, q.name, q.size_name, q.need, q.note, q.added_at,
         q.claimed_by is not null,
         q.claimed_by is not null and q.claimed_by = public.current_member_id(),
         case when public.can_manage_comfort() and q.claimed_by is not null
              then (select btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) from public.members m where m.id = q.claimed_by) end,
         q.claimed_at, q.seen_by_chair, q.photo_path
  from public.quilts_needing_work q
  where q.finished_at is null and (public.can_see_members_area() or public.can_manage_comfort())
  order by q.added_at
$$;

drop function if exists public.stars_quilts_nw_list();
create function public.stars_quilts_nw_list()
returns table (id uuid, name text, size_name text, need text, note text, added_at timestamptz,
               claimed boolean, mine boolean, claimed_by_name text, claimed_at timestamptz, seen_by_chair boolean,
               photo_path text)
language sql stable security definer set search_path = public as $$
  select q.id, q.name, q.size_name, q.need, q.note, q.added_at,
         q.claimed_by is not null,
         q.claimed_by is not null and q.claimed_by = public.current_member_id(),
         case when public.can_manage_stars() and q.claimed_by is not null
              then (select btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) from public.members m where m.id = q.claimed_by) end,
         q.claimed_at, q.seen_by_chair, q.photo_path
  from public.stars_quilts_needing_work q
  where q.finished_at is null and (public.can_see_members_area() or public.can_manage_stars())
  order by q.added_at
$$;

revoke all on function public.quilts_nw_list(), public.stars_quilts_nw_list() from public, anon;
grant execute on function public.quilts_nw_list(), public.stars_quilts_nw_list() to authenticated;

commit;
notify pgrst, 'reload schema';
