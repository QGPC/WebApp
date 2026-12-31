-- =====================================================================
-- 118-beginners-class.sql  (run once in the Supabase SQL editor, after 117; safe to run twice)
-- Beginner's Piecing Class.
--   * New role "Beginner Class Coordinator" (not a Board role).
--   * Anyone can sign up (name, phone, email). The coordinator accepts.
--   * Class students are NOT website accounts. They have their own password, used only
--     by the class functions below, so they can never reach any member data.
--   * Past classes are kept for the Reference Library (names, teachers, dates, materials;
--     no phone numbers or email addresses).
--   * Reset the Site clears the class. Backups include it (not the sign-in sessions).
-- Also run/deploy: functions send-class-accepted, class-password-link, class-files.
-- =====================================================================

begin;

create extension if not exists pgcrypto with schema extensions;

insert into public.roles (role_key, label, sort_order, is_board)
values ('beginner_class_coordinator', 'Beginner Class Coordinator', 47, false)
on conflict (role_key) do update set label = excluded.label, sort_order = excluded.sort_order, is_board = false;

create or replace function public.can_manage_class()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or public.has_role('beginner_class_coordinator')
$$;

-- ---------- tables ----------
create table if not exists public.class_info (
  id            int primary key default 1 check (id = 1),
  description   text not null default '' check (length(description) <= 500),
  time_text     text not null default '' check (length(time_text) <= 100),
  location      text not null default '' check (length(location) <= 200),
  class_size    int  not null default 8 check (class_size between 1 and 500),
  waitlist_size int  not null default 4 check (waitlist_size between 0 and 500)
);
insert into public.class_info (id) values (1) on conflict (id) do nothing;

create table if not exists public.class_sessions (
  id       uuid primary key default gen_random_uuid(),
  class_on date not null unique,
  topic    text not null check (length(btrim(topic)) between 1 and 200)
);

create table if not exists public.class_students (
  id                uuid primary key default gen_random_uuid(),
  name              text not null check (length(btrim(name)) between 1 and 120),
  phone             text not null default '' check (length(phone) <= 40),
  email             text not null check (length(email) <= 200),
  status            text not null check (status in ('pending', 'accepted', 'waitlist')),
  member_id         uuid references public.members (id) on delete set null,
  ended_on          date,          -- set when the coordinator starts a new class
  access_until      date,          -- for ended classes: last class date + 30 days
  password_hash     text,
  link_hash         text,          -- one-time "set your password" link (only its fingerprint)
  link_expires      timestamptz,
  accepted_email_at timestamptz,
  email_error       text,
  created_at        timestamptz not null default now()
);
create unique index if not exists class_students_one_current
  on public.class_students (lower(email)) where ended_on is null;

create table if not exists public.class_materials (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null check (kind in ('Supplies', 'Pattern', 'Instructions', 'Photograph')),
  name       text not null check (length(btrim(name)) between 1 and 160),
  path       text not null,
  removed    boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.class_history (
  id         uuid primary key default gen_random_uuid(),
  starts_on  date not null,
  ends_on    date not null,
  teachers   text not null,
  names      text[] not null default '{}',
  sessions   jsonb not null default '[]'::jsonb,
  files      jsonb not null default '[]'::jsonb,
  time_text  text not null default '',
  location   text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.class_tokens (
  token_hash text primary key,
  student_id uuid not null references public.class_students (id) on delete cascade,
  expires_at timestamptz not null
);

create table if not exists public.class_rate_log (
  id       bigint generated always as identity primary key,
  at       timestamptz not null default now(),
  kind     text not null,
  ip       text,
  email_lc text not null
);
create index if not exists class_rate_log_at on public.class_rate_log (at);

-- ---------- who can read and write ----------
do $$
declare t text;
begin
  foreach t in array array['class_info','class_sessions','class_students','class_materials','class_history','class_tokens','class_rate_log'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

grant select on public.class_sessions to anon, authenticated;
grant insert, update, delete on public.class_sessions to authenticated;
grant select, update on public.class_info to authenticated;
grant select on public.class_students to authenticated;   -- password columns are left out below
revoke select on public.class_students from authenticated;
grant select (id, name, phone, email, status, member_id, ended_on, access_until, accepted_email_at, email_error, created_at)
  on public.class_students to authenticated;
grant select, insert on public.class_materials to authenticated;
grant select, delete on public.class_history to authenticated;

-- May the signed-in member open the class materials? (accepted, and within the access dates)
create or replace function public._class_open(p_status text, p_ended date, p_until date)
returns boolean language sql stable security definer set search_path = public as $$
  select p_status = 'accepted' and case
    when p_ended is not null then p_until >= public.guild_today()
    else coalesce((select max(class_on) + 30 from public.class_sessions) >= public.guild_today(), true) end
$$;

create or replace function public.class_member_open()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.class_students s
      join public.members m on m.id = public.current_member_id()
     where (s.member_id = m.id or lower(s.email) = lower(m.email))
       and public._class_open(s.status, s.ended_on, s.access_until))
$$;

drop policy if exists class_sessions_select on public.class_sessions;
create policy class_sessions_select on public.class_sessions for select to anon, authenticated using (true);
drop policy if exists class_sessions_write on public.class_sessions;
create policy class_sessions_write on public.class_sessions for all to authenticated
  using (public.can_manage_class()) with check (public.can_manage_class());

drop policy if exists class_info_select on public.class_info;
create policy class_info_select on public.class_info for select to authenticated using (public.can_manage_class());
drop policy if exists class_info_update on public.class_info;
create policy class_info_update on public.class_info for update to authenticated
  using (public.can_manage_class()) with check (public.can_manage_class());

drop policy if exists class_students_select on public.class_students;
create policy class_students_select on public.class_students for select to authenticated using (public.can_manage_class());

drop policy if exists class_materials_select on public.class_materials;
create policy class_materials_select on public.class_materials for select to authenticated
  using (public.can_manage_class() or (not removed and public.class_member_open()));
drop policy if exists class_materials_insert on public.class_materials;
create policy class_materials_insert on public.class_materials for insert to authenticated
  with check (public.can_manage_class());

drop policy if exists class_history_select on public.class_history;
create policy class_history_select on public.class_history for select to authenticated
  using (public.can_see_members_area() or public.can_manage_class());
drop policy if exists class_history_delete on public.class_history;
create policy class_history_delete on public.class_history for delete to authenticated using (public.is_admin());

-- ---------- helpers ----------
create or replace function public._class_over()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select max(class_on) from public.class_sessions) < public.guild_today(), false)
$$;

-- Room left: (class spots, waitlist spots). A sign-up waiting for approval holds a class spot.
create or replace function public._class_room(out spots int, out wspots int)
language sql stable security definer set search_path = public as $$
  select greatest(0, i.class_size - (select count(*) from public.class_students where ended_on is null and status in ('pending','accepted'))::int),
         greatest(0, i.waitlist_size - (select count(*) from public.class_students where ended_on is null and status = 'waitlist')::int)
    from public.class_info i where i.id = 1
$$;

create or replace function public._class_purge()
returns void language sql security definer set search_path = public as $$
  delete from public.class_students where ended_on is not null and access_until < public.guild_today();
  delete from public.class_tokens where expires_at < now();
  delete from public.class_rate_log where at < now() - interval '2 days';
$$;

create or replace function public._class_hash(p text)
returns text language sql immutable set search_path = public, extensions as $$
  select encode(digest(p, 'sha256'), 'hex')
$$;

-- ---------- what anyone may see ----------
create or replace function public.class_public()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'description', i.description, 'time_text', i.time_text, 'location', i.location,
    'state', case when public._class_over() then 'over'
                  when r.spots > 0 then 'open' when r.wspots > 0 then 'waitlist' else 'full' end)
    from public.class_info i, public._class_room() r where i.id = 1
$$;

create or replace function public.class_signup(p_name text, p_phone text, p_email text, p_website text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_name text := btrim(coalesce(p_name, '')); v_phone text := btrim(coalesce(p_phone, ''));
  v_email text := btrim(coalesce(p_email, '')); v_member uuid := public.current_member_id();
  v_ip text := public.request_ip(); v_spots int; v_wspots int; v_status text;
begin
  if v_name = '' or length(v_name) > 120 then raise exception 'Please type your name.'; end if;
  if v_phone = '' or length(v_phone) > 40 then raise exception 'Please type your phone number.'; end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 200 then raise exception 'Please type a valid email address.'; end if;

  perform 1 from public.class_info where id = 1 for update;     -- one sign-up at a time, so the limits hold
  if public._class_over() then raise exception 'This class has finished, so sign-up is closed.'; end if;
  select spots, wspots into v_spots, v_wspots from public._class_room();
  if v_spots = 0 and v_wspots = 0 then raise exception 'The class and waitlist are full.'; end if;
  v_status := case when v_spots > 0 then 'pending' else 'waitlist' end;

  if v_member is null then
    if btrim(coalesce(p_website, '')) <> '' then return jsonb_build_object('status', v_status); end if;   -- honeypot
    delete from public.class_rate_log where at < now() - interval '2 days';
    if (select count(*) from public.class_rate_log where kind = 'signup' and email_lc = lower(v_email) and at > now() - interval '1 hour') >= 5
       or (v_ip is not null and (select count(*) from public.class_rate_log where kind = 'signup' and ip = v_ip and at > now() - interval '1 hour') >= 10)
       or (select count(*) from public.class_rate_log where kind = 'signup' and at > now() - interval '1 hour') >= 60 then
      raise exception 'Too many sign-ups just now. Please wait a little while and try again.';
    end if;
    insert into public.class_rate_log (kind, ip, email_lc) values ('signup', v_ip, lower(v_email));
  end if;

  if exists (select 1 from public.class_students where ended_on is null
              and (lower(email) = lower(v_email) or (v_member is not null and member_id = v_member))) then
    if v_member is not null then raise exception 'You are already signed up for this class.'; end if;
    return jsonb_build_object('status', v_status);   -- same answer, so this cannot be used to find out who signed up
  end if;

  insert into public.class_students (name, phone, email, status, member_id)
  values (v_name, v_phone, v_email, v_status, v_member);
  return jsonb_build_object('status', v_status);
end $$;

-- ---------- signed-in members ----------
create or replace function public.class_me()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_email text; v_me uuid := public.current_member_id(); v_status text; v_open boolean := public.class_member_open();
begin
  if v_me is null then return jsonb_build_object('status', null, 'open', false, 'manager', false); end if;
  select email into v_email from public.members where id = v_me;
  select status into v_status from public.class_students
   where ended_on is null and (member_id = v_me or lower(email) = lower(v_email)) order by created_at desc limit 1;
  return jsonb_build_object('status', v_status, 'open', v_open, 'manager', public.can_manage_class());
end $$;

-- ---------- class students (not website accounts) ----------
create or replace function public.class_set_password(p_token text, p_password text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid; v_email text;
begin
  if length(coalesce(p_password, '')) < 8 or length(p_password) > 72 then
    raise exception 'Choose a password of 8 to 72 characters.';
  end if;
  select id, email into v_id, v_email from public.class_students
   where link_hash = public._class_hash(coalesce(p_token, '')) and link_expires > now() for update;
  if v_id is null then return jsonb_build_object('ok', false); end if;
  update public.class_students set password_hash = crypt(p_password, gen_salt('bf', 10)), link_hash = null, link_expires = null
   where id = v_id;
  delete from public.class_tokens where student_id in (select id from public.class_students where lower(email) = lower(v_email));
  return jsonb_build_object('ok', true, 'email', v_email);
end $$;

create or replace function public.class_student_signin(p_email text, p_password text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_email text := lower(btrim(coalesce(p_email, ''))); v_ip text := public.request_ip();
        v_id uuid; v_token text;
begin
  perform public._class_purge();
  if (select count(*) from public.class_rate_log where kind = 'badpw' and email_lc = v_email and at > now() - interval '15 minutes') >= 5
     or (v_ip is not null and (select count(*) from public.class_rate_log where kind = 'badpw' and ip = v_ip and at > now() - interval '15 minutes') >= 20) then
    return jsonb_build_object('ok', false, 'wait', true);
  end if;
  select s.id into v_id from public.class_students s
   where lower(s.email) = v_email and s.password_hash is not null
     and public._class_open(s.status, s.ended_on, s.access_until)
     and s.password_hash = crypt(coalesce(p_password, ''), s.password_hash)
   order by s.ended_on nulls first limit 1;
  if v_id is null then
    insert into public.class_rate_log (kind, ip, email_lc) values ('badpw', v_ip, v_email);
    return jsonb_build_object('ok', false);     -- returned, not raised, so the attempt is counted
  end if;
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into public.class_tokens (token_hash, student_id, expires_at)
  values (public._class_hash(v_token), v_id, now() + interval '30 days');
  return jsonb_build_object('ok', true, 'token', v_token);
end $$;

create or replace function public._class_token_student(p_token text)
returns uuid language sql stable security definer set search_path = public as $$
  select s.id from public.class_tokens t join public.class_students s on s.id = t.student_id
   where t.token_hash = public._class_hash(coalesce(p_token, '')) and t.expires_at > now()
     and public._class_open(s.status, s.ended_on, s.access_until)
$$;

create or replace function public.class_student(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_id uuid := public._class_token_student(p_token); v_name text;
begin
  if v_id is null then return jsonb_build_object('ok', false); end if;
  select name into v_name from public.class_students where id = v_id;
  return jsonb_build_object('ok', true, 'name', v_name, 'materials',
    coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'name', m.name, 'path', m.path) order by m.created_at)
                from public.class_materials m where not m.removed), '[]'::jsonb));
end $$;

create or replace function public.class_student_signout(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from public.class_tokens where token_hash = public._class_hash(coalesce(p_token, ''))
$$;

-- ---------- coordinator ----------
create or replace function public.class_add_person(p_name text, p_phone text, p_email text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_spots int; v_wspots int; v_status text; v_id uuid; v_email text := btrim(coalesce(p_email, ''));
begin
  if not public.can_manage_class() then raise exception 'Only the Beginner Class Coordinator can do that.'; end if;
  if btrim(coalesce(p_name, '')) = '' or btrim(coalesce(p_phone, '')) = '' or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Please fill in the name, phone number and email address.';
  end if;
  perform 1 from public.class_info where id = 1 for update;
  if public._class_over() then raise exception 'This class has finished.'; end if;
  select spots, wspots into v_spots, v_wspots from public._class_room();
  if v_spots = 0 and v_wspots = 0 then raise exception 'The class and waitlist are full.'; end if;
  v_status := case when v_spots > 0 then 'accepted' else 'waitlist' end;
  begin
    insert into public.class_students (name, phone, email, status)
    values (btrim(p_name), btrim(p_phone), v_email, v_status) returning id into v_id;
  exception when unique_violation then
    raise exception 'That email address is already on this class.';
  end;
  return jsonb_build_object('id', v_id, 'status', v_status);
end $$;

create or replace function public.class_set_status(p_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
declare v_old text; v_spots int; v_wspots int;
begin
  if not public.can_manage_class() then raise exception 'Only the Beginner Class Coordinator can do that.'; end if;
  if p_status not in ('accepted', 'waitlist') then raise exception 'Choose Accept or Waitlist.'; end if;
  perform 1 from public.class_info where id = 1 for update;
  select status into v_old from public.class_students where id = p_id and ended_on is null;
  if v_old is null then raise exception 'That sign-up was not found.'; end if;
  if v_old = p_status then return; end if;
  select spots, wspots into v_spots, v_wspots from public._class_room();
  if p_status = 'accepted' and v_old = 'waitlist' and v_spots = 0 then raise exception 'The class is full.'; end if;
  if p_status = 'waitlist' and v_wspots = 0 then raise exception 'The waitlist is full.'; end if;
  update public.class_students set status = p_status, accepted_email_at = null, email_error = null where id = p_id;
  if p_status = 'waitlist' then delete from public.class_tokens where student_id = p_id; end if;
end $$;

create or replace function public.class_remove(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.can_manage_class() then raise exception 'Only the Beginner Class Coordinator can do that.'; end if;
  delete from public.class_students where id = p_id;     -- sign-ins go with it, so access ends at once
end $$;

-- Takes a file off the class. Returns the storage path to delete, or null when a past class still uses it.
create or replace function public.class_remove_material(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare v_path text;
begin
  if not public.can_manage_class() then raise exception 'Only the Beginner Class Coordinator can do that.'; end if;
  select path into v_path from public.class_materials where id = p_id;
  if v_path is null then return null; end if;
  if exists (select 1 from public.class_history h, jsonb_array_elements(h.files) f where f->>'path' = v_path) then
    update public.class_materials set removed = true where id = p_id;
    return null;
  end if;
  delete from public.class_materials where id = p_id;
  return v_path;
end $$;

create or replace function public.class_start_new(p_teachers text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_first date; v_last date; v_id uuid; i public.class_info%rowtype;
begin
  if not public.can_manage_class() then raise exception 'Only the Beginner Class Coordinator can do that.'; end if;
  if btrim(coalesce(p_teachers, '')) = '' or length(p_teachers) > 300 then raise exception 'Please enter the teacher or teachers.'; end if;
  select * into i from public.class_info where id = 1 for update;
  select min(class_on), max(class_on) into v_first, v_last from public.class_sessions;
  if v_first is null then raise exception 'There are no class dates, so there is no class to save yet.'; end if;
  insert into public.class_history (starts_on, ends_on, teachers, names, sessions, files, time_text, location)
  values (v_first, v_last, btrim(p_teachers),
    coalesce((select array_agg(name order by name) from public.class_students where ended_on is null and status = 'accepted'), '{}'),
    (select jsonb_agg(jsonb_build_object('on', class_on, 'topic', topic) order by class_on) from public.class_sessions),
    coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'name', name, 'path', path) order by created_at)
                from public.class_materials where not removed), '[]'::jsonb),
    i.time_text, i.location)
  returning id into v_id;
  delete from public.class_students where ended_on is null and status <> 'accepted';
  -- Accepted students keep their access for 30 days after the last class date. Their phone number is dropped now.
  update public.class_students set ended_on = public.guild_today(),
         access_until = least(v_last, public.guild_today()) + 30, phone = '', link_hash = case when password_hash is null then link_hash end
   where ended_on is null;
  delete from public.class_sessions where true;
  perform public._class_purge();
  return v_id;
end $$;

-- Only what the website needs may be called.
revoke all on function public._class_open(text, date, date), public._class_over(), public._class_room(), public._class_purge(),
  public._class_hash(text), public._class_token_student(text) from public, anon, authenticated;
revoke all on function public.class_me(), public.class_add_person(text, text, text), public.class_set_status(uuid, text),
  public.class_remove(uuid), public.class_remove_material(uuid), public.class_start_new(text) from public, anon;
grant execute on function public.class_me(), public.class_add_person(text, text, text), public.class_set_status(uuid, text),
  public.class_remove(uuid), public.class_remove_material(uuid), public.class_start_new(text) to authenticated;
grant execute on function public.can_manage_class(), public.class_member_open(), public.class_public(), public.class_signup(text, text, text, text),
  public.class_set_password(text, text), public.class_student_signin(text, text), public.class_student(text),
  public.class_student_signout(text) to anon, authenticated;

-- ---------- files ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('class-materials', 'class-materials', false, 20971520, array['application/pdf', 'image/jpeg', 'image/png'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.class_file_open(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.can_manage_class()
      or (public.class_member_open() and exists (select 1 from public.class_materials m where m.path = p_name and not m.removed))
      or (public.can_see_members_area() and exists (select 1 from public.class_history h, jsonb_array_elements(h.files) f where f->>'path' = p_name))
$$;
grant execute on function public.class_file_open(text) to anon, authenticated;

drop policy if exists class_files_select on storage.objects;
create policy class_files_select on storage.objects for select to authenticated
  using (bucket_id = 'class-materials' and public.class_file_open(name));
drop policy if exists class_files_insert on storage.objects;
create policy class_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'class-materials' and public.can_manage_class());
drop policy if exists class_files_update on storage.objects;
create policy class_files_update on storage.objects for update to authenticated
  using (bucket_id = 'class-materials' and public.can_manage_class());
drop policy if exists class_files_delete on storage.objects;
create policy class_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'class-materials' and public.can_manage_class());

-- ---------- the site calendar (class dates are merged in by the website) ----------
insert into public.calendars (slug, name, color, visibility, kind, sort_order)
values ('beginners-class', 'Beginner''s Class', '#9A3412', 'public', 'derived', 25)
on conflict (slug) do nothing;

-- ---------- backup: leave out the sign-in sessions and attempt counts ----------
create or replace function public._backup_tables()
returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(tablename::text order by tablename), '{}')
    from pg_tables
   where schemaname = 'public'
     and tablename not in ('signin_link_requests', 'restore_staging', 'backup_log', 'backup_reminders',
                           'conversations', 'conversation_members', 'messages', 'message_reports',
                           'message_blocks', 'member_messaging', 'class_tokens', 'class_rate_log')
$$;
revoke all on function public._backup_tables() from public, anon, authenticated;

-- ---------- Reset the Site ----------
create or replace function public.class_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  delete from public.class_students where true;
  delete from public.class_sessions where true;
  delete from public.class_materials where true;
  delete from public.class_history where true;
  delete from public.class_rate_log where true;
  update public.class_info set description = '', time_text = '', location = '', class_size = 8, waitlist_size = 4 where id = 1;
  return new;
end $$;
drop trigger if exists class_after_site_reset on public.site_log;
create trigger class_after_site_reset after insert on public.site_log
  for each row when (new.action = 'site reset') execute function public.class_after_site_reset();

commit;
