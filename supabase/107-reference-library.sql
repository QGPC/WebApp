-- =====================================================================
-- 107-reference-library.sql  (run once in the Supabase SQL editor, after 106)
-- The Reference Library: categories, types, documents and their versions,
-- with draft / approved / earlier versions, a private file bucket, and a
-- Guild Librarian role.
--   Librarian, Administrators, Superuser: add, change, archive and delete documents,
--       add categories and types, add files, approve versions.
--   Secretary and Vice President: also approve and return versions to draft.
--   Who sees a document is set on the document: Public (visitors too), Members only,
--       or Board only. Board members, the Librarian and Administrators also see drafts.
--       Members see approved versions and earlier approved versions. Visitors see
--       approved versions of public documents only.
--   Files: PDF, JPG or PNG only, 25 MB at most, in the private bucket library-files.
--   Board minutes and financial reports are NOT copied here. Once the Secretary or
--   Treasurer has marked one approved in the Board section, signed-in members may
--   read it (this file adds that rule) and the library pages list it under Operations.
--   Governance (archive only) documents can be archived but never deleted.
-- Safe to run twice. If 75-board.sql is ever run again, run this file after it.
--
-- WHAT THIS ADDS (for the backup list): tables lib_categories, lib_types, lib_documents,
-- lib_versions; private Storage bucket library-files; role librarian.
-- =====================================================================

begin;

-- ---------- role ----------
-- A Coordinator: not a Board member.
insert into public.roles (role_key, label, sort_order, is_board)
values ('librarian', 'Guild Librarian', 46, false)
on conflict (role_key) do update set label = excluded.label, sort_order = excluded.sort_order, is_board = false;

-- ---------- who may do what ----------
create or replace function public.lib_is_staff()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (public.can_see_members_area() and public.has_role('librarian'))
$$;
-- Staff, plus the Secretary and Vice President, may approve.
create or replace function public.lib_can_approve()
returns boolean language sql stable security definer set search_path = public as $$
  select public.lib_is_staff() or public.board_can_secretary()
$$;
-- May this person open documents set to this audience at all?
create or replace function public.lib_doc_open(p_aud text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.lib_is_staff()
      or p_aud = 'public'
      or (p_aud = 'members' and public.can_see_members_area())
      or (p_aud = 'board' and public.board_can_view())
$$;

-- ---------- tables ----------
create table if not exists public.lib_categories (
  id               int generated always as identity primary key,
  name             text not null unique check (length(btrim(name)) between 1 and 80),
  blurb            text not null default '' check (length(blurb) <= 300),
  sort_order       int not null default 100,
  keeps_versions   boolean not null default false,   -- draft / approved / earlier versions
  archive_only     boolean not null default false,   -- documents can be archived, never deleted
  default_audience text not null default 'members' check (default_audience in ('public', 'members', 'board')),
  created_at       timestamptz not null default now()
);

create table if not exists public.lib_types (
  id             int generated always as identity primary key,
  category_id    int not null references public.lib_categories (id) on delete cascade,
  name           text not null check (length(btrim(name)) between 1 and 80),
  needs_approval boolean not null default true,   -- false: a new file is approved as it is added
  live_source    text check (live_source in ('board_minutes', 'board_reports', 'role_history')),
  sort_order     int not null default 100,
  unique (category_id, name)
);

create table if not exists public.lib_documents (
  id          uuid primary key default gen_random_uuid(),
  category_id int not null references public.lib_categories (id) on delete restrict,
  type_id     int not null references public.lib_types (id) on delete restrict,
  title       text not null check (length(btrim(title)) between 1 and 150),
  description text not null default '' check (length(description) <= 1000),
  topics      text[] not null default '{}' check (cardinality(topics) <= 12),
  audience    text not null default 'members' check (audience in ('public', 'members', 'board')),
  doc_year    int check (doc_year between 1900 and 2200),
  archived    boolean not null default false,
  created_by  uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists lib_documents_cat on public.lib_documents (category_id, type_id);

create table if not exists public.lib_versions (
  id               uuid primary key default gen_random_uuid(),
  document_id      uuid not null references public.lib_documents (id) on delete cascade,
  label            text not null default '' check (length(label) <= 60),
  file_path        text not null check (file_path like 'docs/%'),
  file_name        text not null check (length(file_name) <= 200),
  size_bytes       bigint check (size_bytes between 0 and 26214400),
  status           text not null default 'draft' check (status in ('draft', 'approved', 'earlier')),
  approved_on      date,
  approved_how     text check (approved_how in ('Board vote', 'Membership vote', 'Officer decision',
                     'No approval needed', 'Approved before the library', 'Other')),
  approved_by_name text,
  note             text not null default '' check (length(note) <= 500),
  created_by       uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at       timestamptz not null default now(),
  check (status = 'draft' or approved_how is not null)
);
create index if not exists lib_versions_doc on public.lib_versions (document_id);
-- One approved (current) version per document.
create unique index if not exists lib_versions_one_current on public.lib_versions (document_id) where status = 'approved';

drop trigger if exists lib_documents_updated on public.lib_documents;
create trigger lib_documents_updated before update on public.lib_documents
  for each row execute function public.set_updated_at();

-- ---------- what a person can see ----------
-- A document is listed when the person may open its audience and there is something to show:
-- an approved version, or (staff and Board) anything.
create or replace function public.lib_doc_visible(p_doc uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.lib_documents d
     where d.id = p_doc and public.lib_doc_open(d.audience)
       and (public.lib_is_staff() or public.board_can_view()
            or exists (select 1 from public.lib_versions v where v.document_id = d.id and v.status = 'approved')))
$$;
create or replace function public.lib_version_visible(p_doc uuid, p_status text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.lib_documents d
     where d.id = p_doc and public.lib_doc_open(d.audience)
       and (public.lib_is_staff() or public.board_can_view()
            or p_status = 'approved'
            or (p_status = 'earlier' and public.can_see_members_area())))
$$;
create or replace function public.lib_file_visible(p_path text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.lib_is_staff() or exists (
    select 1 from public.lib_versions v
     where v.file_path = p_path and public.lib_version_visible(v.document_id, v.status))
$$;

-- ---------- row rules ----------
do $$
declare t text;
begin
  foreach t in array array['lib_categories', 'lib_types', 'lib_documents', 'lib_versions'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

grant select on public.lib_categories, public.lib_types, public.lib_documents, public.lib_versions to anon, authenticated;
grant insert, update, delete on public.lib_categories, public.lib_types, public.lib_documents to authenticated;

drop policy if exists lib_categories_read on public.lib_categories;
create policy lib_categories_read on public.lib_categories for select to anon, authenticated using (true);
drop policy if exists lib_categories_write on public.lib_categories;
create policy lib_categories_write on public.lib_categories for all to authenticated
  using (public.lib_is_staff()) with check (public.lib_is_staff());

drop policy if exists lib_types_read on public.lib_types;
create policy lib_types_read on public.lib_types for select to anon, authenticated using (true);
drop policy if exists lib_types_write on public.lib_types;
create policy lib_types_write on public.lib_types for all to authenticated
  using (public.lib_is_staff()) with check (public.lib_is_staff());

drop policy if exists lib_documents_read on public.lib_documents;
create policy lib_documents_read on public.lib_documents for select to anon, authenticated
  using (public.lib_is_staff() or public.lib_doc_visible(id));
drop policy if exists lib_documents_add on public.lib_documents;
create policy lib_documents_add on public.lib_documents for insert to authenticated
  with check (public.lib_is_staff());
drop policy if exists lib_documents_change on public.lib_documents;
create policy lib_documents_change on public.lib_documents for update to authenticated
  using (public.lib_is_staff()) with check (public.lib_is_staff());
drop policy if exists lib_documents_remove on public.lib_documents;
create policy lib_documents_remove on public.lib_documents for delete to authenticated
  using (public.lib_is_staff());

-- Versions are only written through the functions below. The website can read them.
drop policy if exists lib_versions_read on public.lib_versions;
create policy lib_versions_read on public.lib_versions for select to anon, authenticated
  using (public.lib_version_visible(document_id, status));

-- A category or type cannot be removed while documents use it (the foreign keys already say so);
-- archive-only documents are never deleted; live-record types take no uploaded documents.
create or replace function public.lib_documents_guard()
returns trigger language plpgsql set search_path = public as $$
declare v_arch boolean; v_live text; v_cat int;
begin
  if tg_op = 'DELETE' then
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
drop trigger if exists lib_documents_guard on public.lib_documents;
create trigger lib_documents_guard before insert or update or delete on public.lib_documents
  for each row execute function public.lib_documents_guard();

-- ---------- adding, approving and removing versions ----------
-- p_mode: 'draft' (when the category keeps versions and the type needs approval)
--         'approved_before' (a document that was approved before the library existed)
create or replace function public.lib_add_version(p_doc uuid, p_label text, p_path text, p_name text,
                                                  p_size bigint, p_note text default '', p_mode text default 'draft')
returns uuid language plpgsql security definer set search_path = public as $$
declare v_keeps boolean; v_needs boolean; v_status text := 'draft'; v_how text; v_on date; v_id uuid;
        v_who text;
begin
  if not public.lib_is_staff() then raise exception 'Only the Librarian or an Administrator can add files.'; end if;
  if p_path is null or p_path not like 'docs/%' then raise exception 'That file is not in the library folder.'; end if;
  if lower(coalesce(p_name, '')) !~ '\.(pdf|jpe?g|png)$' then raise exception 'Only PDF and picture (JPG, PNG) files can be added.'; end if;
  if p_size is null or p_size > 26214400 then raise exception 'That file is over 25 MB.'; end if;
  select c.keeps_versions, t.needs_approval into v_keeps, v_needs
    from public.lib_documents d
    join public.lib_categories c on c.id = d.category_id
    join public.lib_types t on t.id = d.type_id
   where d.id = p_doc;
  if v_keeps is null then raise exception 'That document was not found.'; end if;
  if not (v_keeps and v_needs) then
    v_status := 'approved'; v_how := 'No approval needed'; v_on := public.guild_today();
  elsif p_mode = 'approved_before' then
    v_status := 'approved'; v_how := 'Approved before the library';
  end if;
  if v_status = 'approved' then
    update public.lib_versions set status = 'earlier' where document_id = p_doc and status = 'approved';
  end if;
  select btrim(m.first_name || ' ' || m.last_name) into v_who from public.members m where m.id = public.current_member_id();
  insert into public.lib_versions (document_id, label, file_path, file_name, size_bytes, status,
                                   approved_on, approved_how, approved_by_name, note)
  values (p_doc, coalesce(btrim(p_label), ''), p_path, p_name, p_size, v_status, v_on, v_how,
          case when v_status = 'approved' then v_who end, coalesce(btrim(p_note), ''))
  returning id into v_id;
  update public.lib_documents set updated_at = now() where id = p_doc;
  return v_id;
end $$;

create or replace function public.lib_approve_version(p_id uuid, p_date date, p_how text)
returns void language plpgsql security definer set search_path = public as $$
declare v_doc uuid; v_who text;
begin
  if not public.lib_can_approve() then raise exception 'Only the Librarian, Secretary, Vice President or an Administrator can approve a version.'; end if;
  if p_how not in ('Board vote', 'Membership vote', 'Officer decision', 'No approval needed',
                   'Approved before the library', 'Other') then
    raise exception 'Choose how it was approved.';
  end if;
  if p_date is not null and p_date > public.guild_today() then raise exception 'The approval date cannot be in the future.'; end if;
  if p_date is null and p_how <> 'Approved before the library' then raise exception 'Enter the date it was approved.'; end if;
  select document_id into v_doc from public.lib_versions where id = p_id and status = 'draft';
  if v_doc is null then raise exception 'Only a draft can be approved.'; end if;
  select btrim(m.first_name || ' ' || m.last_name) into v_who from public.members m where m.id = public.current_member_id();
  update public.lib_versions set status = 'earlier' where document_id = v_doc and status = 'approved';
  update public.lib_versions set status = 'approved', approved_on = p_date, approved_how = p_how, approved_by_name = v_who
   where id = p_id;
  update public.lib_documents set updated_at = now() where id = v_doc;
end $$;

-- Approve many imported drafts at once ("Approved before the library", no date).
create or replace function public.lib_approve_drafts(p_ids uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_doc uuid; v_who text; n int := 0;
begin
  if not public.lib_can_approve() then raise exception 'Only the Librarian, Secretary, Vice President or an Administrator can approve a version.'; end if;
  select btrim(m.first_name || ' ' || m.last_name) into v_who from public.members m where m.id = public.current_member_id();
  foreach v_id in array coalesce(p_ids, '{}') loop
    select document_id into v_doc from public.lib_versions where id = v_id and status = 'draft';
    if v_doc is null then continue; end if;
    update public.lib_versions set status = 'earlier' where document_id = v_doc and status = 'approved';
    update public.lib_versions set status = 'approved', approved_on = null,
           approved_how = 'Approved before the library', approved_by_name = v_who where id = v_id;
    update public.lib_documents set updated_at = now() where id = v_doc;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Takes the current approved version back to a draft; the newest earlier version becomes current again.
create or replace function public.lib_return_to_draft(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_doc uuid; v_prev uuid;
begin
  if not public.lib_can_approve() then raise exception 'Only the Librarian, Secretary, Vice President or an Administrator can return a version to draft.'; end if;
  select document_id into v_doc from public.lib_versions where id = p_id and status = 'approved';
  if v_doc is null then raise exception 'Only the current approved version can be returned to draft.'; end if;
  update public.lib_versions set status = 'draft', approved_on = null, approved_how = null, approved_by_name = null where id = p_id;
  select id into v_prev from public.lib_versions where document_id = v_doc and status = 'earlier'
   order by approved_on desc nulls last, created_at desc limit 1;
  if v_prev is not null then update public.lib_versions set status = 'approved' where id = v_prev; end if;
  update public.lib_documents set updated_at = now() where id = v_doc;
end $$;

-- Removes a draft. Returns its file path so the page can remove the file too.
create or replace function public.lib_delete_draft(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare v_path text;
begin
  if not public.lib_is_staff() then raise exception 'Only the Librarian or an Administrator can delete a draft.'; end if;
  delete from public.lib_versions where id = p_id and status = 'draft' returning file_path into v_path;
  if v_path is null then raise exception 'Only a draft can be deleted. Earlier and approved versions are kept.'; end if;
  return v_path;
end $$;

create or replace function public.lib_storage_bytes()
returns bigint language sql stable security definer set search_path = public as $$
  select case when public.lib_is_staff() then coalesce((select sum(size_bytes) from public.lib_versions), 0) end
$$;

revoke all on function public.lib_is_staff(), public.lib_can_approve(), public.lib_doc_open(text),
  public.lib_doc_visible(uuid), public.lib_version_visible(uuid, text), public.lib_file_visible(text),
  public.lib_add_version(uuid, text, text, text, bigint, text, text), public.lib_approve_version(uuid, date, text),
  public.lib_approve_drafts(uuid[]), public.lib_return_to_draft(uuid), public.lib_delete_draft(uuid),
  public.lib_storage_bytes() from public;
grant execute on function public.lib_is_staff(), public.lib_can_approve(), public.lib_doc_open(text),
  public.lib_doc_visible(uuid), public.lib_version_visible(uuid, text), public.lib_file_visible(text)
  to anon, authenticated;
grant execute on function public.lib_add_version(uuid, text, text, text, bigint, text, text),
  public.lib_approve_version(uuid, date, text), public.lib_approve_drafts(uuid[]),
  public.lib_return_to_draft(uuid), public.lib_delete_draft(uuid), public.lib_storage_bytes() to authenticated;

-- ---------- files (private bucket) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('library-files', 'library-files', false, 26214400,
        array['application/pdf', 'image/jpeg', 'image/png'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists library_files_read on storage.objects;
create policy library_files_read on storage.objects for select to anon, authenticated
  using (bucket_id = 'library-files' and public.lib_file_visible(name));
drop policy if exists library_files_add on storage.objects;
create policy library_files_add on storage.objects for insert to authenticated
  with check (bucket_id = 'library-files' and name like 'docs/%' and public.lib_is_staff());
-- A file is never written over from the website. Only a Superuser restoring a backup does that.
drop policy if exists library_files_change on storage.objects;
create policy library_files_change on storage.objects for update to authenticated
  using (bucket_id = 'library-files' and public.is_superuser())
  with check (bucket_id = 'library-files' and public.is_superuser());
drop policy if exists library_files_remove on storage.objects;
create policy library_files_remove on storage.objects for delete to authenticated
  using (bucket_id = 'library-files' and public.lib_is_staff());

-- ---------- Board minutes and financial reports: approved ones are open to members ----------
-- (The Board section still keeps them; nothing is copied. Drafts and unapproved items stay Board only.)
drop policy if exists board_minutes_members_read on public.board_minutes;
create policy board_minutes_members_read on public.board_minutes for select to authenticated
  using (status = 'published' and approved_on is not null and public.can_see_members_area());
drop policy if exists board_reports_members_read on public.board_reports;
create policy board_reports_members_read on public.board_reports for select to authenticated
  using (status = 'published' and approved_on is not null and public.can_see_members_area());

create or replace function public.board_file_visible(p_path text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.board_file_editor(p_path) or (public.board_can_view() and (
       exists (select 1 from public.board_agendas where file_path = p_path and status = 'published')
    or exists (select 1 from public.board_minutes where file_path = p_path and status = 'published')
    or exists (select 1 from public.board_reports where file_path = p_path and status = 'published')))
   or (public.can_see_members_area() and (
       exists (select 1 from public.board_minutes where file_path = p_path and status = 'published' and approved_on is not null)
    or exists (select 1 from public.board_reports where file_path = p_path and status = 'published' and approved_on is not null)))
$$;

-- Board files are PDFs from now on (files already stored keep working).
update storage.buckets set file_size_limit = 26214400, allowed_mime_types = array['application/pdf']
 where id = 'board-files';

-- ---------- starting categories and types ----------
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
    ('Events',           'Quilt Show',        true,  null,             10),
    ('Events',           'Auctions',          true,  null,             20),
    ('Reference',        'Patterns',          true,  null,             10),
    ('Reference',        'Tips & Tricks',     true,  null,             20)
  ) as v(cat, t, na, ls, so)
  join public.lib_categories c on c.name = v.cat
on conflict (category_id, name) do nothing;

commit;
