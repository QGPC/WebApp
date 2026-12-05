-- =====================================================================
-- 79-role-history-message.sql  (run once in the Supabase SQL editor, after 78)
-- Wording only. Adding the current year as a past year before it is confirmed
-- now points to "Review and confirm <year>" on Assign Roles (the "Confirm the
-- board" button is gone). The rest of role_history_add is the same as in 78.
-- Safe to run twice. If 78 is ever run again, run this after it.
-- Adds no tables.
-- =====================================================================

begin;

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
      v_why := v_cur || ' has not been confirmed yet. Use "Review and confirm ' || v_cur || '" on Assign Roles first.';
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

commit;
