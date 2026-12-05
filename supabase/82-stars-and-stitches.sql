-- =====================================================================
-- 82-stars-and-stitches.sql  (run once in the Supabase SQL editor, after 81)
-- Renames the "Patriot Patchwork" program to "Stars and Stitches" everywhere
-- in the database: the Chair role and its key, tables, functions, policies,
-- indexes, triggers, the pattern file bucket, and stored text. Data, role
-- assignments and permissions are kept.
--
-- All or nothing: if anything fails, nothing is changed. Safe to run twice.
-- Do NOT run the new 76-stars-and-stitches.sql on this database before this.
-- Afterwards, delete the old empty bucket "patriot-patterns" by hand in
-- Supabase > Storage, then make a fresh backup (older backups use the old names).
-- =====================================================================

begin;

-- Stored files cannot be moved by SQL, so stop if the old bucket still has any.
do $$
begin
  if exists (select 1 from storage.objects where bucket_id = 'patriot-patterns') then
    raise exception 'The patriot-patterns bucket still has files. Delete those patterns on the site (note them to add again), then run this script again. Nothing was changed.';
  end if;
end $$;

-- ---------- the Chair role ----------
insert into public.roles (role_key, label, sort_order, is_board)
select 'stars_and_stitches_chair', 'Stars and Stitches Chair', sort_order, is_board
  from public.roles where role_key = 'patriot_patchwork_chair'
on conflict (role_key) do nothing;

-- Move every stored use of the old key to the new one (role assignments,
-- role history, To-Do assignments and any other text column).
do $$
declare c record;
begin
  for c in
    select col.table_name, col.column_name, col.udt_name
      from information_schema.columns col
      join information_schema.tables t using (table_schema, table_name)
     where col.table_schema = 'public' and t.table_type = 'BASE TABLE'
       and col.udt_name in ('text', 'varchar', '_text') and col.is_generated = 'NEVER'
       and not (col.table_name = 'roles' and col.column_name = 'role_key')
  loop
    if c.udt_name = '_text' then
      execute format('update public.%I set %I = array_replace(%I, %L, %L) where %L = any (%I)',
        c.table_name, c.column_name, c.column_name, 'patriot_patchwork_chair', 'stars_and_stitches_chair', 'patriot_patchwork_chair', c.column_name);
    else
      execute format('update public.%I set %I = %L where %I = %L',
        c.table_name, c.column_name, 'stars_and_stitches_chair', c.column_name, 'patriot_patchwork_chair');
    end if;
  end loop;
end $$;

delete from public.roles where role_key = 'patriot_patchwork_chair';

-- ---------- tables, indexes, constraints, triggers, policies, functions ----------
create or replace function pg_temp.new_name(t text) returns text language sql immutable as $$
  select replace(replace(replace(replace(replace(replace(replace(t,
    'patriot_patchwork_chair', 'stars_and_stitches_chair'),
    'patriot-patchwork', 'stars-and-stitches'),
    'Patriot Patchwork', 'Stars and Stitches'),
    'pp_files_', 'stars_files_'),
    'pqnw', 'stars_qnw'),
    'patriot', 'stars'),
    'Patriot', 'Stars')
$$;

do $$
declare r record;
begin
  -- tables
  for r in select tablename from pg_tables where schemaname = 'public' and tablename like 'patriot\_%' loop
    execute format('alter table public.%I rename to %I', r.tablename, pg_temp.new_name(r.tablename));
  end loop;
  -- constraints (renaming a key constraint renames its index too)
  for r in select c.conname, t.relname from pg_constraint c
             join pg_class t on t.oid = c.conrelid join pg_namespace n on n.oid = t.relnamespace
            where n.nspname = 'public' and c.conname ~ '(patriot|pqnw)' loop
    execute format('alter table public.%I rename constraint %I to %I', r.relname, r.conname, pg_temp.new_name(r.conname));
  end loop;
  -- remaining indexes
  for r in select indexname from pg_indexes where schemaname = 'public' and indexname ~ '(patriot|pqnw)' loop
    execute format('alter index public.%I rename to %I', r.indexname, pg_temp.new_name(r.indexname));
  end loop;
  -- triggers
  for r in select g.tgname, t.relname from pg_trigger g
             join pg_class t on t.oid = g.tgrelid join pg_namespace n on n.oid = t.relnamespace
            where n.nspname = 'public' and not g.tgisinternal and g.tgname ~ 'patriot' loop
    execute format('alter trigger %I on public.%I rename to %I', r.tgname, r.relname, pg_temp.new_name(r.tgname));
  end loop;
  -- policy names on database tables (file storage rules are handled further down)
  for r in select tablename, policyname from pg_policies
            where schemaname = 'public' and policyname ~ '(patriot|pqnw)' loop
    execute format('alter policy %I on public.%I rename to %I', r.policyname, r.tablename, pg_temp.new_name(r.policyname));
  end loop;
  -- function names first (policies follow a renamed function by themselves)
  for r in select p.oid::regprocedure::text as sig, p.proname from pg_proc p
             join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname ~ 'patriot' loop
    execute format('alter function %s rename to %I', r.sig, pg_temp.new_name(r.proname));
  end loop;
  -- then the code inside every function that still mentions an old name
  -- (including Reset the Site and backup). Permissions on functions are kept.
  for r in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prokind = 'f' and p.prosrc ~* 'patriot' loop
    execute pg_temp.new_name(pg_get_functiondef(r.oid));
  end loop;
end $$;

-- ---------- file storage ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
select 'stars-patterns', 'stars-patterns', public, file_size_limit, allowed_mime_types
  from storage.buckets where id = 'patriot-patterns'
on conflict (id) do nothing;

-- File rules that use an old name. Supabase does not allow storage rules to be
-- altered, so each one is dropped and created again under its new name.
do $$
declare r record;
begin
  for r in select tablename, policyname, permissive, cmd, roles, qual, with_check from pg_policies
            where schemaname = 'storage'
              and (policyname || coalesce(qual, '') || coalesce(with_check, '')) ~* '(patriot|pp_files_)' loop
    execute format('drop policy %I on storage.%I', r.policyname, r.tablename);
    execute format('create policy %I on storage.%I as %s for %s to %s',
        pg_temp.new_name(r.policyname), r.tablename, r.permissive, r.cmd,
        (select string_agg(case when x = 'public' then 'public' else quote_ident(x) end, ', ') from unnest(r.roles::text[]) x))
      || coalesce(' using (' || pg_temp.new_name(r.qual) || ')', '')
      || coalesce(' with check (' || pg_temp.new_name(r.with_check) || ')', '');
  end loop;
end $$;

-- ---------- stored text ----------
update public.stars_settings
   set intro    = replace(intro, 'Patriot Patchwork', 'Stars and Stitches'),
       drop_off = replace(drop_off, 'Patriot Patchwork', 'Stars and Stitches'),
       needs    = replace(needs::text, 'Patriot Patchwork', 'Stars and Stitches')::jsonb
 where intro like '%Patriot Patchwork%' or drop_off like '%Patriot Patchwork%' or needs::text like '%Patriot Patchwork%';

-- Committee choices already ticked on Join and Renew forms.
update public.membership_requests
   set help_committees = array_replace(help_committees, 'Patriot Patchwork', 'Stars and Stitches')
 where 'Patriot Patchwork' = any (help_committees);

-- What's New posts (text, page and link), and what members have already seen.
update public.whats_new
   set page_key       = case when page_key = 'patriot' then 'stars' else page_key end,
       headline       = replace(headline, 'Patriot Patchwork', 'Stars and Stitches'),
       detail         = replace(detail, 'Patriot Patchwork', 'Stars and Stitches'),
       link_label     = replace(link_label, 'Patriot Patchwork', 'Stars and Stitches'),
       link_url       = replace(replace(link_url, 'patriot-patchwork', 'stars-and-stitches'), 'patriot-', 'stars-'),
       posted_by_role = replace(posted_by_role, 'Patriot Patchwork', 'Stars and Stitches')
 where page_key = 'patriot' or concat_ws(' ', headline, detail, link_label, link_url, posted_by_role) ~* 'patriot';

delete from public.last_seen o where o.page_key = 'patriot'
   and exists (select 1 from public.last_seen n where n.member_id = o.member_id and n.page_key = 'stars');
update public.last_seen set page_key = 'stars' where page_key = 'patriot';

-- Board role history entries for this chair.
update public.role_history set role_label = 'Stars and Stitches Chair'
 where role_key = 'stars_and_stitches_chair' and role_label like 'Patriot%';

notify pgrst, 'reload schema';

commit;
