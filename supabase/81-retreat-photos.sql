-- 81-retreat-photos.sql  (run once in the Supabase SQL editor, after 80)
-- Up to 4 photos on each retreat, added by the Retreats Chair (and Administrators, Superuser).
--   * retreats.photos : list of {path, alt}. Empty is allowed so that older backups still restore.
--   * bucket retreat-photos : private. Members see the photos; the retreat managers add and remove them.
--   * reset_site : also empties retreat-photos when chair content is cleared (otherwise as in 78).
-- Safe to run more than once. If 78 is ever run again, run this again after it.
--
-- WHAT THIS ADDS (backup list): column retreats.photos; file bucket retreat-photos.

begin;

alter table public.retreats add column if not exists photos jsonb default '[]'::jsonb;
alter table public.retreats drop constraint if exists retreats_photos_check;
alter table public.retreats add constraint retreats_photos_check check (
  case when photos is null then true
       when jsonb_typeof(photos) = 'array' then jsonb_array_length(photos) <= 4
       else false end);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('retreat-photos', 'retreat-photos', false, 2097152, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists retreat_photos_select on storage.objects;
create policy retreat_photos_select on storage.objects for select to authenticated
  using (bucket_id = 'retreat-photos' and (public.can_see_members_area() or public.can_manage_retreats()));
drop policy if exists retreat_photos_insert on storage.objects;
create policy retreat_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'retreat-photos' and public.can_manage_retreats());
drop policy if exists retreat_photos_update on storage.objects;
create policy retreat_photos_update on storage.objects for update to authenticated
  using (bucket_id = 'retreat-photos' and public.can_manage_retreats())
  with check (bucket_id = 'retreat-photos' and public.can_manage_retreats());
drop policy if exists retreat_photos_delete on storage.objects;
create policy retreat_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'retreat-photos' and public.can_manage_retreats());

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
    buckets := buckets || array['program-photos','workshop-materials','comfort-patterns','patriot-patterns','newsletters','bees','block-of-the-month','board-files','retreat-photos'];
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
