-- =====================================================================
-- 73-personal-todos.sql  (run once in the Supabase SQL editor, after 72)
-- Personal To-Do items: each Board member can keep their own items, by month.
--   Who: everyone who sees the Board To-Do List (Executive Board and committee
--     chair roles, Administrators, Superuser). Inactive members see nothing.
--   On the website only the owner can read, add, change, check off or delete
--     them. They are separate from the Board To-Do List.
--   Someone who no longer holds a role keeps their items, hidden until they
--     hold a role again.
--   Backups include them (so Superusers and Administrators who open a backup
--     file can read them). Reset the Site always clears them.
-- Safe to run twice. If 72 (or 63 to 67) is ever run again, run this after it.
--
-- WHAT THIS ADDS (for the backup list): tables personal_todos, personal_todo_done.
-- Backups pick up new tables by themselves.
-- =====================================================================

begin;

create table if not exists public.personal_todos (
  id          uuid primary key default gen_random_uuid(),
  member_id   uuid not null default public.current_member_id() references public.members (id) on delete cascade,
  month       smallint not null check (month between 1 and 12),
  title       text not null check (length(btrim(title)) between 1 and 150),
  details     text check (details is null or length(details) <= 600),
  first_year  int not null check (first_year between 2000 and 2200),
  last_year   int check (last_year between 2000 and 2200),   -- blank = repeats every year
  year_parity text check (year_parity is null or year_parity in ('even', 'odd')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  check (last_year is null or last_year >= first_year)
);
create index if not exists personal_todos_member on public.personal_todos (member_id);

drop trigger if exists personal_todos_updated on public.personal_todos;
create trigger personal_todos_updated before update on public.personal_todos
  for each row execute function public.set_updated_at();

-- One row = the owner finished that item for that year.
create table if not exists public.personal_todo_done (
  todo_id uuid not null references public.personal_todos (id) on delete cascade,
  year    int  not null check (year between 2000 and 2200),
  done_on date not null default public.guild_today(),
  primary key (todo_id, year)
);

-- The database fills in the date and refuses years or months that do not apply yet.
create or replace function public.personal_todo_done_stamp()
returns trigger language plpgsql as $$
declare t public.personal_todos;
begin
  if current_user in ('anon', 'authenticated') then
    select * into t from public.personal_todos where id = new.todo_id;
    if t.id is null or new.year < t.first_year or (t.last_year is not null and new.year > t.last_year)
       or (t.year_parity is not null and (new.year % 2 = 0) <> (t.year_parity = 'even')) then
      raise exception 'That item is not on your list for %.', new.year;
    end if;
    if make_date(new.year, t.month, 1) > public.guild_today() then
      raise exception 'That month has not started yet.';
    end if;
    new.done_on := public.guild_today();
  end if;
  return new;
end $$;
drop trigger if exists personal_todo_done_stamp on public.personal_todo_done;
create trigger personal_todo_done_stamp before insert on public.personal_todo_done
  for each row execute function public.personal_todo_done_stamp();

alter table public.personal_todos     enable row level security;
alter table public.personal_todo_done enable row level security;
revoke all on public.personal_todos, public.personal_todo_done from anon, authenticated;
grant select, insert, update, delete on public.personal_todos to authenticated;
grant select, insert, delete on public.personal_todo_done to authenticated;

-- Owner only, and only while the owner can see the Board To-Do List.
drop policy if exists pt_own on public.personal_todos;
create policy pt_own on public.personal_todos for all to authenticated
  using (member_id = public.current_member_id() and public.can_see_todos())
  with check (member_id = public.current_member_id() and public.can_see_todos());
drop policy if exists ptd_own on public.personal_todo_done;
create policy ptd_own on public.personal_todo_done for all to authenticated
  using (exists (select 1 from public.personal_todos t where t.id = todo_id))       -- the owner's rows only (policy above)
  with check (exists (select 1 from public.personal_todos t where t.id = todo_id));

-- ---------- Reset the Site (the two functions from 72, plus the personal to-do tables) ----------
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
      'comfort_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos',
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
      'comfort_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','signin_link_requests',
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
