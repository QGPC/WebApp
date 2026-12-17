-- =====================================================================
-- 116-library-programs.sql  (run once in the Supabase SQL editor, after 115; safe to run twice)
-- Reference Library > Operations: "Program Contracts" becomes "Programs", which shows the speakers,
-- contact details and contracts read-only, as they are stored by Program Planning (one place only).
-- Who sees what is unchanged (113, 114, 115): Program Chair, Vice President, Administrators, Superuser;
-- the contact log only for the Vice President, Administrators and the Superuser.
-- Also teaches Reset the Site (112) to keep the Programs type.
-- If 107, 109, 110 or 112 is ever run again, run this file again afterward.
-- =====================================================================
begin;

do $$
declare c text; cat int;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.lib_types'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%live_source%' loop
    execute format('alter table public.lib_types drop constraint %I', c);
  end loop;
  alter table public.lib_types add constraint lib_types_live_source_check
    check (live_source in ('board_minutes', 'board_reports', 'role_history', 'newsletters', 'assets', 'programs'));

  select id into cat from public.lib_categories where name = 'Operations';
  if exists (select 1 from public.lib_documents d join public.lib_types t on t.id = d.type_id
              where t.category_id = cat and t.name in ('Program Contracts', 'Programs')) then
    raise exception 'There are documents filed under Program Contracts. Move or delete them in the Reference Library first, then run this again.';
  end if;
  if exists (select 1 from public.lib_types where category_id = cat and name = 'Programs') then
    delete from public.lib_types where category_id = cat and name = 'Program Contracts';
  else
    update public.lib_types set name = 'Programs' where category_id = cat and name = 'Program Contracts';
  end if;
  insert into public.lib_types (category_id, name, needs_approval, live_source, sort_order)
  values (cat, 'Programs', false, 'programs', 40)
  on conflict (category_id, name) do update set live_source = 'programs', needs_approval = false;
  update public.lib_categories set blurb = 'Slide shows, meeting minutes, financial reports and programs.'
   where id = cat and blurb = 'Slide shows, meeting minutes, financial reports and program contracts.';
end $$;

create or replace function public.library_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if to_regclass('public.lib_documents') is not null then
    perform set_config('qgpc.resetting', 'on', true);
    delete from public.lib_versions where true;
    delete from public.lib_documents where true;
    delete from public.lib_types where name not in ('Bylaws','Policies','Procedures','Standing Rules','Meeting Minutes',
      'Financial Reports','Slide Shows','Programs','Board History','Newsletters','Guild Assets','Quilt Show','Auctions','Patterns','Tips & Tricks');
    delete from public.lib_categories where name not in ('Guild Governance','Operations','Events','Reference');
    insert into public.lib_categories (name, blurb, sort_order, keeps_versions, archive_only, default_audience) values
      ('Guild Governance', 'Bylaws, policies, procedures and standing rules.', 10, true,  true,  'public'),
      ('Operations',       'Slide shows, meeting minutes, financial reports and programs.', 20, true, false, 'members'),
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
        ('Operations',       'Programs',          false, 'programs',       40),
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
