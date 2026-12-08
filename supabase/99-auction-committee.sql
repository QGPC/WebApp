-- Run in the Supabase SQL editor, once, after 98. Run it BEFORE pushing the Auction Committee page.
-- An Auction Committee for each auction year: Publicity, Volunteer Coordinator and three At Large members.
-- It records who is on the committee; it gives no extra access.
-- Seen and changed by the Auction Chair, Administrators and the Superuser. Reset the Site clears it.
-- BACKUP LIST ADDITION: table auction_committee (backups pick it up by themselves).
-- Safe to run twice. If 92 is ever run again, run this file again afterward.

begin;

create table if not exists public.auction_committee (
  year      int  not null references public.auction_events (year) on delete cascade,
  position  text not null check (position in ('publicity','coordinator','atlarge1','atlarge2','atlarge3')),
  member_id uuid not null references public.members (id) on delete cascade,
  primary key (year, position)
);
alter table public.auction_committee enable row level security;
revoke all on public.auction_committee from anon, authenticated;
grant select, insert, update, delete on public.auction_committee to authenticated;
drop policy if exists p_select on public.auction_committee;
create policy p_select on public.auction_committee for select to authenticated using (public.auction_manager());
drop policy if exists p_write on public.auction_committee;
create policy p_write on public.auction_committee for all to authenticated
  using (public.auction_manager() and year = public.auction_year())
  with check (public.auction_manager() and year = public.auction_year());

create or replace function public.auction_committee_list(p_year int)
returns table (pos text, member_id uuid, name text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  return query select c.position, c.member_id, btrim(m.first_name || ' ' || m.last_name)
    from public.auction_committee c join public.members m on m.id = c.member_id where c.year = p_year;
end $$;
revoke all on function public.auction_committee_list(int) from public, anon;
grant execute on function public.auction_committee_list(int) to authenticated;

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
  select min(year) into v_first from public.auction_events;
  delete from public.auction_events where year <> v_first;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null, page_open = false,
    event_date = null, event_time = null, place = null, due_date = null, how_donate = null, how_works = null where true;
  return new;
end $$;

commit;
