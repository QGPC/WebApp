-- 89-board-roles-auction-years.sql  (run once in the Supabase SQL editor, after 88; safe to run twice)
-- 1. The Auction Chair is a board role. The Block of the Month Coordinator is not, but can still be assigned.
--      * not counted for Board pages, board calendar, attendance/quorum, Board To-Do List
--      * years as BOM Coordinator do not count toward President candidates
-- 2. Auction years: only the next year can be started, and earlier years are view-only.
-- If 72, 75, 78 or 88 is ever run again, run this again after it.

begin;

update public.roles set is_board = true  where role_key = 'auction_chair';
update public.roles set is_board = false where role_key = 'bom_chair';

create or replace function public._board_todo_roles(p_todo uuid)
returns setof text language sql stable security definer set search_path = public as $$
  select r.role_key from public.board_todos t join public.roles r
      on r.is_board and (r.role_key = any (t.roles)
      or ('all' = any (t.roles) and r.sort_order >= 10)
      or ('all_exec' = any (t.roles) and r.sort_order between 10 and 29))
   where t.id = p_todo
$$;

create or replace function public.can_see_todos()
returns boolean language sql stable security definer set search_path = public as $$
  select public.can_manage_todos() or (public.can_see_members_area() and exists (
    select 1 from public.member_roles mr join public.roles r on r.role_key = mr.role_key and r.is_board
     where mr.member_id = public.current_member_id()))
$$;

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
     where coalesce(h.role_key, '') not in ('superuser', 'administrator', 'bom_chair')
       and public.membership_status(m.paid_through_year, public.guild_today()) in ('active', 'grace')
     group by m.id, m.first_name, m.last_name
    having count(distinct h.year) >= 2
     order by m.last_name, m.first_name;
end $$;

-- ---------- auction years ----------
drop policy if exists p_insert on public.auction_events;
create policy p_insert on public.auction_events for insert to authenticated
  with check (public.auction_manager() and year = public.auction_year() + 1);
drop policy if exists p_update on public.auction_events;
create policy p_update on public.auction_events for update to authenticated
  using (public.auction_manager() and year = public.auction_year())
  with check (public.auction_manager() and year = public.auction_year());

drop policy if exists p_insert on public.auction_volunteers;
create policy p_insert on public.auction_volunteers for insert to authenticated
  with check (public.auction_manager() and year = public.auction_year());
drop policy if exists p_delete on public.auction_volunteers;
create policy p_delete on public.auction_volunteers for delete to authenticated
  using (public.auction_manager() and year = public.auction_year());

drop policy if exists p_insert on public.auction_cards;
create policy p_insert on public.auction_cards for insert to authenticated
  with check (public.auction_manager() and year = public.auction_year());
drop policy if exists p_delete on public.auction_cards;
create policy p_delete on public.auction_cards for delete to authenticated
  using (public.auction_manager() and year = public.auction_year());

-- quilts and bidders: no website changes while locked, or in an earlier year
create or replace function public.auction_lock_guard()
returns trigger language plpgsql as $$
declare v_year int;
begin
  if tg_op = 'DELETE' then v_year := old.year; else v_year := new.year; end if;
  if current_user in ('anon','authenticated') then
    if v_year <> public.auction_year() then
      raise exception 'Earlier auctions can be viewed but not changed.';
    end if;
    if (select data_locked from public.auction_events where year = v_year) then
      raise exception 'Data is locked for the auction. The Auction Chair can unlock it.';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' and new.year <> old.year then raise exception 'The auction year cannot be changed.'; end if;
  new.updated_at := now();
  return new;
end $$;

commit;
