-- Run in the Supabase SQL editor, once, after 101. Run it BEFORE pushing the Auction Day pages.
-- Auction Day volunteer sign-ups, one set per auction.
--   Members sign up from the Auctions page once the Auction Chair shows that page AND sign-ups are turned on.
--   A member can take several jobs, but not two whose times overlap. A full job takes no more members.
--   Members see who has signed up. They can remove themselves until 7 days before the auction.
--   Volunteer Coordinator (current auction), Auction Chair, Administrators, Superuser: turn sign-ups on and
--   off, set each job's times and spots, add any name (members or not) and remove anyone.
-- Signing up gives no one any extra site access. Reset the Site clears it.
-- BACKUP LIST ADDITION: tables auction_day_settings, auction_day_jobs, auction_day_signups (picked up by themselves).
-- Safe to run twice. If 92, 99 or 100 is ever run again, run this file again afterward.

begin;

create table if not exists public.auction_day_settings (
  year         int primary key references public.auction_events (year) on delete cascade,
  signups_open boolean not null default false
);
-- Only jobs whose times or spots were changed have a row here.
create table if not exists public.auction_day_jobs (
  year   int  not null references public.auction_events (year) on delete cascade,
  job    text not null,
  starts time,
  ends   time,
  spots  int  not null check (spots between 0 and 40),
  primary key (year, job),
  check ((starts is null) = (ends is null)),
  check (ends is null or ends > starts)
);
create table if not exists public.auction_day_signups (
  id         uuid primary key default gen_random_uuid(),
  year       int  not null references public.auction_events (year) on delete cascade,
  job        text not null,
  member_id  uuid references public.members (id) on delete cascade,   -- blank for a name that is not a member
  name       text not null check (length(btrim(name)) between 1 and 80),
  created_at timestamptz not null default clock_timestamp()
);
create unique index if not exists auction_day_one_each on public.auction_day_signups (year, job, member_id) where member_id is not null;
alter table public.auction_day_settings enable row level security;
alter table public.auction_day_jobs     enable row level security;
alter table public.auction_day_signups  enable row level security;
-- only through the functions below
revoke all on public.auction_day_settings, public.auction_day_jobs, public.auction_day_signups from anon, authenticated;

-- The jobs, with the usual times and spots (from the 2025 sheet). Blank time = no overlap check.
create or replace function public.auction_day_job_list(p_year int)
returns table (job text, sort int, title text, starts time, ends time, spots int)
language sql stable security definer set search_path = public as $$
  select d.job, d.sort, d.title,
         case when o.job is null then d.starts else o.starts end,
         case when o.job is null then d.ends else o.ends end,
         coalesce(o.spots, d.spots)
    from (values
      ('pickup',       1, 'Pick Up Equipment at Storage',                                   time '08:30', time '09:00', 4),
      ('setup',        2, 'Set-Up',                                                         time '08:30', time '12:00', 1),
      ('registration', 3, 'Registration: Greet, Register and Assign Bidder Paddle Numbers', time '11:30', time '14:00', 3),
      ('raffle',       4, 'Raffle Basket Ticket Sales',                                     time '12:00', time '14:00', 3),
      ('store',        5, 'Country Store Sales',                                            time '12:00', time '14:00', 4),
      ('refresh',      6, 'Refreshment Sales (In Kitchen)',                                 time '12:00', time '14:00', 2),
      ('runners',      7, 'Quilt Runners/Folders: Bring Quilts to Front, Refold and Stack', time '14:00', time '17:00', 6),
      ('data',         8, 'Auction Data Entry',                                             time '14:00', time '16:30', 2),
      ('floaters',     9, 'Floaters: Help Where Needed',                                    time '08:30', time '18:00', 3),
      ('checkout',    10, 'Check-Out and Cashiers: Help with Check-Out and Payment',        null::time,   null::time,   6),
      ('poles',       11, 'Tear-Down: Take Down Poles, Etc. and Take to Storage',           time '16:30', time '18:00', 4),
      ('cleanup',     12, 'Building Clean-Up',                                              time '16:30', time '18:00', 2)
    ) as d (job, sort, title, starts, ends, spots)
    left join public.auction_day_jobs o on o.year = p_year and o.job = d.job
$$;

create or replace function public.auction_day_can(p_year int)
returns boolean language sql stable security definer set search_path = public as $$
  select public.auction_manager() or coalesce(
    p_year = public.auction_year() and 'coordinator' = any (public.auction_my_positions()), false)
$$;

-- The titles of this member's other jobs that overlap the given one.
create or replace function public.auction_day_clash(p_year int, p_job text, p_member uuid)
returns text language sql stable security definer set search_path = public as $$
  select string_agg(o.title, ', ' order by o.sort)
    from public.auction_day_signups s
    join public.auction_day_job_list(p_year) o on o.job = s.job
    join public.auction_day_job_list(p_year) n on n.job = p_job
   where s.year = p_year and s.member_id = p_member and s.job <> p_job
     and o.starts < n.ends and n.starts < o.ends
$$;

-- Everything the sign-up page and the Coordinator's sheet show.
create or replace function public.auction_day_view(p_year int default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_year int := public.auction_year();
  v_me   uuid := public.current_member_id();
  v_manage boolean;
  v_open boolean; v_shown boolean; v_date date;
begin
  if p_year is not null and public.auction_manager() then v_year := p_year; end if;
  v_manage := public.auction_day_can(v_year);
  select event_date, page_open into v_date, v_shown from public.auction_events where year = v_year;
  v_open := coalesce((select signups_open from public.auction_day_settings where year = v_year), false);
  if not v_manage and not (public.can_see_members_area() and public.auction_page_visible()
       and (v_open or exists (select 1 from public.auction_day_signups s where s.year = v_year and s.member_id = v_me))) then
    return jsonb_build_object('visible', false);
  end if;
  return jsonb_build_object(
    'visible', true, 'year', v_year, 'current', v_year = public.auction_year(), 'manage', v_manage,
    'open', v_open, 'page_shown', coalesce(v_shown, false), 'event_date', v_date,
    'remove_by', v_date - 7,
    'can_remove', v_date is null or public.guild_today() <= v_date - 7,
    'over', coalesce(public.guild_today() > v_date, false),
    'years', case when public.auction_manager()
               then (select jsonb_agg(year order by year desc) from public.auction_events)
               else jsonb_build_array(v_year) end,
    'coordinators', coalesce((select jsonb_agg(btrim(m.first_name || ' ' || m.last_name))
               from public.auction_committee c join public.members m on m.id = c.member_id
              where c.year = v_year and c.position = 'coordinator'), '[]'::jsonb),
    'jobs', (select jsonb_agg(jsonb_build_object('job', j.job, 'title', j.title,
               'starts', to_char(j.starts, 'HH24:MI'), 'ends', to_char(j.ends, 'HH24:MI'), 'spots', j.spots,
               'people', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name,
                              'mine', coalesce(s.member_id = v_me, false)) order by s.created_at)
                            from public.auction_day_signups s where s.year = v_year and s.job = j.job), '[]'::jsonb))
             order by j.sort) from public.auction_day_job_list(v_year) j),
    'names', case when v_manage then coalesce((select jsonb_agg(btrim(m.first_name || ' ' || m.last_name)
                 order by lower(m.last_name), lower(m.first_name)) from public.members m
               where public.membership_status(m.paid_through_year) in ('active', 'grace')), '[]'::jsonb)
             else '[]'::jsonb end);
end $$;

-- A member signs themselves up.
create or replace function public.auction_day_signup(p_job text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_year int := public.auction_year();
  v_me   uuid := public.current_member_id();
  e public.auction_events%rowtype; j record; v_clash text;
begin
  if v_me is null or not public.can_see_members_area() then raise exception 'Only current members can sign up.'; end if;
  select * into e from public.auction_events where year = v_year for update;   -- one sign-up at a time
  if not coalesce(e.page_open, false)
     or not coalesce((select signups_open from public.auction_day_settings where year = v_year), false) then
    raise exception 'Sign-ups are not open.';
  end if;
  if coalesce(public.guild_today() > e.event_date, false) then raise exception 'The auction is over.'; end if;
  select * into j from public.auction_day_job_list(v_year) where job = p_job;
  if j.job is null then raise exception 'That job is not on the list.'; end if;
  if exists (select 1 from public.auction_day_signups where year = v_year and job = p_job and member_id = v_me) then
    raise exception 'You are already signed up for that job.';
  end if;
  if (select count(*) from public.auction_day_signups where year = v_year and job = p_job) >= j.spots then
    raise exception 'That job is full.';
  end if;
  v_clash := public.auction_day_clash(v_year, p_job, v_me);
  if v_clash is not null then raise exception 'That is at the same time as your other job: %.', v_clash; end if;
  insert into public.auction_day_signups (year, job, member_id, name)
  select v_year, p_job, v_me, btrim(m.first_name || ' ' || m.last_name) from public.members m where m.id = v_me;
end $$;

-- Remove a name: your own up to 7 days before; the Coordinator and Chair at any time.
create or replace function public.auction_day_remove(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s public.auction_day_signups; v_date date;
begin
  select * into s from public.auction_day_signups where id = p_id;
  if s.id is null then return; end if;
  if s.year is distinct from public.auction_year() then raise exception 'Past auctions cannot be changed.'; end if;
  if not public.auction_day_can(s.year) then
    if s.member_id is distinct from public.current_member_id() or not public.can_see_members_area() then
      raise exception 'You can only remove yourself.';
    end if;
    select event_date into v_date from public.auction_events where year = s.year;
    if coalesce(public.guild_today() > v_date - 7, false) then
      raise exception 'It is less than a week before the auction. Please contact the Volunteer Coordinator.';
    end if;
  end if;
  delete from public.auction_day_signups where id = p_id;
end $$;

-- The Coordinator adds a name. A name matching one member is linked to them.
-- Returns a note if that member now has two jobs at the same time.
create or replace function public.auction_day_add(p_job text, p_name text)
returns text language plpgsql security definer set search_path = public as $$
declare
  v_year int := public.auction_year();
  v_name text := btrim(coalesce(p_name, ''));
  v_ids uuid[]; v_member uuid; v_clash text;
begin
  if not public.auction_day_can(v_year) then raise exception 'not allowed'; end if;
  if v_name = '' or not exists (select 1 from public.auction_day_job_list(v_year) where job = p_job) then
    raise exception 'Please type a name.';
  end if;
  select array_agg(m.id) into v_ids from public.members m
   where lower(btrim(m.first_name || ' ' || m.last_name)) = lower(v_name)
     and public.membership_status(m.paid_through_year) in ('active', 'grace');
  if cardinality(v_ids) = 1 then
    v_member := v_ids[1];
    select btrim(m.first_name || ' ' || m.last_name) into v_name from public.members m where m.id = v_member;
  end if;
  if v_member is not null and exists (select 1 from public.auction_day_signups
                                       where year = v_year and job = p_job and member_id = v_member) then
    raise exception '% is already on that job.', v_name;
  end if;
  insert into public.auction_day_signups (year, job, member_id, name) values (v_year, p_job, v_member, v_name);
  if v_member is not null then v_clash := public.auction_day_clash(v_year, p_job, v_member); end if;
  return case when v_clash is null then null else v_name || ' also has a job at the same time: ' || v_clash || '.' end;
end $$;

create or replace function public.auction_day_job_save(p_job text, p_starts time, p_ends time, p_spots int)
returns void language plpgsql security definer set search_path = public as $$
declare v_year int := public.auction_year();
begin
  if not public.auction_day_can(v_year) then raise exception 'not allowed'; end if;
  if not exists (select 1 from public.auction_day_job_list(v_year) where job = p_job) then raise exception 'not allowed'; end if;
  if (p_starts is null) <> (p_ends is null) or p_ends <= p_starts then
    raise exception 'Enter both times, with the end after the start, or leave both blank.';
  end if;
  if p_spots is null or p_spots < 0 or p_spots > 40 then raise exception 'Spots must be from 0 to 40.'; end if;
  insert into public.auction_day_jobs (year, job, starts, ends, spots) values (v_year, p_job, p_starts, p_ends, p_spots)
  on conflict (year, job) do update set starts = excluded.starts, ends = excluded.ends, spots = excluded.spots;
end $$;

create or replace function public.auction_day_set_open(p_open boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_year int := public.auction_year();
begin
  if not public.auction_day_can(v_year) then raise exception 'not allowed'; end if;
  insert into public.auction_day_settings (year, signups_open) values (v_year, coalesce(p_open, false))
  on conflict (year) do update set signups_open = excluded.signups_open;
end $$;

-- The signed-in member's own jobs, for My Upcoming Events.
create or replace function public.auction_day_mine()
returns table (title text, starts text, ends text, event_date date)
language sql stable security definer set search_path = public as $$
  select j.title, to_char(j.starts, 'HH24:MI'), to_char(j.ends, 'HH24:MI'), e.event_date
    from public.auction_day_signups s
    join public.auction_events e on e.year = s.year
    join public.auction_day_job_list(s.year) j on j.job = s.job
   where s.year = public.auction_year() and s.member_id = public.current_member_id() and public.can_see_members_area()
     and (e.event_date is null or e.event_date >= public.guild_today())
   order by j.starts nulls last, j.sort
$$;

revoke all on function public.auction_day_job_list(int), public.auction_day_can(int), public.auction_day_clash(int, text, uuid),
  public.auction_day_view(int), public.auction_day_signup(text), public.auction_day_remove(uuid),
  public.auction_day_add(text, text), public.auction_day_job_save(text, time, time, int),
  public.auction_day_set_open(boolean), public.auction_day_mine() from public, anon, authenticated;
grant execute on function public.auction_day_view(int), public.auction_day_signup(text), public.auction_day_remove(uuid),
  public.auction_day_add(text, text), public.auction_day_job_save(text, time, time, int),
  public.auction_day_set_open(boolean), public.auction_day_mine() to authenticated;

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
  delete from public.auction_committee where true;
  delete from public.auction_todos where true;
  delete from public.auction_day_signups where true;
  delete from public.auction_day_jobs where true;
  delete from public.auction_day_settings where true;
  select min(year) into v_first from public.auction_events;
  delete from public.auction_events where year <> v_first;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null, page_open = false,
    event_date = null, event_time = null, place = null, due_date = null, how_donate = null, how_works = null where true;
  return new;
end $$;

commit;
