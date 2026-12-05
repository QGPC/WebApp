-- 85-retreat-registrations.sql  (run once in the Supabase SQL editor, after 81; safe to run twice)
-- Members register for a retreat on the site; the Retreats Chair keeps the list.
--   * retreat_registrations : one row per member per retreat (name, email, phone, note).
--   * retreat_register()    : a member registers themselves (until the first day of the retreat);
--                             the Retreats Chair, Administrators and Superuser can add any current member at any time.
--   * A member sees only their own registrations. The Chair, Administrators and Superuser see, change and delete all.
--   * Deleting a retreat deletes its registrations.
--   * reset_site : registrations are test activity and are always cleared (otherwise as in 81).
-- If 78 or 81 is ever run again, run this again after it.
--
-- WHAT THIS ADDS (backup list): table retreat_registrations.

begin;

create table if not exists public.retreat_registrations (
  id            uuid primary key default gen_random_uuid(),
  retreat_id    uuid not null references public.retreats (id) on delete cascade,
  member_id     uuid references public.members (id) on delete set null,
  name          text not null check (length(btrim(name)) between 1 and 160),
  email         text not null check (length(email) <= 200 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  phone         text check (length(phone) <= 30),
  note          text check (length(note) <= 500),
  added_by      uuid references public.members (id) on delete set null,
  registered_at timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (retreat_id, member_id)
);

create or replace function public.retreat_registrations_stamp()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.name  := btrim(new.name);
  new.email := lower(btrim(new.email));
  new.phone := nullif(btrim(coalesce(new.phone, '')), '');
  new.note  := nullif(btrim(coalesce(new.note, '')), '');
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists retreat_registrations_stamp on public.retreat_registrations;
create trigger retreat_registrations_stamp before insert or update on public.retreat_registrations
  for each row execute function public.retreat_registrations_stamp();

alter table public.retreat_registrations enable row level security;
revoke all on public.retreat_registrations from anon, authenticated;
-- no insert here: rows are added only through retreat_register()
grant select, delete on public.retreat_registrations to authenticated;
grant update (name, email, phone, note) on public.retreat_registrations to authenticated;

drop policy if exists rr_select on public.retreat_registrations;
create policy rr_select on public.retreat_registrations for select to authenticated
  using (public.can_manage_retreats() or (member_id = public.current_member_id() and public.can_see_members_area()));
drop policy if exists rr_update on public.retreat_registrations;
create policy rr_update on public.retreat_registrations for update to authenticated
  using (public.can_manage_retreats()) with check (public.can_manage_retreats());
drop policy if exists rr_delete on public.retreat_registrations;
create policy rr_delete on public.retreat_registrations for delete to authenticated
  using (public.can_manage_retreats());

create or replace function public.retreat_register(
  p_retreat uuid,
  p_member uuid default null,      -- null = the person signed in
  p_email text default null,       -- blank = the email on the member record
  p_phone text default null,
  p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_me    uuid := public.current_member_id();
  v_who   uuid := coalesce(p_member, public.current_member_id());
  v_chair boolean := coalesce(public.can_manage_retreats(), false);
  mem     public.members%rowtype;
  r       public.retreats%rowtype;
  v_email text;
  v_id    uuid;
begin
  if v_me is null then raise exception 'not allowed'; end if;
  if v_who <> v_me and not v_chair then raise exception 'not allowed'; end if;
  if not v_chair and not coalesce(public.can_see_members_area(), false) then raise exception 'not allowed'; end if;

  select * into r from public.retreats where id = p_retreat;
  if not found then raise exception 'That retreat is no longer listed.'; end if;
  if not v_chair and (now() at time zone 'America/Chicago')::date > r.starts_on then
    raise exception 'Registration for this retreat is closed.';
  end if;

  select * into mem from public.members where id = v_who;
  if not found then raise exception 'Please choose a member.'; end if;
  if v_who <> v_me and public.membership_status(mem.paid_through_year) not in ('active', 'grace') then
    raise exception 'That person is not a current member.';
  end if;

  v_email := coalesce(nullif(btrim(coalesce(p_email, '')), ''), mem.email);
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'Please type a valid email address.';
  end if;

  begin
    insert into public.retreat_registrations (retreat_id, member_id, name, email, phone, note, added_by)
    values (p_retreat, v_who, btrim(mem.first_name || ' ' || mem.last_name), v_email,
            case when p_phone is null then mem.cell_phone else p_phone end, p_note, v_me)
    returning id into v_id;
  exception when unique_violation then
    raise exception 'That member is already registered for this retreat.';
  end;
  return v_id;
end $$;
revoke all on function public.retreat_register(uuid, uuid, text, text, text) from public, anon;
grant execute on function public.retreat_register(uuid, uuid, text, text, text) to authenticated;

-- The Chair's "choose a member" list: current members, with the details a registration needs.
create or replace function public.retreat_member_choices()
returns table (id uuid, name text, email text, phone text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(public.can_manage_retreats(), false) then raise exception 'not allowed'; end if;
  return query
    select m.id, btrim(m.last_name || ', ' || m.first_name), m.email, m.cell_phone
      from public.members m
     where public.membership_status(m.paid_through_year) in ('active', 'grace')
     order by lower(m.last_name), lower(m.first_name);
end $$;
revoke all on function public.retreat_member_choices() from public, anon;
grant execute on function public.retreat_member_choices() to authenticated;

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
      'nonmember_fees','newsletters','charities','bees','guild_history_entries','comfort_patterns','stars_patterns','news_items','retreats','events','board_todos',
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
      'comfort_year_start','stars_kit_claims','stars_quilts_needing_work','stars_log_in','stars_log_out','stars_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors','retreat_registrations','board_attendance','board_guests','board_quorum','signin_link_requests',
      'conversations','message_blocks','member_messaging'] loop
    if to_regclass('public.' || quote_ident(t)) is not null then
      execute format('delete from public.%I where true', t);
      get diagnostics n = row_count;
      counts := counts || jsonb_build_object(t, n);
    end if;
  end loop;

  -- board role history: confirmed years are test activity; typed and imported past years
  -- are content (kept entries lose the link to a removed member, and link again by email)
  delete from public.role_year_confirmations where true;
  get diagnostics n = row_count;
  counts := counts || jsonb_build_object('role_year_confirmations', n);
  delete from public.role_history where not v_content or source in ('confirmed', 'assigned');
  get diagnostics n = row_count;
  counts := counts || jsonb_build_object('role_history', n);
  update public.role_history set member_id = null where member_id = any(v_ids);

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
    buckets := buckets || array['program-photos','workshop-materials','comfort-patterns','stars-patterns','newsletters','bees','block-of-the-month','board-files','retreat-photos'];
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

commit;
