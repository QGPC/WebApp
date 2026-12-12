-- =====================================================================
-- 108-library-completions.sql  (run once in the Supabase SQL editor, after 107)
-- Finishes the Reference Library:
--   1. Board Role History is open to every signed-in member (Administrator and Superuser
--      entries included). It stays stored once, in role_history; the library only shows it.
--   2. A fifth audience, "Committee only", for library documents (the Auction committee).
--   3. Auction Committee Notes: dated entries with optional files for each auction year,
--      written by the Auction Chair and the Auction Committee, read by the committee while
--      they are working notes and by every signed-in member once the Chair finalizes them.
--      The library lists each year's notes as a live record (never a copy).
--   Committee = the Auction Chair, Administrators and the Superuser, plus the people named
--   on that year's Auction Committee page.
--   A committee member changes or deletes only their own entries; the Chair, Administrators
--   and the Superuser change any, until the notes are final.
--   Finalizing locks the notes. The Chair, Administrators and the Superuser may reopen them.
-- Safe to run twice. Needs 88, 99 and 107 first.
--
-- WHAT THIS ADDS (for the backup list): tables auction_notes, auction_note_files,
-- auction_note_status; private Storage bucket auction-notes.
-- =====================================================================

begin;

-- ---------- 0. earlier versions added at first set-up ----------
-- Adds a file as an EARLIER approved version of a document that keeps versions
-- (the current version stays as it is).
create or replace function public.lib_add_earlier(p_doc uuid, p_label text, p_path text, p_name text,
                                                  p_size bigint, p_note text default '')
returns uuid language plpgsql security definer set search_path = public as $$
declare v_keeps boolean; v_id uuid;
begin
  if not public.lib_is_staff() then raise exception 'Only the Librarian or an Administrator can add files.'; end if;
  if p_path is null or p_path not like 'docs/%' then raise exception 'That file is not in the library folder.'; end if;
  if lower(coalesce(p_name, '')) !~ '\.(pdf|jpe?g|png)$' then raise exception 'Only PDF and picture (JPG, PNG) files can be added.'; end if;
  if p_size is null or p_size > 26214400 then raise exception 'That file is over 25 MB.'; end if;
  select c.keeps_versions into v_keeps from public.lib_documents d join public.lib_categories c on c.id = d.category_id where d.id = p_doc;
  if v_keeps is null then raise exception 'That document was not found.'; end if;
  if not v_keeps then raise exception 'That document does not keep earlier versions.'; end if;
  insert into public.lib_versions (document_id, label, file_path, file_name, size_bytes, status, approved_how, note)
  values (p_doc, coalesce(btrim(p_label), ''), p_path, p_name, p_size, 'earlier', 'Approved before the library', coalesce(btrim(p_note), ''))
  returning id into v_id;
  update public.lib_documents set updated_at = now() where id = p_doc;
  return v_id;
end $$;
revoke all on function public.lib_add_earlier(uuid, text, text, text, bigint, text) from public, anon;
grant execute on function public.lib_add_earlier(uuid, text, text, text, bigint, text) to authenticated;

-- ---------- 1. role history open to members ----------
drop policy if exists role_history_select on public.role_history;
create policy role_history_select on public.role_history for select to authenticated
  using (public.is_admin() or public.can_see_members_area());

-- ---------- 2. Committee only audience ----------
-- Is the person on the current auction year's committee (or the Auction Chair or an Administrator)?
create or replace function public.auction_on_committee()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.auction_manager() or (public.can_see_members_area() and exists (
    select 1 from public.auction_committee c
     where c.year = public.auction_year() and c.member_id = public.current_member_id())), false)
$$;

alter table public.lib_documents drop constraint if exists lib_documents_audience_check;
alter table public.lib_documents add constraint lib_documents_audience_check
  check (audience in ('public', 'members', 'board', 'committee'));
alter table public.lib_categories drop constraint if exists lib_categories_default_audience_check;
alter table public.lib_categories add constraint lib_categories_default_audience_check
  check (default_audience in ('public', 'members', 'board', 'committee'));

create or replace function public.lib_doc_open(p_aud text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.lib_is_staff()
      or p_aud = 'public'
      or (p_aud = 'members' and public.can_see_members_area())
      or (p_aud = 'board' and public.board_can_view())
      or (p_aud = 'committee' and public.auction_on_committee())
$$;

-- ---------- 3. Auction Committee Notes ----------
create table if not exists public.auction_note_status (
  year       int primary key references public.auction_events (year) on delete cascade,
  final_at   timestamptz not null default now(),
  final_by   uuid references public.members (id) on delete set null,
  final_name text not null default ''
);

create table if not exists public.auction_notes (
  id          uuid primary key default gen_random_uuid(),
  year        int  not null references public.auction_events (year) on delete cascade,
  entry_date  date not null check (entry_date between date '2000-01-01' and date '2200-12-31'),
  title       text not null check (length(btrim(title)) between 1 and 150),
  body        text not null default '' check (length(body) <= 20000),
  author_name text not null default '',
  created_by  uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (id, year)
);
create index if not exists auction_notes_year on public.auction_notes (year, entry_date);

create table if not exists public.auction_note_files (
  id         uuid primary key default gen_random_uuid(),
  note_id    uuid not null,
  year       int  not null,
  file_path  text not null check (file_path like 'notes/%'),
  file_name  text not null check (length(file_name) <= 200),
  size_bytes bigint check (size_bytes between 0 and 26214400),
  created_at timestamptz not null default now(),
  foreign key (note_id, year) references public.auction_notes (id, year) on delete cascade
);
create index if not exists auction_note_files_note on public.auction_note_files (note_id);

drop trigger if exists auction_notes_updated on public.auction_notes;
create trigger auction_notes_updated before update on public.auction_notes
  for each row execute function public.set_updated_at();

-- The database writes the author's name; it cannot be typed in.
create or replace function public.auction_notes_author()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    select btrim(m.first_name || ' ' || m.last_name) into new.author_name
      from public.members m where m.id = public.current_member_id();
    new.author_name := coalesce(new.author_name, '');
  else
    new.author_name := old.author_name; new.created_by := old.created_by; new.year := old.year;
  end if;
  return new;
end $$;
drop trigger if exists auction_notes_author on public.auction_notes;
create trigger auction_notes_author before insert or update on public.auction_notes
  for each row execute function public.auction_notes_author();

create or replace function public.auction_notes_final(p_year int)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.auction_note_status where year = p_year)
$$;
-- May write notes for this year (committee, and only while the notes are not final).
create or replace function public.auction_notes_can_write(p_year int)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.can_see_members_area() and not public.auction_notes_final(p_year) and (
    public.auction_manager() or exists (select 1 from public.auction_committee c
       where c.year = p_year and c.member_id = public.current_member_id())), false)
$$;
-- May read this year's notes: the committee always, every signed-in member once final.
create or replace function public.auction_notes_can_read(p_year int)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.can_see_members_area() and (
    public.auction_manager()
    or exists (select 1 from public.auction_committee c where c.year = p_year and c.member_id = public.current_member_id())
    or public.auction_notes_final(p_year)), false)
$$;
-- May change or delete this entry: the Chair and Administrators any, the author their own; not once final.
create or replace function public.auction_notes_can_edit(p_year int, p_author uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.auction_notes_can_write(p_year)
     and (public.auction_manager() or p_author = public.current_member_id())
$$;

do $$
declare t text;
begin
  foreach t in array array['auction_note_status', 'auction_notes', 'auction_note_files'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
grant insert, update, delete on public.auction_notes, public.auction_note_files to authenticated;

drop policy if exists ans_read on public.auction_note_status;
create policy ans_read on public.auction_note_status for select to authenticated
  using (public.can_see_members_area());

drop policy if exists an_read on public.auction_notes;
create policy an_read on public.auction_notes for select to authenticated
  using (public.auction_notes_can_read(year));
drop policy if exists an_add on public.auction_notes;
create policy an_add on public.auction_notes for insert to authenticated
  with check (public.auction_notes_can_write(year) and created_by = public.current_member_id());
drop policy if exists an_change on public.auction_notes;
create policy an_change on public.auction_notes for update to authenticated
  using (public.auction_notes_can_edit(year, created_by)) with check (public.auction_notes_can_edit(year, created_by));
drop policy if exists an_remove on public.auction_notes;
create policy an_remove on public.auction_notes for delete to authenticated
  using (public.auction_notes_can_edit(year, created_by));

drop policy if exists anf_read on public.auction_note_files;
create policy anf_read on public.auction_note_files for select to authenticated
  using (public.auction_notes_can_read(year));
drop policy if exists anf_add on public.auction_note_files;
create policy anf_add on public.auction_note_files for insert to authenticated
  with check (public.auction_notes_can_write(auction_note_files.year)
              and auction_note_files.file_path like 'notes/' || auction_note_files.year || '/%'
              and exists (select 1 from public.auction_notes n where n.id = auction_note_files.note_id
                          and (public.auction_manager() or n.created_by = public.current_member_id())));
drop policy if exists anf_remove on public.auction_note_files;
create policy anf_remove on public.auction_note_files for delete to authenticated
  using (public.auction_notes_can_write(year)
         and (public.auction_manager() or exists (select 1 from public.auction_notes n
               where n.id = auction_note_files.note_id and n.created_by = public.current_member_id())));

-- Finalize and reopen: the Auction Chair, Administrators and the Superuser.
create or replace function public.auction_notes_finalize(p_year int)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  if not (public.auction_manager() and public.can_see_members_area()) then
    raise exception 'Only the Auction Chair or an Administrator can finalize the notes.';
  end if;
  if not exists (select 1 from public.auction_notes where year = p_year) then
    raise exception 'There are no notes for that year yet.';
  end if;
  select btrim(m.first_name || ' ' || m.last_name) into v_name from public.members m where m.id = public.current_member_id();
  insert into public.auction_note_status (year, final_by, final_name) values (p_year, public.current_member_id(), coalesce(v_name, ''))
    on conflict (year) do nothing;
end $$;
create or replace function public.auction_notes_reopen(p_year int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not (public.auction_manager() and public.can_see_members_area()) then
    raise exception 'Only the Auction Chair or an Administrator can reopen the notes.';
  end if;
  delete from public.auction_note_status where year = p_year;
end $$;

revoke all on function public.auction_on_committee(), public.auction_notes_final(int), public.auction_notes_can_write(int),
  public.auction_notes_can_read(int), public.auction_notes_can_edit(int, uuid),
  public.auction_notes_finalize(int), public.auction_notes_reopen(int) from public, anon;
grant execute on function public.auction_on_committee(), public.auction_notes_final(int), public.auction_notes_can_write(int),
  public.auction_notes_can_read(int), public.auction_notes_can_edit(int, uuid),
  public.auction_notes_finalize(int), public.auction_notes_reopen(int) to authenticated;
-- the library's anonymous visibility checks call lib_doc_open, which now calls auction_on_committee
grant execute on function public.auction_on_committee() to anon;

-- ---------- files (private bucket) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('auction-notes', 'auction-notes', false, 26214400, array['application/pdf', 'image/jpeg', 'image/png'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Paths are notes/<year>/<id>-<name>.<ext>
create or replace function public.auction_notes_path_year(p_path text)
returns int language sql immutable as $$
  select case when split_part(p_path, '/', 1) = 'notes' and split_part(p_path, '/', 2) ~ '^[0-9]{4}$'
              then split_part(p_path, '/', 2)::int end
$$;

drop policy if exists auction_notes_files_read on storage.objects;
create policy auction_notes_files_read on storage.objects for select to authenticated
  using (bucket_id = 'auction-notes' and public.auction_notes_can_read(coalesce(public.auction_notes_path_year(name), -1)));
drop policy if exists auction_notes_files_add on storage.objects;
create policy auction_notes_files_add on storage.objects for insert to authenticated
  with check (bucket_id = 'auction-notes' and public.auction_notes_can_write(coalesce(public.auction_notes_path_year(name), -1)));
drop policy if exists auction_notes_files_change on storage.objects;
create policy auction_notes_files_change on storage.objects for update to authenticated
  using (bucket_id = 'auction-notes' and public.is_superuser())
  with check (bucket_id = 'auction-notes' and public.is_superuser());
drop policy if exists auction_notes_files_remove on storage.objects;
create policy auction_notes_files_remove on storage.objects for delete to authenticated
  using (bucket_id = 'auction-notes' and public.auction_notes_can_write(coalesce(public.auction_notes_path_year(name), -1)));

commit;
