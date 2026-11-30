-- =====================================================================
-- 72-board-todo-role-checks.sql  (run once in the Supabase SQL editor, after 71)
-- Board To-Do List: each assigned role checks off its own part.
--   One check from any holder covers a shared role. A person who holds two
--   assigned roles covers both with one check.
--   A task is complete when every assigned role is checked, and then stays
--   complete even if people or roles change.
--   The President, Vice President, Administrators and Superuser can check a
--   role off for someone else (their name is shown). A vacant role waits for them.
--   Tasks already checked off stay complete.
--   Reset the Site clears the new check marks too.
-- Safe to run twice. If 63, 64, 65, 66 or 67 is ever run again, run this after it.
--
-- WHAT THIS ADDS (for the backup list): table board_todo_checks.
-- Backups pick up new tables by themselves.
-- =====================================================================

begin;

-- One row = one assigned role has done its part of a task for one year.
create table if not exists public.board_todo_checks (
  todo_id      uuid not null references public.board_todos (id) on delete cascade,
  year         int  not null check (year between 2000 and 2200),
  role_key     text not null,
  checked_by   uuid references public.members (id) on delete set null,
  checked_name text not null default '',   -- kept even if the member is later removed
  checked_on   date not null default public.guild_today(),
  primary key (todo_id, year, role_key)
);
alter table public.board_todo_checks enable row level security;
revoke all on public.board_todo_checks from anon, authenticated;
grant select on public.board_todo_checks to authenticated;   -- changes go through the functions below
drop policy if exists btc_select on public.board_todo_checks;
create policy btc_select on public.board_todo_checks for select to authenticated using (public.can_see_todos());

-- board_todo_done now means "the whole task is complete" and only the database writes it.
revoke insert, update, delete on public.board_todo_done from authenticated;
drop policy if exists btd_insert on public.board_todo_done;
drop policy if exists btd_delete on public.board_todo_done;

-- The roles that must check a task, with the "All" groups spelled out.
create or replace function public._board_todo_roles(p_todo uuid)
returns setof text language sql stable security definer set search_path = public as $$
  select r.role_key from public.board_todos t join public.roles r
      on r.role_key = any (t.roles)
      or ('all' = any (t.roles) and r.sort_order >= 10)
      or ('all_exec' = any (t.roles) and r.sort_order between 10 and 29)
   where t.id = p_todo
$$;

-- Marks the task complete once no assigned role is left unchecked.
create or replace function public._board_todo_settle(p_todo uuid, p_year int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public._board_todo_roles(p_todo))
     and not exists (select 1 from public._board_todo_roles(p_todo) q(role_key)
                      where not exists (select 1 from public.board_todo_checks c
                                         where c.todo_id = p_todo and c.year = p_year and c.role_key = q.role_key)) then
    insert into public.board_todo_done (todo_id, year, completed_by, completed_name, completed_on)
    select p_todo, p_year, c.checked_by, c.checked_name, c.checked_on
      from public.board_todo_checks c
     where c.todo_id = p_todo and c.year = p_year
     order by c.checked_on desc limit 1
    on conflict (todo_id, year) do nothing;
  end if;
end $$;

-- May the signed-in person check or uncheck this role?
create or replace function public._board_todo_may(p_role text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.can_manage_todos() or (public.can_see_members_area() and exists (
    select 1 from public.member_roles mr
     where mr.member_id = public.current_member_id() and mr.role_key = p_role)), false)
$$;

create or replace function public.check_board_todo(p_todo uuid, p_year int, p_role text)
returns void language plpgsql security definer set search_path = public as $$
declare
  t      public.board_todos;
  v_me   uuid := public.current_member_id();
  v_name text;
begin
  if not public._board_todo_may(p_role) then
    raise exception 'Only that role, the President or Vice President can check this.';
  end if;
  select * into t from public.board_todos where id = p_todo;
  if t.id is null or p_year < t.first_year or (t.last_year is not null and p_year > t.last_year)
     or (t.year_parity is not null and (p_year % 2 = 0) <> (t.year_parity = 'even')) then
    raise exception 'That task is not on the list for %.', p_year;
  end if;
  if make_date(p_year, t.month, 1) > public.guild_today() then
    raise exception 'That month has not started yet.';
  end if;
  if not exists (select 1 from public._board_todo_roles(p_todo) q(role_key) where q.role_key = p_role) then
    raise exception 'That role is not assigned to this task.';
  end if;
  -- one at a time per task and year, so two last checks cannot miss each other
  perform pg_advisory_xact_lock(hashtext(p_todo::text || p_year::text));
  if exists (select 1 from public.board_todo_done where todo_id = p_todo and year = p_year) then return; end if;

  select btrim(m.first_name || ' ' || m.last_name) into v_name from public.members m where m.id = v_me;
  -- someone checking their own role covers every assigned role they hold
  insert into public.board_todo_checks (todo_id, year, role_key, checked_by, checked_name)
  select p_todo, p_year, q.role_key, v_me, coalesce(v_name, '')
    from public._board_todo_roles(p_todo) q(role_key)
   where q.role_key = p_role
      or (exists (select 1 from public.member_roles a where a.member_id = v_me and a.role_key = p_role)
          and exists (select 1 from public.member_roles b where b.member_id = v_me and b.role_key = q.role_key))
  on conflict (todo_id, year, role_key) do nothing;
  perform public._board_todo_settle(p_todo, p_year);
end $$;

create or replace function public.uncheck_board_todo(p_todo uuid, p_year int, p_role text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := public.current_member_id();
  c    public.board_todo_checks;
begin
  if not public._board_todo_may(p_role) then
    raise exception 'Only that role, the President or Vice President can change this.';
  end if;
  perform pg_advisory_xact_lock(hashtext(p_todo::text || p_year::text));
  delete from public.board_todo_checks
   where todo_id = p_todo and year = p_year and role_key = p_role returning * into c;
  if c.todo_id is null then return; end if;
  -- undo the other roles that were covered by the same person's one check
  if exists (select 1 from public.member_roles a where a.member_id = v_me and a.role_key = p_role) then
    delete from public.board_todo_checks x
     where x.todo_id = p_todo and x.year = p_year and x.checked_by = c.checked_by
       and exists (select 1 from public.member_roles b where b.member_id = v_me and b.role_key = x.role_key);
  end if;
  delete from public.board_todo_done where todo_id = p_todo and year = p_year;
end $$;

-- Start a completed task over (used for tasks completed before this change).
create or replace function public.reopen_board_todo(p_todo uuid, p_year int)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce(public.can_manage_todos(), false) then
    raise exception 'Only the President, Vice President or an Administrator can do this.';
  end if;
  delete from public.board_todo_checks where todo_id = p_todo and year = p_year;
  delete from public.board_todo_done where todo_id = p_todo and year = p_year;
end $$;

-- If the assigned roles are changed, a task may now have every role checked.
create or replace function public.board_todos_resettle()
returns trigger language plpgsql security definer set search_path = public as $$
declare y int;
begin
  for y in select distinct year from public.board_todo_checks where todo_id = new.id loop
    perform public._board_todo_settle(new.id, y);
  end loop;
  return null;
end $$;
drop trigger if exists board_todos_resettle on public.board_todos;
create trigger board_todos_resettle after update of roles on public.board_todos
  for each row execute function public.board_todos_resettle();

revoke all on function public._board_todo_roles(uuid) from public, anon, authenticated;
revoke all on function public._board_todo_settle(uuid, int) from public, anon, authenticated;
revoke all on function public._board_todo_may(text) from public, anon, authenticated;
revoke all on function public.check_board_todo(uuid, int, text) from public, anon;
revoke all on function public.uncheck_board_todo(uuid, int, text) from public, anon;
revoke all on function public.reopen_board_todo(uuid, int) from public, anon;
grant execute on function public.check_board_todo(uuid, int, text) to authenticated;
grant execute on function public.uncheck_board_todo(uuid, int, text) to authenticated;
grant execute on function public.reopen_board_todo(uuid, int) to authenticated;

-- ---------- Reset the Site (the two functions from 67, plus board_todo_checks) ----------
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
      'comfort_year_start','member_imports','board_todo_done','board_todo_checks',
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
      'bom_files','bom_months','bom_years','bom_settings'];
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
      'comfort_year_start','member_imports','board_todo_done','board_todo_checks','signin_link_requests',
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
    buckets := buckets || array['program-photos','workshop-materials','comfort-patterns','newsletters','bees','block-of-the-month'];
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
