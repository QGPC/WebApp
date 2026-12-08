-- 92-auctions-page.sql  (run once in the Supabase SQL editor, after 91; safe to run twice)
-- The "Auctions" page for all members.
--   * Hidden from members until the Auction Chair shows it (each auction year starts hidden).
--   * Members donate a quilt; it joins the quilt list only when the Chair or a Quilt Entry volunteer accepts it.
--   * Members see the date, place and instructions, their own donations, and the quilts on the list.
-- Also: Clear Practice Data and Reset the Site now remove donations.
-- If 88 or 91 is ever run again, run this again after it.
--
-- WHAT THIS ADDS (backup list): table auction_donations; page columns on auction_events.

begin;

alter table public.auction_events
  add column if not exists page_open  boolean not null default false,
  add column if not exists event_date date,
  add column if not exists event_time text check (length(event_time) <= 80),
  add column if not exists place      text check (length(place) <= 300),
  add column if not exists due_date   date,
  add column if not exists how_donate text check (length(how_donate) <= 4000),
  add column if not exists how_works  text check (length(how_works) <= 4000);
grant update (page_open, event_date, event_time, place, due_date, how_donate, how_works) on public.auction_events to authenticated;

create table if not exists public.auction_donations (
  id           uuid primary key default gen_random_uuid(),
  year         int  not null references public.auction_events (year),
  member_id    uuid not null references public.members (id) on delete cascade,
  name         text not null check (length(btrim(name)) between 1 and 160),
  piecer_name  text not null check (length(btrim(piecer_name)) between 1 and 160),
  quilter_name text not null check (length(btrim(quilter_name)) between 1 and 160),
  width_in     numeric not null check (width_in > 0),
  height_in    numeric not null check (height_in > 0),
  sales_pitch  text check (length(sales_pitch) <= 2000),
  photo_path   text,
  status       text not null default 'waiting' check (status in ('waiting','accepted','returned')),
  note         text check (length(note) <= 500),
  quilt_id     uuid references public.auction_quilts (id) on delete set null,
  reviewed_by  uuid references public.members (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
alter table public.auction_donations enable row level security;
revoke all on public.auction_donations from anon, authenticated;   -- reached only through the functions below

create or replace function public.auction_page_open()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select page_open from public.auction_events where year = public.auction_year()), false)
$$;
create or replace function public.auction_page_visible()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.can_see_members_area() and (public.auction_page_open() or public.auction_manager()), false)
$$;

create or replace function public.auction_page()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare e public.auction_events%rowtype;
begin
  if not public.auction_page_visible() then return jsonb_build_object('visible', false); end if;
  select * into e from public.auction_events where year = public.auction_year();
  return jsonb_build_object('visible', true, 'year', e.year, 'open', e.page_open,
    'event_date', e.event_date, 'event_time', e.event_time, 'place', e.place, 'due_date', e.due_date,
    'how_donate', e.how_donate, 'how_works', e.how_works,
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
  p_width numeric, p_height numeric, p_pitch text, p_photo text)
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
    insert into public.auction_donations (year, member_id, name, piecer_name, quilter_name, width_in, height_in, sales_pitch, photo_path)
    values (y, me, btrim(p_name), btrim(p_piecer), btrim(p_quilter), p_width, p_height, nullif(btrim(coalesce(p_pitch, '')), ''), p_photo)
    returning id into v_id;
  else
    update public.auction_donations set name = btrim(p_name), piecer_name = btrim(p_piecer), quilter_name = btrim(p_quilter),
      width_in = p_width, height_in = p_height, sales_pitch = nullif(btrim(coalesce(p_pitch, '')), ''),
      photo_path = coalesce(p_photo, photo_path), status = 'waiting', note = null, updated_at = clock_timestamp()
    where id = p_id and member_id = me and year = y and status <> 'accepted'
    returning id into v_id;
    if v_id is null then raise exception 'This quilt can no longer be changed.'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.auction_withdraw(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare v_photo text;
begin
  delete from public.auction_donations
   where id = p_id and member_id = public.current_member_id() and year = public.auction_year() and status <> 'accepted'
  returning photo_path into v_photo;
  if not found then raise exception 'This quilt can no longer be withdrawn.'; end if;
  return v_photo;
end $$;

create or replace function public.auction_donation_list()
returns table (id uuid, donor text, name text, piecer_name text, quilter_name text, width_in numeric, height_in numeric,
  sales_pitch text, photo_path text, created_at timestamptz, updated_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_can(public.auction_year(), 'quilt') then raise exception 'not allowed'; end if;
  return query select d.id, btrim(m.first_name || ' ' || m.last_name), d.name, d.piecer_name, d.quilter_name, d.width_in,
      d.height_in, d.sales_pitch, d.photo_path, d.created_at, d.updated_at
    from public.auction_donations d join public.members m on m.id = d.member_id
    where d.year = public.auction_year() and d.status = 'waiting' order by d.created_at;
end $$;

-- accept (returns the new quilt number) or send back with a note
create or replace function public.auction_review(p_id uuid, p_accept boolean, p_note text, p_seen timestamptz)
returns int language plpgsql security definer set search_path = public as $$
declare
  y int := public.auction_year();
  d public.auction_donations%rowtype;
  v_quilt uuid;
  v_num int;
begin
  if not public.auction_can(y, 'quilt') then raise exception 'not allowed'; end if;
  select * into d from public.auction_donations where id = p_id and year = y for update;
  if not found or d.status <> 'waiting' then raise exception 'This quilt is no longer waiting. Refresh the page.'; end if;
  if d.updated_at is distinct from p_seen then raise exception 'The member changed this quilt. Refresh and look again.'; end if;
  if p_accept then
    if (select data_locked from public.auction_events where year = y) then
      raise exception 'Data is locked for the auction. The Auction Chair can unlock it.';
    end if;
    insert into public.auction_quilts (year, name, piecer_name, quilter_name, width_in, height_in, sales_pitch, photo_path)
    values (y, d.name, d.piecer_name, d.quilter_name, d.width_in, d.height_in, d.sales_pitch, d.photo_path)
    returning id, quilt_number into v_quilt, v_num;
    update public.auction_donations set status = 'accepted', note = null, quilt_id = v_quilt,
      reviewed_by = public.current_member_id(), updated_at = clock_timestamp() where id = p_id;
  else
    if coalesce(btrim(p_note), '') = '' then raise exception 'Type a note to tell the member what to change.'; end if;
    update public.auction_donations set status = 'returned', note = btrim(p_note),
      reviewed_by = public.current_member_id(), updated_at = clock_timestamp() where id = p_id;
  end if;
  return v_num;
end $$;

do $$
declare f text;
begin
  foreach f in array array['auction_page_open()','auction_page_visible()','auction_page()',
    'auction_donate(uuid,text,text,text,numeric,numeric,text,text)','auction_withdraw(uuid)','auction_donation_list()',
    'auction_review(uuid,boolean,text,timestamptz)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;

-- ---------- photos ----------
create or replace function public.auction_own_photo(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.can_see_members_area() and p_name like '%/d-' || public.current_member_id() || '-%', false)
$$;
create or replace function public.auction_quilt_photo(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.auction_quilts where photo_path = p_name)
$$;
grant execute on function public.auction_own_photo(text), public.auction_quilt_photo(text) to authenticated;

drop policy if exists auction_member_photo_select on storage.objects;
create policy auction_member_photo_select on storage.objects for select to authenticated
  using (bucket_id = 'auction-photos' and (public.auction_own_photo(name)
         or (public.auction_page_visible() and public.auction_quilt_photo(name))));
drop policy if exists auction_member_photo_insert on storage.objects;
create policy auction_member_photo_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'auction-photos' and public.auction_page_visible()
              and name like public.auction_year() || '/d-' || public.current_member_id() || '-%');
drop policy if exists auction_member_photo_delete on storage.objects;
create policy auction_member_photo_delete on storage.objects for delete to authenticated
  using (bucket_id = 'auction-photos' and public.auction_own_photo(name) and not public.auction_quilt_photo(name));

-- ---------- Clear Practice Data and Reset the Site also remove donations ----------
create or replace function public.auction_clear_practice(p_year int, p_keep_contacts boolean, p_phrase text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  if p_year is distinct from public.auction_year() then raise exception 'Only the current auction can be cleared.'; end if;
  if p_phrase is distinct from 'RESET' then raise exception 'Type RESET in capital letters to confirm.'; end if;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null where year = p_year;
  delete from public.auction_donations where year = p_year;
  delete from public.auction_checkouts where year = p_year;   -- payments and deliveries go with them
  delete from public.auction_bids where year = p_year;
  delete from public.auction_quilts where year = p_year;
  perform set_config('auction.keep_null', 'on', true);
  delete from public.auction_cards where year = p_year;
  if coalesce(p_keep_contacts, false) then
    update public.auction_bidders set bidder_number = null, has_card = false where year = p_year;
  else
    delete from public.auction_bidders where year = p_year;
  end if;
  perform set_config('auction.keep_null', '', true);
  -- Kept contacts start again at number 1 (in name order); a card can be given to them later.
  declare b uuid;
  begin
    for b in select id from public.auction_bidders where year = p_year order by lower(name), id loop
      update public.auction_bidders set has_card = false where id = b;
    end loop;
  end;
end $$;

create or replace function public.auction_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_first int;
begin
  delete from public.auction_donations where true;
  delete from public.auction_checkouts where true;
  delete from public.auction_bids where true;
  delete from public.auction_quilts where true;
  delete from public.auction_cards where true;
  delete from public.auction_bidders where true;
  delete from public.auction_volunteers where true;
  select min(year) into v_first from public.auction_events;
  delete from public.auction_events where year <> v_first;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null, page_open = false,
    event_date = null, event_time = null, place = null, due_date = null, how_donate = null, how_works = null where true;
  return new;
end $$;

commit;
