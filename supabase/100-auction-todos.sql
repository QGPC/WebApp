-- Run in the Supabase SQL editor, once, after 99. Run it BEFORE pushing the Auction Committee To-Do pages.
-- Auction Committee To-Do List: the Auction Chair assigns tasks to the Auction Chair and committee positions.
-- Each task has a month, in the auction year or the year before it, and comes round again for every
-- later auction until it is stopped or deleted. Each assigned position checks the task off.
--   Add / change / delete tasks: Auction Chair, Administrators, Superuser.
--   See tasks: the people above see all; committee members see only those for their own positions.
--   Check / uncheck: the holder of the position, plus the people above.
-- Reset the Site clears the list.
-- BACKUP LIST ADDITION: tables auction_todos, auction_todo_checks (backups pick them up by themselves).
-- Safe to run twice. If 92 or 99 is ever run again, run this file again afterward.

begin;

create table if not exists public.auction_todos (
  id            uuid primary key default gen_random_uuid(),
  month         smallint not null check (month between 1 and 12),
  years_before  smallint not null default 0 check (years_before in (0, 1)),  -- 0 = auction year, 1 = year before
  title         text not null check (length(btrim(title)) between 1 and 150),
  details       text check (details is null or length(details) <= 600),
  positions     text[] not null check (cardinality(positions) >= 1 and
                  positions <@ array['chair','publicity','coordinator','atlarge1','atlarge2','atlarge3']),
  first_auction int not null check (first_auction between 2020 and 2200),
  last_auction  int check (last_auction between 2020 and 2200),   -- blank = every auction from then on
  created_at    timestamptz not null default now(),
  check (last_auction is null or last_auction >= first_auction)
);

-- One row = that position checked that task off for that auction.
create table if not exists public.auction_todo_checks (
  todo_id      uuid not null references public.auction_todos (id) on delete cascade,
  year         int  not null check (year between 2020 and 2200),   -- the auction year
  position     text not null,
  checked_by   uuid references public.members (id) on delete set null,
  checked_name text not null default '',
  checked_on   date not null default public.guild_today(),
  primary key (todo_id, year, position)
);

alter table public.auction_todos       enable row level security;
alter table public.auction_todo_checks enable row level security;
revoke all on public.auction_todos, public.auction_todo_checks from anon, authenticated;
grant select, insert, update, delete on public.auction_todos to authenticated;
grant select on public.auction_todo_checks to authenticated;   -- changed only through auction_todo_check()
drop policy if exists p_all on public.auction_todos;
create policy p_all on public.auction_todos for all to authenticated
  using (public.auction_manager()) with check (public.auction_manager());
drop policy if exists p_select on public.auction_todo_checks;
create policy p_select on public.auction_todo_checks for select to authenticated using (public.auction_manager());

-- The caller's own positions for the current auction.
create or replace function public.auction_my_positions()
returns text[] language sql stable security definer set search_path = public as $$
  select case when public.can_see_members_area() then
    array(select c.position from public.auction_committee c
           where c.year = public.auction_year() and c.member_id = public.current_member_id())
    || case when public.has_role('auction_chair') then array['chair'] else array[]::text[] end
  else array[]::text[] end
$$;

-- Everything the home card and the list page show. Committee members get only their own tasks,
-- and only for the current auction.
create or replace function public.auction_todo_data(p_year int default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_manage boolean := public.auction_manager();
  v_mine   text[]  := public.auction_my_positions();
  v_year   int     := public.auction_year();
begin
  if v_manage and p_year is not null then v_year := p_year; end if;
  if not v_manage and cardinality(v_mine) = 0 then
    return jsonb_build_object('year', v_year, 'manage', false, 'mine', '[]'::jsonb,
      'items', '[]'::jsonb, 'checks', '[]'::jsonb, 'holders', '{}'::jsonb);
  end if;
  return jsonb_build_object(
    'year', v_year, 'manage', v_manage, 'mine', to_jsonb(v_mine),
    'items', coalesce((select jsonb_agg(to_jsonb(t) order by t.years_before desc, t.month, t.created_at)
        from public.auction_todos t
       where v_year >= t.first_auction and (t.last_auction is null or v_year <= t.last_auction)
         and (v_manage or t.positions && v_mine)), '[]'::jsonb),
    'checks', coalesce((select jsonb_agg(to_jsonb(c)) from public.auction_todo_checks c
        join public.auction_todos t on t.id = c.todo_id
       where c.year = v_year and (v_manage or t.positions && v_mine)), '[]'::jsonb),
    'holders', coalesce((select jsonb_object_agg(h.pos, h.names) from (
        select x.pos, jsonb_agg(btrim(m.first_name || ' ' || m.last_name) order by m.last_name) as names
          from (select c.position as pos, c.member_id from public.auction_committee c where c.year = v_year
                union all
                select 'chair', r.member_id from public.member_roles r
                 where r.role_key = 'auction_chair' and v_year = public.auction_year()) x
          join public.members m on m.id = x.member_id
         group by x.pos) h), '{}'::jsonb));
end $$;

create or replace function public.auction_todo_check(p_todo uuid, p_year int, p_position text, p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare t public.auction_todos; v_name text;
begin
  if not (public.auction_manager() or
          coalesce(p_year = public.auction_year() and p_position = any (public.auction_my_positions()), false)) then
    raise exception 'Only that position or the Auction Chair can mark this.';
  end if;
  select * into t from public.auction_todos where id = p_todo;
  if t.id is null or p_year < t.first_auction or (t.last_auction is not null and p_year > t.last_auction)
     or not exists (select 1 from public.auction_events e where e.year = p_year) then
    raise exception 'That task is not on the list for the % auction.', p_year;
  end if;
  if not (p_position = any (t.positions)) then
    raise exception 'That task is not assigned to that position.';
  end if;
  if not p_on then
    delete from public.auction_todo_checks where todo_id = p_todo and year = p_year and position = p_position;
    return;
  end if;
  if make_date(p_year - t.years_before, t.month, 1) > public.guild_today() then
    raise exception 'That month has not started yet.';
  end if;
  select btrim(m.first_name || ' ' || m.last_name) into v_name from public.members m where m.id = public.current_member_id();
  insert into public.auction_todo_checks (todo_id, year, position, checked_by, checked_name)
  values (p_todo, p_year, p_position, public.current_member_id(), coalesce(v_name, ''))
  on conflict (todo_id, year, position) do nothing;
end $$;

revoke all on function public.auction_my_positions(), public.auction_todo_data(int),
  public.auction_todo_check(uuid, int, text, boolean) from public, anon;
grant execute on function public.auction_my_positions(), public.auction_todo_data(int),
  public.auction_todo_check(uuid, int, text, boolean) to authenticated;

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
  select min(year) into v_first from public.auction_events;
  delete from public.auction_events where year <> v_first;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null, page_open = false,
    event_date = null, event_time = null, place = null, due_date = null, how_donate = null, how_works = null where true;
  return new;
end $$;

commit;
