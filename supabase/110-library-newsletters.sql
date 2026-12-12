-- =====================================================================
-- 110-library-newsletters.sql  (run once in the Supabase SQL editor, after 108 and before 109; safe to run twice)
-- Adds the type "Newsletters" to Operations in the Reference Library. The newsletters stay in the
-- Newsletters area (one place only); the library lists each issue when it is published.
-- Members already read published newsletters, so no new access rules are needed.
-- =====================================================================
begin;

do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.lib_types'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) like '%live_source%' loop
    execute format('alter table public.lib_types drop constraint %I', c);
  end loop;
  alter table public.lib_types add constraint lib_types_live_source_check
    check (live_source in ('board_minutes', 'board_reports', 'role_history', 'newsletters'));
end $$;

insert into public.lib_types (category_id, name, needs_approval, live_source, sort_order)
select c.id, 'Newsletters', false, 'newsletters', 60
  from public.lib_categories c where c.name = 'Operations'
on conflict (category_id, name) do update set live_source = 'newsletters', needs_approval = false;

commit;
