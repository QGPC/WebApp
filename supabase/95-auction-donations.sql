-- 95-auction-donations.sql  (run once in the Supabase SQL editor, after 94; safe to run twice)
--   * No new donations after the "due by" date.
--   * At most 10 donations per member for each auction (and a ceiling on their photo files).
--   * A donor can remove a photo, and sees who the Auction Chair is.
--   * Quilt Entry volunteers and the Auction Chair can change only this year's quilt photos
--     (Administrators keep all years, which Restore and Reset the Site need).
--   * Adds a "Quilt auction" section to the Privacy Notice, if the notice has text and no such section.
-- If 88 or 92 is ever run again, run 93 (after 92) and then this again.

begin;

drop function if exists public.auction_donate(uuid,text,text,text,numeric,numeric,text,text);

create or replace function public.auction_page()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare e public.auction_events%rowtype;
begin
  if not public.auction_page_visible() then return jsonb_build_object('visible', false); end if;
  select * into e from public.auction_events where year = public.auction_year();
  return jsonb_build_object('visible', true, 'year', e.year, 'open', e.page_open,
    'event_date', e.event_date, 'event_time', e.event_time, 'place', e.place, 'due_date', e.due_date,
    'how_donate', e.how_donate, 'how_works', e.how_works,
    'closed', coalesce(e.due_date < public.guild_today(), false),
    'chair', (select coalesce(jsonb_agg(btrim(m.first_name || ' ' || m.last_name) order by m.last_name), '[]'::jsonb)
                from public.member_roles mr join public.members m on m.id = mr.member_id where mr.role_key = 'auction_chair'),
    'mine', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'piecer_name', d.piecer_name,
                'quilter_name', d.quilter_name, 'width_in', d.width_in, 'height_in', d.height_in, 'sales_pitch', d.sales_pitch,
                'photo_path', d.photo_path, 'status', d.status, 'note', d.note, 'created_at', d.created_at,
                'quilt_number', q.quilt_number) order by d.created_at), '[]'::jsonb)
               from public.auction_donations d left join public.auction_quilts q on q.id = d.quilt_id
              where d.year = e.year and d.member_id = public.current_member_id()),
    'quilts', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'piecer_name', piecer_name,
                'quilter_name', quilter_name, 'photo_path', photo_path) order by quilt_number), '[]'::jsonb)
                 from public.auction_quilts where year = e.year));
end $$;

create or replace function public.auction_donate(p_id uuid, p_name text, p_piecer text, p_quilter text,
  p_width numeric, p_height numeric, p_pitch text, p_photo text,
  p_remove_photo boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  y int := public.auction_year();
  me uuid := public.current_member_id();
  v_id uuid;
begin
  if me is null or not public.auction_page_visible() then raise exception 'Quilt donations are not open.'; end if;
  if coalesce(btrim(p_name), '') = '' or coalesce(btrim(p_piecer), '') = '' or coalesce(btrim(p_quilter), '') = ''
     or not coalesce(p_width > 0, false) or not coalesce(p_height > 0, false) then
    raise exception 'Quilt name, piecer, quilter, width and height are required.';
  end if;
  if p_photo is not null and p_photo not like y || '/d-' || me || '-%' then raise exception 'That photo cannot be used.'; end if;
  if p_id is null then
    -- new donations only: one already sent can still be changed and sent again
    if exists (select 1 from public.auction_events where year = y and due_date < public.guild_today()) then
      raise exception 'Donations for this auction have closed.';
    end if;
    perform pg_advisory_xact_lock(hashtext('auction_donate ' || me));   -- one at a time, so the count holds
    if (select count(*) from public.auction_donations where year = y and member_id = me) >= 10 then
      raise exception 'You have reached the limit of 10 donated quilts for this auction.';
    end if;
    insert into public.auction_donations (year, member_id, name, piecer_name, quilter_name, width_in, height_in, sales_pitch, photo_path)
    values (y, me, btrim(p_name), btrim(p_piecer), btrim(p_quilter), p_width, p_height, nullif(btrim(coalesce(p_pitch, '')), ''), p_photo)
    returning id into v_id;
  else
    update public.auction_donations set name = btrim(p_name), piecer_name = btrim(p_piecer), quilter_name = btrim(p_quilter),
      width_in = p_width, height_in = p_height, sales_pitch = nullif(btrim(coalesce(p_pitch, '')), ''),
      photo_path = case when p_photo is not null then p_photo when p_remove_photo then null else photo_path end, status = 'waiting', note = null, updated_at = clock_timestamp()
    where id = p_id and member_id = me and year = y and status <> 'accepted'
    returning id into v_id;
    if v_id is null then raise exception 'This quilt can no longer be changed.'; end if;
  end if;
  return v_id;
end $$;

revoke all on function public.auction_donate(uuid,text,text,text,numeric,numeric,text,text,boolean) from public, anon;
grant execute on function public.auction_donate(uuid,text,text,text,numeric,numeric,text,text,boolean) to authenticated;

-- ---------- photos ----------
-- up to 20 files each: 10 donations, plus room to replace pictures
create or replace function public.auction_photo_room()
returns boolean language sql stable security definer set search_path = public as $$
  select (select count(*) from storage.objects where bucket_id = 'auction-photos'
           and name like public.auction_year() || '/d-' || public.current_member_id() || '-%') < 20
$$;
revoke all on function public.auction_photo_room() from public, anon;
grant execute on function public.auction_photo_room() to authenticated;

drop policy if exists auction_member_photo_insert on storage.objects;
create policy auction_member_photo_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'auction-photos' and public.auction_page_visible()
              and name like public.auction_year() || '/d-' || public.current_member_id() || '-%'
              and public.auction_photo_room());

drop policy if exists auction_photos_insert on storage.objects;
create policy auction_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt')
              and (public.is_admin() or name like public.auction_year() || '/%'));
drop policy if exists auction_photos_update on storage.objects;
create policy auction_photos_update on storage.objects for update to authenticated
  using (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt')
         and (public.is_admin() or name like public.auction_year() || '/%'))
  with check (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt')
              and (public.is_admin() or name like public.auction_year() || '/%'));
drop policy if exists auction_photos_delete on storage.objects;
create policy auction_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt')
         and (public.is_admin() or name like public.auction_year() || '/%'));

-- ---------- Privacy Notice ----------
update public.privacy_notice set body = rtrim(body, E' \r\n') || E'\n\n' ||
$pn$## Quilt auction

If you donate a quilt, we keep your name, the quilt's details and any photo. The Auction Chair, Quilt Entry volunteers and website administrators see who donated it. Once a quilt is accepted, members can see its name, photo, piecer and quilter.

If you bid, we keep your name and any address, phone number and email you give, the quilts you win, and how you paid (including any check number or note). These are seen by the Auction Chair, website administrators and the auction volunteers who need them.

These records are kept after the auction and are included in website backups.$pn$
where btrim(body) <> '' and body not ilike '%## Quilt auction%' and length(body) < 19000;

commit;

select case when body ilike '%## Quilt auction%' then 'Privacy Notice has the Quilt auction section.'
            else 'Privacy Notice was NOT changed (it is empty or too long). Add the section by hand.' end as privacy_notice
  from public.privacy_notice;
