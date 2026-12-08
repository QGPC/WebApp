-- Run in the Supabase SQL editor, once, after 96. Run it BEFORE pushing the pages that go with it.
--   * Members' donations keep a phone number.
--   * Each auction quilt can have a donor name and phone, seen only by the Auction Chair,
--     Quilt Entry volunteers, Administrators and the Superuser (new table auction_quilt_donors).
--   * Visitors can read the date, place and "how the auction works" while the page is open.
--   * The Donated quilts gallery is removed, so members no longer read other people's quilt photos there.
--   * Updates the "Quilt auction" section of the Privacy Notice.
-- BACKUP LIST ADDITION: table auction_quilt_donors (backups pick it up by themselves).
-- Safe to run twice.

begin;

alter table public.auction_donations add column if not exists donor_phone text check (length(donor_phone) <= 40);

create table if not exists public.auction_quilt_donors (
  quilt_id    uuid primary key references public.auction_quilts (id) on delete cascade,
  donor_name  text not null check (length(btrim(donor_name)) between 1 and 160),
  donor_phone text check (length(donor_phone) <= 40)
);
alter table public.auction_quilt_donors enable row level security;
revoke all on public.auction_quilt_donors from anon, authenticated;
grant select, insert, update, delete on public.auction_quilt_donors to authenticated;
drop policy if exists p_all on public.auction_quilt_donors;
create policy p_all on public.auction_quilt_donors for all to authenticated
  using (exists (select 1 from public.auction_quilts q where q.id = quilt_id and public.auction_can(q.year, 'quilt')))
  with check (exists (select 1 from public.auction_quilts q where q.id = quilt_id and public.auction_can(q.year, 'quilt')));

-- when a member's donation is accepted, the donor goes with the quilt
create or replace function public.auction_donor_carry()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'accepted' and new.quilt_id is not null then
    insert into public.auction_quilt_donors (quilt_id, donor_name, donor_phone)
    select new.quilt_id, btrim(m.first_name || ' ' || m.last_name), new.donor_phone
      from public.members m where m.id = new.member_id
    on conflict (quilt_id) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists auction_donor_carry on public.auction_donations;
create trigger auction_donor_carry after update of status, quilt_id on public.auction_donations
  for each row execute function public.auction_donor_carry();

insert into public.auction_quilt_donors (quilt_id, donor_name, donor_phone)
select d.quilt_id, btrim(m.first_name || ' ' || m.last_name), coalesce(d.donor_phone, left(m.cell_phone, 40))
  from public.auction_donations d join public.members m on m.id = d.member_id
 where d.status = 'accepted' and d.quilt_id is not null
on conflict (quilt_id) do nothing;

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
                'photo_path', d.photo_path, 'status', d.status, 'note', d.note, 'donor_phone', d.donor_phone, 'created_at', d.created_at,
                'quilt_number', q.quilt_number) order by d.created_at), '[]'::jsonb)
               from public.auction_donations d left join public.auction_quilts q on q.id = d.quilt_id
              where d.year = e.year and d.member_id = public.current_member_id()),
    'me', (select jsonb_build_object('name', btrim(m.first_name || ' ' || m.last_name), 'phone', m.cell_phone)
             from public.members m where m.id = public.current_member_id()));
end $$;

drop function if exists public.auction_donate(uuid,text,text,text,numeric,numeric,text,text,boolean);
create or replace function public.auction_donate(p_id uuid, p_name text, p_piecer text, p_quilter text,
  p_width numeric, p_height numeric, p_pitch text, p_photo text,
  p_remove_photo boolean default false, p_phone text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  y int := public.auction_year();
  me uuid := public.current_member_id();
  v_id uuid;
begin
  if me is null or not public.auction_page_visible() then raise exception 'Quilt donations are not open.'; end if;
  if coalesce(btrim(p_name), '') = '' or coalesce(btrim(p_piecer), '') = '' or coalesce(btrim(p_quilter), '') = ''
     or not coalesce(p_width > 0, false) or not coalesce(p_height > 0, false) then
    raise exception 'Quilt name, maker, quilter, length and width are required.';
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
    insert into public.auction_donations (year, member_id, name, piecer_name, quilter_name, width_in, height_in, sales_pitch, photo_path, donor_phone)
    values (y, me, btrim(p_name), btrim(p_piecer), btrim(p_quilter), p_width, p_height, nullif(btrim(coalesce(p_pitch, '')), ''), p_photo, nullif(btrim(coalesce(p_phone, '')), ''))
    returning id into v_id;
  else
    update public.auction_donations set name = btrim(p_name), piecer_name = btrim(p_piecer), quilter_name = btrim(p_quilter),
      width_in = p_width, height_in = p_height, sales_pitch = nullif(btrim(coalesce(p_pitch, '')), ''),
      photo_path = case when p_photo is not null then p_photo when p_remove_photo then null else photo_path end, status = 'waiting', note = null,
      donor_phone = nullif(btrim(coalesce(p_phone, '')), ''), updated_at = clock_timestamp()
    where id = p_id and member_id = me and year = y and status <> 'accepted'
    returning id into v_id;
    if v_id is null then raise exception 'This quilt can no longer be changed.'; end if;
  end if;
  return v_id;
end $$;

revoke all on function public.auction_donate(uuid,text,text,text,numeric,numeric,text,text,boolean,text) from public, anon;
grant execute on function public.auction_donate(uuid,text,text,text,numeric,numeric,text,text,boolean,text) to authenticated;

drop function if exists public.auction_donation_list();
create function public.auction_donation_list()
returns table (id uuid, donor text, name text, piecer_name text, quilter_name text, width_in numeric, height_in numeric,
  sales_pitch text, photo_path text, created_at timestamptz, updated_at timestamptz, donor_phone text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_can(public.auction_year(), 'quilt') then raise exception 'not allowed'; end if;
  return query select d.id, btrim(m.first_name || ' ' || m.last_name), d.name, d.piecer_name, d.quilter_name, d.width_in,
      d.height_in, d.sales_pitch, d.photo_path, d.created_at, d.updated_at, d.donor_phone
    from public.auction_donations d join public.members m on m.id = d.member_id
    where d.year = public.auction_year() and d.status = 'waiting' order by d.created_at;
end $$;
revoke all on function public.auction_donation_list() from public, anon;
grant execute on function public.auction_donation_list() to authenticated;

-- ---------- visitors ----------
create or replace function public.auction_public()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_build_object('visible', true, 'year', e.year, 'event_date', e.event_date,
      'event_time', e.event_time, 'place', e.place, 'how_works', e.how_works)
    from public.auction_events e where e.year = public.auction_year() and e.page_open),
    jsonb_build_object('visible', false))
$$;
revoke all on function public.auction_public() from public;
grant execute on function public.auction_public() to anon, authenticated;
grant execute on function public.auction_page_open() to anon;

drop policy if exists auction_member_photo_select on storage.objects;
create policy auction_member_photo_select on storage.objects for select to authenticated
  using (bucket_id = 'auction-photos' and public.auction_own_photo(name));

-- ---------- Privacy Notice ----------
update public.privacy_notice set body =
  replace(replace(body,
    'If you donate a quilt, we keep your name, the quilt''s details and any photo. The Auction Chair, Quilt Entry volunteers and website administrators see who donated it.',
    'If you donate a quilt, we keep your name, any phone number, the quilt''s details and any photo. The Auction Chair, Quilt Entry volunteers and website administrators see who donated it. This includes quilts a volunteer enters for someone who is not a member.'),
    ' Once a quilt is accepted, members can see its name, photo, piecer and quilter.', '');

commit;

select case when body like '%any phone number, the quilt%' then 'Privacy Notice updated.'
            else 'Privacy Notice was NOT changed. Edit the Quilt auction section by hand.' end as privacy_notice
  from public.privacy_notice;
