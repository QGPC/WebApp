-- =====================================================================
-- 109-reset-library.sql  (run once in the Supabase SQL editor, after 108; safe to run twice)
-- Reset the Site now also clears the Reference Library and the Auction Committee Notes,
-- every time (like the other test activity; the Reset page lists them and empties the
-- library-files and auction-notes storage buckets):
--   * all library documents and their versions
--   * categories and types you added go; the four starting categories and their types come back
--   * all auction committee notes, their files and the "final" marks
-- (Run 110 first: the Newsletters type needs it.)
-- It runs when the reset writes its line in the site log, the same way the auction reset does.
-- =====================================================================

begin;

-- the Governance "archived, not deleted" guard steps aside only while a site reset is running
create or replace function public.lib_documents_guard()
returns trigger language plpgsql set search_path = public as $$
declare v_arch boolean; v_live text; v_cat int;
begin
  if tg_op = 'DELETE' then
    if coalesce(current_setting('qgpc.resetting', true), '') = 'on' then return old; end if;
    select c.archive_only into v_arch from public.lib_categories c where c.id = old.category_id;
    if coalesce(v_arch, false) then
      raise exception 'Governance documents are archived, not deleted. Use Archive instead.';
    end if;
    return old;
  end if;
  select t.live_source, t.category_id into v_live, v_cat from public.lib_types t where t.id = new.type_id;
  if v_live is not null then raise exception 'That type is kept in another part of the site.'; end if;
  if v_cat is distinct from new.category_id then raise exception 'That type belongs to a different category.'; end if;
  return new;
end $$;

create or replace function public.library_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if to_regclass('public.lib_documents') is not null then
    perform set_config('qgpc.resetting', 'on', true);
    delete from public.lib_versions where true;
    delete from public.lib_documents where true;
    delete from public.lib_types where name not in ('Bylaws','Policies','Procedures','Standing Rules','Meeting Minutes',
      'Financial Reports','Slide Shows','Program Contracts','Board History','Newsletters','Quilt Show','Auctions','Patterns','Tips & Tricks');
    delete from public.lib_categories where name not in ('Guild Governance','Operations','Events','Reference');
    insert into public.lib_categories (name, blurb, sort_order, keeps_versions, archive_only, default_audience) values
      ('Guild Governance', 'Bylaws, policies, procedures and standing rules.', 10, true,  true,  'public'),
      ('Operations',       'Slide shows, meeting minutes, financial reports and program contracts.', 20, true, false, 'members'),
      ('Events',           'Committee notes from Quilt Shows and Auctions.', 30, false, false, 'members'),
      ('Reference',        'Patterns, tips and tricks.', 40, false, false, 'public')
    on conflict (name) do nothing;
    insert into public.lib_types (category_id, name, needs_approval, live_source, sort_order)
    select c.id, v.t, v.na, v.ls, v.so
      from (values
        ('Guild Governance', 'Bylaws',            true,  null,             10),
        ('Guild Governance', 'Policies',          true,  null,             20),
        ('Guild Governance', 'Procedures',        true,  null,             30),
        ('Guild Governance', 'Standing Rules',    true,  null,             40),
        ('Operations',       'Meeting Minutes',   true,  'board_minutes',  10),
        ('Operations',       'Financial Reports', true,  'board_reports',  20),
        ('Operations',       'Slide Shows',       false, null,             30),
        ('Operations',       'Program Contracts', true,  null,             40),
        ('Operations',       'Board History',     true,  'role_history',   50),
        ('Operations',       'Newsletters',       false, 'newsletters',    60),
        ('Events',           'Quilt Show',        true,  null,             10),
        ('Events',           'Auctions',          true,  null,             20),
        ('Reference',        'Patterns',          true,  null,             10),
        ('Reference',        'Tips & Tricks',     true,  null,             20)
      ) as v(cat, t, na, ls, so)
      join public.lib_categories c on c.name = v.cat
    on conflict (category_id, name) do nothing;
  end if;
  if to_regclass('public.auction_notes') is not null then
    delete from public.auction_note_status where true;
    delete from public.auction_notes where true;     -- their file rows go with them
  end if;
  return new;
end $$;

drop trigger if exists library_after_site_reset on public.site_log;
create trigger library_after_site_reset after insert on public.site_log
  for each row when (new.action = 'site reset') execute function public.library_after_site_reset();

commit;
