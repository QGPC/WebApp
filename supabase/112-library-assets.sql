-- =====================================================================
-- 112-library-assets.sql  (run once in the Supabase SQL editor, after 111 (and after 109 and 110); safe to run twice)
-- Adds the type "Guild Assets" to Operations in the Reference Library. The asset list stays on the
-- Asset Manager page (one place only); the library shows the same list, read-only, as it is stored there.
--   Who can see the asset list (here and on the Asset Manager page): the Asset Manager,
--   Administrators, the Superuser and all Board members. Other members and visitors cannot.
--   Only the Asset Manager, Administrators and the Superuser can add, change or delete assets (unchanged).
-- Also teaches Reset the Site (109) to keep the Guild Assets type.
-- If 109 or 110 is ever run again, run this file again afterward.
-- =====================================================================
begin;

-- ---------- who can see assets ----------
create or replace function public.asset_can_view()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.asset_is_manager() or public.board_can_view(), false)
$$;
revoke all on function public.asset_can_view() from public, anon;
grant execute on function public.asset_can_view() to authenticated;

drop policy if exists assets_read on public.assets;
create policy assets_read on public.assets for select to authenticated using (public.asset_can_view());

-- ---------- the library type ----------
do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.lib_types'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%live_source%' loop
    execute format('alter table public.lib_types drop constraint %I', c);
  end loop;
  alter table public.lib_types add constraint lib_types_live_source_check
    check (live_source in ('board_minutes', 'board_reports', 'role_history', 'newsletters', 'assets'));
end $$;

insert into public.lib_types (category_id, name, needs_approval, live_source, sort_order)
select c.id, 'Guild Assets', false, 'assets', 70
  from public.lib_categories c where c.name = 'Operations'
on conflict (category_id, name) do update set live_source = 'assets', needs_approval = false;

-- ---------- Reset the Site keeps the type (109, with Guild Assets added) ----------
create or replace function public.library_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if to_regclass('public.lib_documents') is not null then
    perform set_config('qgpc.resetting', 'on', true);
    delete from public.lib_versions where true;
    delete from public.lib_documents where true;
    delete from public.lib_types where name not in ('Bylaws','Policies','Procedures','Standing Rules','Meeting Minutes',
      'Financial Reports','Slide Shows','Program Contracts','Board History','Newsletters','Guild Assets','Quilt Show','Auctions','Patterns','Tips & Tricks');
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
        ('Operations',       'Guild Assets',      false, 'assets',         70),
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

commit;
