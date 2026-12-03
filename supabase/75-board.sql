-- =====================================================================
-- 75-board.sql  (run once in the Supabase SQL editor, after 74)
-- The Board section: meeting agendas, board minutes, financial reports,
-- board meeting attendance and quorum.
--   Agenda:             add/change/delete by the President.
--   Minutes:            add/change/delete by the Secretary and Vice President.
--   Financial reports:  add/change/delete by the Treasurer.
--   Approve (dated):    Secretary and Vice President, published minutes and reports only.
--   Attendance, quorum: Secretary and Vice President.
--   Administrators and the Superuser can do all of the above.
--   Everyone on the Board (Executive Board and committee chairs) reads what is
--   published. Drafts and their files are seen only by those who can change them.
--   Any change to an approved document removes the approval.
--   Reset the Site always clears attendance, guests and quorum numbers; the documents
--   follow "The pages and files the chairs prepared".
-- Safe to run twice. If 74 (or an earlier reset script) is ever run again, run this after it.
--
-- WHAT THIS ADDS (for the backup list): tables board_agendas, board_minutes, board_reports,
-- board_attendance, board_guests, board_quorum; private Storage bucket board-files.
-- =====================================================================

begin;

-- Board = Executive Board plus every committee chair. Roles added after file 15
-- (Block of the Month Chair) did not get the flag.
update public.roles set is_board = true where sort_order >= 10 and not is_board;

-- ---------- who may do what ----------
create or replace function public.board_can_view()
returns boolean language sql stable security definer set search_path = public as $$
  select public.can_see_members_area() and public.is_board_member()
$$;
create or replace function public.board_can_agenda()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (public.can_see_members_area() and public.has_role('president'))
$$;
create or replace function public.board_can_secretary()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (public.can_see_members_area()
         and (public.has_role('secretary') or public.has_role('vice_president')))
$$;
create or replace function public.board_can_reports()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (public.can_see_members_area() and public.has_role('treasurer'))
$$;

-- ---------- documents ----------
create table if not exists public.board_agendas (
  id           uuid primary key default gen_random_uuid(),
  meeting_date date not null unique check (meeting_date between date '2000-01-01' and date '2200-12-31'),
  body         text not null default '' check (length(body) <= 10000),
  file_path    text check (file_path like 'agendas/%'),
  file_name    text check (length(file_name) <= 200),
  size_bytes   bigint,
  status       text not null default 'draft' check (status in ('draft', 'published')),
  created_by   uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  check (length(btrim(body)) > 0 or file_path is not null)
);

create table if not exists public.board_minutes (
  id               uuid primary key default gen_random_uuid(),
  meeting_date     date not null unique check (meeting_date between date '2000-01-01' and date '2200-12-31'),
  title            text not null check (length(btrim(title)) between 1 and 150),
  body             text not null default '' check (length(body) <= 40000),
  file_path        text check (file_path like 'minutes/%'),
  file_name        text check (length(file_name) <= 200),
  size_bytes       bigint,
  status           text not null default 'draft' check (status in ('draft', 'published')),
  approved_on      date,
  approved_by_name text,
  created_by       uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  check (length(btrim(body)) > 0 or file_path is not null),
  check (approved_on is null or status = 'published')
);

create table if not exists public.board_reports (
  id               uuid primary key default gen_random_uuid(),
  report_date      date not null check (report_date between date '2000-01-01' and date '2200-12-31'),
  title            text not null check (length(btrim(title)) between 1 and 150),
  file_path        text not null check (file_path like 'reports/%'),
  file_name        text not null check (length(file_name) <= 200),
  size_bytes       bigint,
  status           text not null default 'draft' check (status in ('draft', 'published')),
  approved_on      date,
  approved_by_name text,
  created_by       uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  check (approved_on is null or status = 'published')
);

-- From the website, approval can only be set through board_set_approval() below,
-- and any change to the document takes it away. (Restore and that function run as
-- the database owner, so they are not affected.)
create or replace function public.board_approval_guard()
returns trigger language plpgsql set search_path = public as $$
declare
  skip text[] := array['approved_on', 'approved_by_name', 'updated_at', 'created_at', 'created_by'];
begin
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'INSERT' then
      new.approved_on := null; new.approved_by_name := null;
    elsif (to_jsonb(new) - skip) is distinct from (to_jsonb(old) - skip) then
      new.approved_on := null; new.approved_by_name := null;
    else
      new.approved_on := old.approved_on; new.approved_by_name := old.approved_by_name;
    end if;
  end if;
  return new;
end $$;

drop trigger if exists board_minutes_guard on public.board_minutes;
create trigger board_minutes_guard before insert or update on public.board_minutes
  for each row execute function public.board_approval_guard();
drop trigger if exists board_reports_guard on public.board_reports;
create trigger board_reports_guard before insert or update on public.board_reports
  for each row execute function public.board_approval_guard();

drop trigger if exists board_agendas_updated on public.board_agendas;
create trigger board_agendas_updated before update on public.board_agendas
  for each row execute function public.set_updated_at();
drop trigger if exists board_minutes_updated on public.board_minutes;
create trigger board_minutes_updated before update on public.board_minutes
  for each row execute function public.set_updated_at();
drop trigger if exists board_reports_updated on public.board_reports;
create trigger board_reports_updated before update on public.board_reports
  for each row execute function public.set_updated_at();

-- p_date null removes the approval.
create or replace function public.board_set_approval(p_kind text, p_id uuid, p_date date)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text; n int;
begin
  if not public.board_can_secretary() then
    raise exception 'Only the Secretary or Vice President can mark this approved.';
  end if;
  if p_kind not in ('minutes', 'reports') then raise exception 'Unknown kind of document.'; end if;
  if p_date > public.guild_today() then raise exception 'The approval date cannot be in the future.'; end if;
  if p_date is not null then
    select btrim(m.first_name || ' ' || m.last_name) into v_name from public.members m where m.id = public.current_member_id();
  end if;
  execute format('update public.%I set approved_on = $1, approved_by_name = $2 where id = $3 and status = ''published''',
                 'board_' || p_kind) using p_date, v_name, p_id;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Only a published document can be marked approved.'; end if;
end $$;

-- ---------- row rules for the documents ----------
do $$
declare r record;
begin
  for r in select * from (values ('board_agendas', 'board_can_agenda'),
                                 ('board_minutes', 'board_can_secretary'),
                                 ('board_reports', 'board_can_reports')) v(t, f) loop
    execute format('alter table public.%I enable row level security', r.t);
    execute format('revoke all on public.%I from anon, authenticated', r.t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', r.t);
    execute format('drop policy if exists %I on public.%I', r.t || '_read', r.t);
    execute format('create policy %I on public.%I for select to authenticated using (public.%I() or (status = ''published'' and public.board_can_view()))', r.t || '_read', r.t, r.f);
    execute format('drop policy if exists %I on public.%I', r.t || '_add', r.t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.%I())', r.t || '_add', r.t, r.f);
    execute format('drop policy if exists %I on public.%I', r.t || '_change', r.t);
    execute format('create policy %I on public.%I for update to authenticated using (public.%I()) with check (public.%I())', r.t || '_change', r.t, r.f, r.f);
    execute format('drop policy if exists %I on public.%I', r.t || '_remove', r.t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.%I())', r.t || '_remove', r.t, r.f);
  end loop;
end $$;

-- ---------- files (private bucket) ----------
create or replace function public.board_file_editor(p_path text)
returns boolean language sql stable security definer set search_path = public as $$
  select case split_part(p_path, '/', 1)
    when 'agendas' then public.board_can_agenda()
    when 'minutes' then public.board_can_secretary()
    when 'reports' then public.board_can_reports()
    else false end
$$;
create or replace function public.board_file_visible(p_path text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.board_file_editor(p_path) or (public.board_can_view() and (
       exists (select 1 from public.board_agendas where file_path = p_path and status = 'published')
    or exists (select 1 from public.board_minutes where file_path = p_path and status = 'published')
    or exists (select 1 from public.board_reports where file_path = p_path and status = 'published')))
$$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('board-files', 'board-files', false, 20971520, array[
  'application/pdf', 'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'text/csv'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists board_files_read on storage.objects;
create policy board_files_read on storage.objects for select to authenticated
  using (bucket_id = 'board-files' and public.board_file_visible(name));
drop policy if exists board_files_add on storage.objects;
create policy board_files_add on storage.objects for insert to authenticated
  with check (bucket_id = 'board-files' and public.board_file_editor(name));
-- A file is never written over from the website (that would change a document
-- without removing its approval). Only a Superuser restoring a backup does that.
drop policy if exists board_files_change on storage.objects;
create policy board_files_change on storage.objects for update to authenticated
  using (bucket_id = 'board-files' and public.is_superuser())
  with check (bucket_id = 'board-files' and public.is_superuser());
drop policy if exists board_files_remove on storage.objects;
create policy board_files_remove on storage.objects for delete to authenticated
  using (bucket_id = 'board-files' and public.board_file_editor(name));

-- ---------- attendance, guests, quorum ----------
create table if not exists public.board_attendance (
  id           uuid primary key default gen_random_uuid(),
  meeting_date date not null check (meeting_date between date '2000-01-01' and date '2200-12-31'),
  member_id    uuid references public.members (id) on delete set null,
  member_name  text not null default '',
  role_label   text not null default '',
  marked_by    uuid references public.members (id) on delete set null,
  marked_at    timestamptz not null default now(),
  unique (meeting_date, member_id)
);
create table if not exists public.board_guests (
  id           uuid primary key default gen_random_uuid(),
  meeting_date date not null check (meeting_date between date '2000-01-01' and date '2200-12-31'),
  name         text not null check (length(btrim(name)) between 1 and 160),
  added_by     uuid default public.current_member_id() references public.members (id) on delete set null,
  added_at     timestamptz not null default now()
);
create index if not exists board_guests_date on public.board_guests (meeting_date);
create table if not exists public.board_quorum (
  meeting_date date primary key check (meeting_date between date '2000-01-01' and date '2200-12-31'),
  needed       int not null check (needed between 1 and 200),
  updated_at   timestamptz not null default now()
);
drop trigger if exists board_quorum_updated on public.board_quorum;
create trigger board_quorum_updated before update on public.board_quorum
  for each row execute function public.set_updated_at();

-- The database fills in the name and Board roles as they were at that meeting.
create or replace function public.board_attendance_stamp()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  select btrim(m.first_name || ' ' || m.last_name),
         (select string_agg(r.label, ', ' order by r.sort_order) from public.member_roles mr
            join public.roles r on r.role_key = mr.role_key and r.is_board where mr.member_id = m.id)
    into new.member_name, new.role_label
    from public.members m where m.id = new.member_id;
  if new.member_name is null or new.role_label is null then raise exception 'That person does not hold a Board role.'; end if;
  new.marked_by := public.current_member_id();
  new.marked_at := now();
  return new;
end $$;
drop trigger if exists board_attendance_stamp on public.board_attendance;
create trigger board_attendance_stamp before insert on public.board_attendance
  for each row execute function public.board_attendance_stamp();

-- Who is on the Board now: one row per person and role.
create or replace function public.board_roster()
returns table (member_id uuid, first_name text, last_name text, role_label text, sort_order int)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.board_can_secretary() then raise exception 'Only the Secretary or Vice President can take attendance.'; end if;
  return query
    select m.id, m.first_name, m.last_name, r.label, r.sort_order
      from public.member_roles mr
      join public.roles r on r.role_key = mr.role_key and r.is_board
      join public.members m on m.id = mr.member_id
     order by r.sort_order, m.last_name, m.first_name;
end $$;

alter table public.board_attendance enable row level security;
alter table public.board_guests     enable row level security;
alter table public.board_quorum     enable row level security;
revoke all on public.board_attendance, public.board_guests, public.board_quorum from anon, authenticated;
grant select, insert, delete on public.board_attendance to authenticated;
grant select, insert, delete on public.board_guests     to authenticated;
grant select, insert, update on public.board_quorum     to authenticated;
drop policy if exists board_attendance_all on public.board_attendance;
create policy board_attendance_all on public.board_attendance for all to authenticated
  using (public.board_can_secretary()) with check (public.board_can_secretary());
drop policy if exists board_guests_all on public.board_guests;
create policy board_guests_all on public.board_guests for all to authenticated
  using (public.board_can_secretary()) with check (public.board_can_secretary());
drop policy if exists board_quorum_all on public.board_quorum;
create policy board_quorum_all on public.board_quorum for all to authenticated
  using (public.board_can_secretary()) with check (public.board_can_secretary());

revoke all on function public.board_can_view(), public.board_can_agenda(), public.board_can_secretary(),
  public.board_can_reports(), public.board_file_editor(text), public.board_file_visible(text),
  public.board_set_approval(text, uuid, date), public.board_roster() from public, anon;
grant execute on function public.board_can_view(), public.board_can_agenda(), public.board_can_secretary(),
  public.board_can_reports(), public.board_file_editor(text), public.board_file_visible(text),
  public.board_set_approval(text, uuid, date), public.board_roster() to authenticated;

-- ---------- Reset the Site (the two functions from 74, plus the Board tables and files) ----------
-- ---------- preview counts ----------
create or replace function public.reset_site_counts(p_keep jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_admins boolean := coalesce((p_keep->>'admins')::boolean, true);
  t text;
  out jsonb := '{}'::jsonb;
begin
  if not public.is_superuser() then raise exception 'Only the Superuser can do this.'; end if;
  out := out || jsonb_build_object('members', (
    select count(*) from public.members m
     where not exists (select 1 from public.member_roles r where r.member_id = m.id
                        and (r.role_key = 'superuser' or (v_admins and r.role_key = 'administrator')))));
  foreach t in array array['membership_requests','workshop_registrations','whats_new','last_seen','notices','special_notices',
      'member_emails','sunshine_notes','comfort_kit_claims','quilts_needing_work','comfort_log_in','comfort_log_out',
      'comfort_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors',
      'board_attendance','board_guests','board_quorum','board_agendas','board_minutes','board_reports',
      'board_todos','program_months','program_month_costs','program_costs','nonmember_fees','workshop_materials','newsletters','charities',
      'bees','guild_history_entries','comfort_patterns','news_items','retreats','events','guild_contact','site_appearance',
      'conversations','message_blocks','member_messaging',
      'bom_years','bom_months','bom_files'] loop
    out := out || jsonb_build_object(t, public._count_rows(t));
  end loop;
  return jsonb_build_object('counts', out,
    'mode', (select site_mode from public.site_config where id),
    'last_reset_at', (select last_reset_at from public.site_config where id));
end $$;

-- ---------- the reset ----------
-- p_keep: {"settings":true,"dues":true,"admins":true,"content":true}; a missing key counts as true.
create or replace function public.reset_site(p_keep jsonb, p_phrase text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_settings boolean := coalesce((p_keep->>'settings')::boolean, true);
  v_dues     boolean := coalesce((p_keep->>'dues')::boolean, true);
  v_admins   boolean := coalesce((p_keep->>'admins')::boolean, true);
  v_content  boolean := coalesce((p_keep->>'content')::boolean, true);
  v_me       uuid := public.current_member_id();
  v_ids      uuid[];
  v_users    uuid[];
  v_removed  bigint;
  t          text;
  counts     jsonb := '{}'::jsonb;
  buckets    text[] := array['special-notices'];
  n          bigint;
  content_tables text[] := array['workshop_materials','program_month_costs','program_costs','program_months',
      'nonmember_fees','newsletters','charities','bees','guild_history_entries','comfort_patterns','news_items','retreats','events','board_todos',
      'bom_files','bom_months','bom_years','bom_settings',
      'board_agendas','board_minutes','board_reports'];
  existing   text[] := '{}';
begin
  if not public.is_superuser() then
    raise exception 'Only the Superuser can reset the site.';
  end if;
  if (select site_mode from public.site_config where id) <> 'testing' then
    raise exception 'The site is live. It cannot be reset.';
  end if;
  if p_phrase is distinct from 'RESET' then
    raise exception 'Type RESET in capital letters to confirm.';
  end if;
  if not exists (select 1 from public.site_log
                  where action = 'backup exported' and actor_member_id = v_me and at > now() - interval '30 minutes') then
    raise exception 'Download a backup first (it must be made within the last 30 minutes).';
  end if;

  -- people to remove: everyone except Superusers (and Administrators if kept)
  select coalesce(array_agg(m.id), '{}'), coalesce(array_agg(m.auth_user_id) filter (where m.auth_user_id is not null), '{}')
    into v_ids, v_users
    from public.members m
   where not exists (select 1 from public.member_roles r where r.member_id = m.id
                      and (r.role_key = 'superuser' or (v_admins and r.role_key = 'administrator')));

  -- test activity (always cleared)
  foreach t in array array['membership_requests','workshop_registrations','whats_new','last_seen','notices','special_notices',
      'member_emails','sunshine_notes','comfort_kit_claims','quilts_needing_work','comfort_log_in','comfort_log_out',
      'comfort_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors','board_attendance','board_guests','board_quorum','signin_link_requests',
      'conversations','message_blocks','member_messaging'] loop
    if to_regclass('public.' || quote_ident(t)) is not null then
      execute format('delete from public.%I where true', t);
      get diagnostics n = row_count;
      counts := counts || jsonb_build_object(t, n);
    end if;
  end loop;

  delete from public.members where id = any(v_ids);
  get diagnostics v_removed = row_count;
  counts := counts || jsonb_build_object('members', v_removed);
  delete from auth.users where id = any(v_users);

  -- pages and files the chairs prepared
  if not v_content then
    foreach t in array content_tables loop
      if to_regclass('public.' || quote_ident(t)) is not null then
        counts := counts || jsonb_build_object(t, public._count_rows(t));
        existing := existing || t;
      end if;
    end loop;
    if array_length(existing, 1) is not null then
      execute 'truncate table ' || (select string_agg(format('public.%I', e), ', ') from unnest(existing) e) || ' cascade';
    end if;
    buckets := buckets || array['program-photos','workshop-materials','comfort-patterns','newsletters','bees','block-of-the-month','board-files'];
  end if;

  -- settings and appearance
  if not v_settings then
    delete from public.guild_contact where true;
    delete from public.site_appearance where true;
    buckets := buckets || array['site-appearance'];
  end if;
  if not v_dues then
    update public.site_config set
      renew_dues_regular = 25.00, renew_dues_junior = 15.00, renew_dues_exempt = 0,
      join_dues_regular  = 25.00, join_dues_junior  = 15.00, join_dues_exempt  = 0,
      renewals_open = false
    where id;
  end if;

  update public.site_config set last_reset_at = now() where id;
  insert into public.site_log (actor_member_id, action, details)
  values (v_me, 'site reset', jsonb_build_object('keep', jsonb_build_object('settings', v_settings, 'dues', v_dues,
          'admins', v_admins, 'content', v_content), 'counts', counts));
  return jsonb_build_object('counts', counts, 'buckets', to_jsonb(buckets),
                            'kept', jsonb_build_object('settings', v_settings, 'dues', v_dues, 'admins', v_admins, 'content', v_content));
end $$;

revoke all on function public.reset_site_counts(jsonb) from public, anon;
revoke all on function public.reset_site(jsonb, text) from public, anon;
grant execute on function public.reset_site_counts(jsonb) to authenticated;
grant execute on function public.reset_site(jsonb, text) to authenticated;

commit;
