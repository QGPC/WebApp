-- 96-reset-setup-lists.sql  (run once in the Supabase SQL editor, after 95; safe to run twice)
-- Reset the Site has a new "keep" choice: welcome message, mission statement and setup lists.
-- Unticked, they go back to what a new site starts with. (The Privacy Notice is not touched.)
-- If 85 is ever run again, run this again after it.

begin;

create or replace function public.reset_site(p_keep jsonb, p_phrase text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_settings boolean := coalesce((p_keep->>'settings')::boolean, true);
  v_dues     boolean := coalesce((p_keep->>'dues')::boolean, true);
  v_admins   boolean := coalesce((p_keep->>'admins')::boolean, true);
  v_content  boolean := coalesce((p_keep->>'content')::boolean, true);
  v_basics   boolean := coalesce((p_keep->>'basics')::boolean, true);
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

  -- welcome message, mission statement and setup lists: back to what a new site starts with
  if not v_basics then
    update public.welcome_message set message = '' where id;
    update public.mission_statement set body = '' where id;
    update public.guild_history_settings set intro = '' where id;
    update public.program_settings set prog_day = null, prog_time = null, prog_place = null, prog_address = null,
      ws_day = null, ws_time = null, ws_place = null, ws_address = null, note = null where id = 1;
    update public.workshop_settings set max_subsidy_pct = 0, avg_attendance = null where id = 1;
    update public.comfort_settings set needs = '[]'::jsonb,
      intro = 'Our members make quilts for people who need comfort, and anyone is welcome to help.',
      drop_off = 'Bring finished quilts to any Guild meeting, or contact the Comfort Quilts Chair.' where id;
    update public.stars_settings set needs = '[]'::jsonb,
      intro = 'Stars and Stitches is one of our Guild''s outreach programs. Anyone is welcome to help.',
      drop_off = 'Bring finished quilts to any Guild meeting, or contact the Stars and Stitches Chair.' where id;
    delete from public.comfort_orgs where true;
    delete from public.stars_orgs where true;
    delete from public.stars_sizes where true;
    delete from public.comfort_sizes where true;
    insert into public.comfort_sizes (name, sort_order) values
      ('Baby / NICU', 1), ('Child', 2), ('Lap / wheelchair', 3), ('Teen / adult', 4);
    delete from public.interest_choices where true;
    insert into public.interest_choices (name, sort_order) values
      ('Piecing', 10), ('Applique', 20), ('Paper Piecing', 30), ('English Paper Piecing', 40),
      ('Modern Quilts', 50), ('Color Theory', 60), ('Hand Quilting', 70), ('Embroidery', 80);
    -- added calendars go (with any events on them); the four built-in ones are put back as they began
    delete from public.calendars where slug not in ('programs', 'workshops', 'guild', 'board');
    update public.calendars c set name = v.name, color = v.color, visibility = v.vis, sort_order = v.n,
        active = true, editor_role = null
      from (values ('programs', 'Monthly program', '#0157AE', 'public', 10), ('workshops', 'Workshop', '#2F6B5A', 'public', 20),
                   ('guild', 'Guild event', '#8A6F3B', 'public', 30), ('board', 'President''s Calendar', '#0F6E78', 'board', 40))
           as v(slug, name, color, vis, n)
     where c.slug = v.slug;
  end if;

  update public.site_config set last_reset_at = now() where id;
  insert into public.site_log (actor_member_id, action, details)
  values (v_me, 'site reset', jsonb_build_object('keep', jsonb_build_object('settings', v_settings, 'dues', v_dues,
          'admins', v_admins, 'content', v_content, 'basics', v_basics), 'counts', counts));
  return jsonb_build_object('counts', counts, 'buckets', to_jsonb(buckets),
                            'kept', jsonb_build_object('settings', v_settings, 'dues', v_dues, 'admins', v_admins, 'content', v_content, 'basics', v_basics));
end $$;

revoke all on function public.reset_site(jsonb, text) from public, anon;
grant execute on function public.reset_site(jsonb, text) to authenticated;

commit;
