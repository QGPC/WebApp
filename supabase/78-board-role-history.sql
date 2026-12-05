-- =====================================================================
-- 78-board-role-history.sql  (run once in the Supabase SQL editor, after 77)
-- Board role history by calendar year.
--   * Nothing is recorded for a year until an Administrator or the Superuser
--     confirms that year's role holders. After that, a new assignment is added
--     to the year by itself. Removing a role does not remove history.
--   * Past years are typed in or imported (Administrators and the Superuser).
--   * Seen by the Board (and Administrators, Superuser). Entries for the
--     Superuser and Administrator roles are seen only by the President, Vice
--     President, Administrators and the Superuser.
--   * President candidates: current or grace members with Board service in two
--     or more different years (any Board role, including committee chairs).
--   * A member who has role history cannot be deleted.
--   * Reset the Site always clears confirmed years; typed and imported past
--     entries follow "The pages and files the chairs prepared".
-- Safe to run twice. If 36 or any earlier reset script is ever run again, run this after it.
--
-- WHAT THIS ADDS (for the backup list): tables role_history, role_year_confirmations.
-- =====================================================================

begin;

create table if not exists public.role_history (
  id          uuid primary key default gen_random_uuid(),
  year        int  not null check (year between 1950 and 2200),
  role_key    text references public.roles (role_key),     -- empty for a past role the site no longer has
  role_label  text not null check (length(btrim(role_label)) between 1 and 80),
  member_id   uuid references public.members (id) on delete set null,
  first_name  text not null check (length(first_name) <= 80),
  last_name   text not null check (length(last_name) <= 80),
  email       text check (length(email) <= 200),            -- only used to link the entry to a member record
  note        text not null default '' check (length(note) <= 300),
  source      text not null check (source in ('confirmed', 'assigned', 'entered', 'imported')),
  added_by    uuid default public.current_member_id() references public.members (id) on delete set null,
  added_at    timestamptz not null default now()
);
create unique index if not exists role_history_one on public.role_history
  (year, (coalesce(role_key, lower(role_label))), member_id) where member_id is not null;
create index if not exists role_history_member on public.role_history (member_id);

create table if not exists public.role_year_confirmations (
  year           int primary key check (year between 2000 and 2200),
  confirmed_by   uuid references public.members (id) on delete set null,
  confirmed_name text not null default '',
  confirmed_at   timestamptz not null default now()
);

-- ---------- who may see ----------
create or replace function public.role_history_can_view()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or public.board_can_view()
$$;
create or replace function public.role_history_can_view_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (public.can_see_members_area()
         and (public.has_role('president') or public.has_role('vice_president')))
$$;

alter table public.role_history enable row level security;
alter table public.role_year_confirmations enable row level security;
revoke all on public.role_history, public.role_year_confirmations from anon, authenticated;
-- the email column is deliberately left out; all changes go through the functions below
grant select (id, year, role_key, role_label, member_id, first_name, last_name, note, source, added_at)
  on public.role_history to authenticated;
grant select on public.role_year_confirmations to authenticated;
drop policy if exists role_history_select on public.role_history;
create policy role_history_select on public.role_history for select to authenticated
  using (public.role_history_can_view()
         and (coalesce(role_key, '') not in ('superuser', 'administrator') or public.role_history_can_view_admin()));
drop policy if exists ryc_select on public.role_year_confirmations;
create policy ryc_select on public.role_year_confirmations for select to authenticated
  using (public.role_history_can_view());

-- ---------- yearly confirmation ----------
create or replace function public.role_year_status()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_year int := extract(year from public.guild_today())::int;
  c public.role_year_confirmations;
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can see this.'; end if;
  select * into c from public.role_year_confirmations where year = v_year;
  return jsonb_build_object('year', v_year, 'confirmed', c.year is not null,
                            'confirmed_name', c.confirmed_name, 'confirmed_at', c.confirmed_at);
end $$;

-- Every role and who holds it now (a vacant role has an empty member).
create or replace function public.role_confirm_list()
returns table (role_key text, role_label text, sort_order int, member_id uuid, first_name text,
               last_name text, status text, unchanged boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can confirm the roles.'; end if;
  return query
    select r.role_key, r.label, r.sort_order, m.id, m.first_name, m.last_name,
           case when m.id is null then null else public.membership_status(m.paid_through_year, public.guild_today()) end,
           exists (select 1 from public.role_history h
                    where h.member_id = m.id and h.role_key = r.role_key
                      and h.year = extract(year from public.guild_today())::int - 1)
      from public.roles r
      left join public.member_roles mr on mr.role_key = r.role_key
      left join public.members m on m.id = mr.member_id
     order by r.sort_order, m.last_name, m.first_name;
end $$;

-- p_holders is the number of role holders the person saw; if it changed meanwhile, nothing is recorded.
create or replace function public.role_confirm_year(p_year int, p_holders int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := public.current_member_id();
  v_n  int;
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can confirm the roles.'; end if;
  if p_year is distinct from extract(year from public.guild_today())::int then
    raise exception 'Only the current year can be confirmed. Reload the page.';
  end if;
  if (select count(*) from public.member_roles) is distinct from p_holders::bigint then
    raise exception 'The role assignments changed while you were looking. Reload the page and check the list again.';
  end if;
  insert into public.role_year_confirmations (year, confirmed_by, confirmed_name)
  select p_year, v_me, btrim(first_name || ' ' || last_name) from public.members where id = v_me
  on conflict (year) do nothing;
  if not found then raise exception 'The % roles have already been confirmed.', p_year; end if;

  insert into public.role_history (year, role_key, role_label, member_id, first_name, last_name, email, source)
  select p_year, r.role_key, r.label, m.id, m.first_name, m.last_name, lower(m.email), 'confirmed'
    from public.member_roles mr
    join public.roles r on r.role_key = mr.role_key
    join public.members m on m.id = mr.member_id
  on conflict do nothing;
  get diagnostics v_n = row_count;

  insert into public.site_log (actor_member_id, action, details)
  values (v_me, 'board roles confirmed', jsonb_build_object('year', p_year, 'entries', v_n));
  return jsonb_build_object('year', p_year, 'entries', v_n);
end $$;

-- After a year is confirmed, a new assignment joins that year's history.
create or replace function public.member_roles_history()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_year int := extract(year from public.guild_today())::int;
begin
  if exists (select 1 from public.role_year_confirmations where year = v_year) then
    insert into public.role_history (year, role_key, role_label, member_id, first_name, last_name, email, source)
    select v_year, r.role_key, r.label, m.id, m.first_name, m.last_name, lower(m.email), 'assigned'
      from public.roles r, public.members m
     where r.role_key = new.role_key and m.id = new.member_id
    on conflict do nothing;
  end if;
  return new;
end $$;
drop trigger if exists member_roles_history on public.member_roles;
create trigger member_roles_history after insert on public.member_roles
  for each row execute function public.member_roles_history();

-- ---------- a member with history cannot be deleted ----------
create or replace function public.members_keep_role_history()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.role_history where member_id = old.id) then
    raise exception 'This member has board role history, so the record cannot be deleted. If it is a mistake or a duplicate, ask an Administrator to move or remove the history first (Board Role History > People). Otherwise leave the record to become inactive.';
  end if;
  return old;
end $$;
drop trigger if exists members_keep_role_history on public.members;
create trigger members_keep_role_history before delete on public.members
  for each row execute function public.members_keep_role_history();

-- ---------- linking entries to member records ----------
-- Attach the given entries to a member (or to nobody), dropping any that would double one the member already has.
create or replace function public._role_history_relink(p_ids uuid[], p_to uuid)
returns int language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if p_to is not null then
    delete from public.role_history h
     where h.id = any (p_ids)
       and exists (select 1 from public.role_history k
                    where k.member_id = p_to and k.id <> h.id and k.year = h.year
                      and coalesce(k.role_key, lower(k.role_label)) = coalesce(h.role_key, lower(h.role_label)));
    delete from public.role_history h
     where h.id = any (p_ids)
       and exists (select 1 from public.role_history k
                    where k.id = any (p_ids) and k.id < h.id and k.year = h.year
                      and coalesce(k.role_key, lower(k.role_label)) = coalesce(h.role_key, lower(h.role_label)));
    update public.role_history h
       set member_id = m.id, first_name = m.first_name, last_name = m.last_name, email = lower(m.email)
      from public.members m
     where m.id = p_to and h.id = any (p_ids);
  else
    update public.role_history set member_id = null, email = null where id = any (p_ids);
  end if;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public._role_history_relink(uuid[], uuid) from public, anon, authenticated;

-- A member added later (or whose email is corrected) picks up entries imported with that email.
create or replace function public.members_link_role_history()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_ids uuid[];
begin
  select array_agg(id) into v_ids from public.role_history
   where member_id is null and email = lower(btrim(new.email));
  if v_ids is not null then perform public._role_history_relink(v_ids, new.id); end if;
  return new;
end $$;
drop trigger if exists members_link_role_history on public.members;
create trigger members_link_role_history after insert or update of email on public.members
  for each row execute function public.members_link_role_history();

-- Move a person's entries: from a member record (p_from) or from an unlinked name,
-- to another member record, or (p_to empty) unlink them from the member.
create or replace function public.role_history_move(p_from uuid, p_first text, p_last text, p_to uuid)
returns int language plpgsql security definer set search_path = public as $$
declare v_ids uuid[]; v_admin boolean; v_n int;
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can change role history.'; end if;
  if p_to is not null and not exists (select 1 from public.members where id = p_to) then
    raise exception 'That member was not found.';
  end if;
  if p_from is not distinct from p_to then raise exception 'Choose a different member record.'; end if;
  select array_agg(id), bool_or(coalesce(role_key, '') in ('superuser', 'administrator')) into v_ids, v_admin
    from public.role_history
   where case when p_from is not null then member_id = p_from
              else member_id is null and lower(first_name) = lower(p_first) and lower(last_name) = lower(p_last) end;
  if v_ids is null then raise exception 'There are no entries to move.'; end if;
  if v_admin and not public.is_superuser() then
    raise exception 'Only the Superuser can move Superuser or Administrator history.';
  end if;
  v_n := public._role_history_relink(v_ids, p_to);
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'role history moved', jsonb_build_object('from', p_from, 'to', p_to,
          'name', btrim(coalesce(p_first, '') || ' ' || coalesce(p_last, '')), 'entries', v_n));
  return v_n;
end $$;

create or replace function public.role_history_delete(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare h public.role_history;
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can change role history.'; end if;
  select * into h from public.role_history where id = p_id;
  if not found then raise exception 'That entry was not found.'; end if;
  if coalesce(h.role_key, '') in ('superuser', 'administrator') and not public.is_superuser() then
    raise exception 'Only the Superuser can change Superuser or Administrator history.';
  end if;
  delete from public.role_history where id = p_id;
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'role history entry deleted', jsonb_build_object('year', h.year,
          'role', h.role_label, 'name', btrim(h.first_name || ' ' || h.last_name)));
end $$;

create or replace function public.role_history_set_note(p_id uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can change role history.'; end if;
  update public.role_history set note = left(btrim(coalesce(p_note, '')), 300)
   where id = p_id and (coalesce(role_key, '') not in ('superuser', 'administrator') or public.is_superuser());
  if not found then raise exception 'That entry cannot be changed.'; end if;
end $$;

-- ---------- typing in and importing past years ----------
create or replace function public._role_norm(p text)
returns text language sql immutable as $$
  select regexp_replace(replace(lower(coalesce(p, '')), '&', 'and'), '[^a-z0-9]', '', 'g')
$$;

-- p_rows: [{"year":2020,"role":"Treasurer","first_name":"","last_name":"","email":"","member_id":"","note":""}]
-- "role" may be a role key or its name. p_keep_other: keep a role name the site does not know.
-- p_save false = only report what would happen.
create or replace function public.role_history_add(p_rows jsonb, p_source text, p_keep_other boolean, p_save boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r jsonb; i int := 0; v_year int; v_cur int := extract(year from public.guild_today())::int;
  v_text text; v_key text; v_label text; v_first text; v_last text; v_email text; v_mid uuid;
  v_how text; v_why text; v_state text; v_note text; v_given text;
  v_seen text[] := '{}'; v_sig text;
  out jsonb := '[]'::jsonb; v_added int := 0; v_dup int := 0; v_bad int := 0;
begin
  if not public.is_admin() then raise exception 'Only the Superuser or an Administrator can add role history.'; end if;
  if p_source not in ('entered', 'imported') then raise exception 'Unknown kind of entry.'; end if;
  if jsonb_typeof(p_rows) <> 'array' then raise exception 'There is nothing to add.'; end if;
  if jsonb_array_length(p_rows) > 3000 then raise exception 'Add at most 3000 rows at a time.'; end if;

  for r in select value from jsonb_array_elements(p_rows) loop
    i := i + 1; v_why := null; v_key := null; v_label := null; v_mid := null; v_how := 'name only';
    v_year  := case when btrim(coalesce(r->>'year', '')) ~ '^[0-9]{4}$' then btrim(r->>'year')::int end;
    v_text  := btrim(coalesce(r->>'role', ''));
    v_first := left(btrim(coalesce(r->>'first_name', '')), 80);
    v_last  := left(btrim(coalesce(r->>'last_name', '')), 80);
    v_email := nullif(left(lower(btrim(coalesce(r->>'email', ''))), 200), '');
    v_note  := left(btrim(coalesce(r->>'note', '')), 300);
    v_given := nullif(r->>'member_id', '');

    select x.role_key, x.label into v_key, v_label from public.roles x
     where x.role_key = lower(v_text)
        or public._role_norm(x.label) = public._role_norm(v_text)
        or public._role_norm(regexp_replace(x.label, '\s*\(.*\)', '')) = public._role_norm(v_text)
        or x.role_key = case public._role_norm(v_text)
             when 'vp' then 'vice_president' when 'blockofthemonthchair' then 'bom_chair'
             when 'bomchair' then 'bom_chair' when 'bomcoordinator' then 'bom_chair'
             when 'workshopchair' then 'workshop_chair' when 'retreatchair' then 'retreats_chair' end
     order by x.sort_order limit 1;

    if v_given is not null then
      select id, first_name, last_name, lower(email) into v_mid, v_first, v_last, v_email
        from public.members where id = v_given::uuid;
      if v_mid is null then v_why := 'That member was not found.'; else v_how := 'chosen'; end if;
    end if;

    if v_year is null then v_why := 'The year is not a four-digit year.';
    elsif v_year < 1950 or v_year > v_cur then v_why := 'The year must be between 1950 and ' || v_cur || '.';
    elsif v_year = v_cur and not exists (select 1 from public.role_year_confirmations where year = v_cur) then
      v_why := v_cur || ' has not been confirmed yet. Use "Confirm the board" for the current year.';
    elsif v_text = '' then v_why := 'The role is missing.';
    elsif v_key is null and not p_keep_other then v_why := 'The site has no role called "' || v_text || '".';
    elsif v_why is null and (v_first = '' or v_last = '') then v_why := 'First or last name is missing.';
    elsif v_key in ('superuser', 'administrator') and not public.is_superuser() then
      v_why := 'Only the Superuser can add Superuser or Administrator history.';
    end if;
    if v_why is null and v_key is null then v_label := left(v_text, 80); end if;

    if v_why is null and v_mid is null and coalesce((r->>'match')::boolean, true) then
      if v_email is not null then
        select id into v_mid from public.members where lower(email) = v_email;
        if v_mid is not null then v_how := 'matched by email'; end if;
      end if;
      if v_mid is null and (select count(*) from public.members
            where lower(first_name) = lower(v_first) and lower(last_name) = lower(v_last)) = 1 then
        select id into v_mid from public.members
         where lower(first_name) = lower(v_first) and lower(last_name) = lower(v_last)
           and (v_email is null or lower(email) = v_email);
        if v_mid is not null then v_how := 'matched by name'; end if;
      end if;
      if v_mid is not null then
        select first_name, last_name, lower(email) into v_first, v_last, v_email from public.members where id = v_mid;
      end if;
    end if;

    if v_why is not null then
      v_state := 'problem'; v_bad := v_bad + 1;
    else
      v_sig := v_year || '|' || coalesce(v_key, lower(v_label)) || '|' || lower(v_first) || '|' || lower(v_last);
      if v_sig = any (v_seen) or exists (select 1 from public.role_history h
            where h.year = v_year and coalesce(h.role_key, lower(h.role_label)) = coalesce(v_key, lower(v_label))
              and ((v_mid is not null and h.member_id = v_mid)
                   or (lower(h.first_name) = lower(v_first) and lower(h.last_name) = lower(v_last)))) then
        v_state := 'duplicate'; v_dup := v_dup + 1;
      else
        v_state := 'add'; v_added := v_added + 1;
        if p_save then
          insert into public.role_history (year, role_key, role_label, member_id, first_name, last_name, email, note, source)
          values (v_year, v_key, v_label, v_mid, v_first, v_last, v_email, v_note, p_source);
        end if;
      end if;
      v_seen := v_seen || v_sig;
    end if;

    out := out || jsonb_build_array(jsonb_build_object('row', i, 'state', v_state, 'why', v_why, 'year', v_year,
             'role', coalesce(v_label, v_text), 'known_role', v_key is not null,
             'name', btrim(v_first || ' ' || v_last), 'match', case when v_mid is null then 'name only' else v_how end));
  end loop;

  if p_save and v_added > 0 then
    insert into public.site_log (actor_member_id, action, details)
    values (public.current_member_id(), 'role history added', jsonb_build_object('source', p_source, 'entries', v_added));
  end if;
  return jsonb_build_object('added', v_added, 'duplicates', v_dup, 'problems', v_bad, 'saved', p_save, 'rows', out);
end $$;

-- ---------- President candidates ----------
create or replace function public.president_candidates()
returns table (member_id uuid, first_name text, last_name text, years int[], roles text, president_years int[])
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not public.role_history_can_view() then raise exception 'Only the Board can see President candidates.'; end if;
  return query
    select m.id, m.first_name, m.last_name,
           array_agg(distinct h.year order by h.year),
           string_agg(distinct h.role_label, ', ' order by h.role_label),
           coalesce(array_agg(distinct h.year order by h.year) filter (where h.role_key = 'president'), '{}'::int[])
      from public.role_history h
      join public.members m on m.id = h.member_id
     where coalesce(h.role_key, '') not in ('superuser', 'administrator')
       and public.membership_status(m.paid_through_year, public.guild_today()) in ('active', 'grace')
     group by m.id, m.first_name, m.last_name
    having count(distinct h.year) >= 2
     order by m.last_name, m.first_name;
end $$;

-- ---------- Import undo (from 36), now also keeping anyone with role history ----------
create or replace function public.undo_member_import(p_batch uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_total   int;
  v_removed int;
begin
  if not public.is_superuser() then
    raise exception 'Only the Superuser can undo an import.';
  end if;
  if not exists (select 1 from public.member_imports where id = p_batch) then
    raise exception 'That import was not found.';
  end if;
  if exists (select 1 from public.member_imports where id = p_batch and undone_at is not null) then
    raise exception 'That import was already undone.';
  end if;
  select count(*) into v_total from public.members where import_batch_id = p_batch;
  with gone as (
    delete from public.members m
     where m.import_batch_id = p_batch
       and m.auth_user_id is null
       and m.updated_at <= m.created_at + interval '1 minute'
       and not exists (select 1 from public.member_roles mr where mr.member_id = m.id)
       and not exists (select 1 from public.role_history h where h.member_id = m.id)
    returning 1)
  select count(*) into v_removed from gone;
  update public.member_imports set undone_at = now(), removed = v_removed where id = p_batch;
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'member import undone',
          jsonb_build_object('batch', p_batch, 'removed', v_removed, 'kept', v_total - v_removed));
  return jsonb_build_object('removed', v_removed, 'kept', v_total - v_removed);
end $$;

-- ---------- Reset the Site (the two functions from 76, plus role history) ----------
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
      'comfort_year_start','patriot_kit_claims','patriot_quilts_needing_work','patriot_log_in','patriot_log_out','patriot_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors',
      'board_attendance','board_guests','board_quorum','board_agendas','board_minutes','board_reports',
      'board_todos','program_months','program_month_costs','program_costs','nonmember_fees','workshop_materials','newsletters','charities',
      'bees','guild_history_entries','comfort_patterns','patriot_patterns','news_items','retreats','events','guild_contact','site_appearance',
      'conversations','message_blocks','member_messaging',
      'bom_years','bom_months','bom_files',
      'role_year_confirmations'] loop
    out := out || jsonb_build_object(t, public._count_rows(t));
  end loop;
  out := out || jsonb_build_object(
    'role_history', (select count(*) from public.role_history where source in ('confirmed', 'assigned')),
    'role_history_past', (select count(*) from public.role_history where source in ('entered', 'imported')));
  return jsonb_build_object('counts', out,
    'mode', (select site_mode from public.site_config where id),
    'last_reset_at', (select last_reset_at from public.site_config where id));
end $$;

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
      'nonmember_fees','newsletters','charities','bees','guild_history_entries','comfort_patterns','patriot_patterns','news_items','retreats','events','board_todos',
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
      'comfort_year_start','patriot_kit_claims','patriot_quilts_needing_work','patriot_log_in','patriot_log_out','patriot_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors','board_attendance','board_guests','board_quorum','signin_link_requests',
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
    buckets := buckets || array['program-photos','workshop-materials','comfort-patterns','patriot-patterns','newsletters','bees','block-of-the-month','board-files'];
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

revoke all on function public.undo_member_import(uuid) from public, anon;
grant execute on function public.undo_member_import(uuid) to authenticated;
revoke all on function public.reset_site_counts(jsonb) from public, anon;
revoke all on function public.reset_site(jsonb, text) from public, anon;
grant execute on function public.reset_site_counts(jsonb) to authenticated;
grant execute on function public.reset_site(jsonb, text) to authenticated;

-- ---------- who may call what ----------
revoke all on function
  public.role_history_can_view(), public.role_history_can_view_admin(), public.role_year_status(), public.role_confirm_list(),
  public.role_confirm_year(int, int), public.role_history_move(uuid, text, text, uuid), public.role_history_delete(uuid),
  public.role_history_set_note(uuid, text), public.role_history_add(jsonb, text, boolean, boolean), public.president_candidates()
  from public, anon;
grant execute on function
  public.role_history_can_view(), public.role_history_can_view_admin(), public.role_year_status(), public.role_confirm_list(),
  public.role_confirm_year(int, int), public.role_history_move(uuid, text, text, uuid), public.role_history_delete(uuid),
  public.role_history_set_note(uuid, text), public.role_history_add(jsonb, text, boolean, boolean), public.president_candidates()
  to authenticated;

commit;
