-- Run in the Supabase SQL editor, once, after 103. No page changes go with it.
-- Auction history keeps a person's name after their member record is removed:
--   committee positions and task coordinators are copied to auction_history (shown on past years only);
--   auction day sign-ups keep their name. A sign-up for an auction that has not happened yet is
--   removed, so the spot opens again.
-- Reset the Site still clears it all.
-- BACKUP LIST ADDITION: table auction_history (backups pick it up by themselves).
-- Safe to run twice. If 88, 92, 99, 100 or 102 is ever run again, run this file again afterward.

begin;

create table if not exists public.auction_history (
  id   uuid primary key default gen_random_uuid(),
  year int  not null references public.auction_events (year) on delete cascade,
  kind text not null check (kind in ('task', 'committee')),
  key  text not null,      -- the task or the committee position
  name text not null
);
alter table public.auction_history enable row level security;
revoke all on public.auction_history from anon, authenticated;   -- only through the functions below

alter table public.auction_day_signups drop constraint if exists auction_day_signups_member_id_fkey;
alter table public.auction_day_signups add constraint auction_day_signups_member_id_fkey
  foreign key (member_id) references public.members (id) on delete set null;

create or replace function public.auction_keep_names()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_name text := coalesce(nullif(btrim(concat_ws(' ', old.first_name, old.last_name)), ''), 'Former member');
begin
  insert into public.auction_history (year, kind, key, name)
    select v.year, 'task', v.role, v_name from public.auction_volunteers v where v.member_id = old.id;
  insert into public.auction_history (year, kind, key, name)
    select c.year, 'committee', c.position, v_name from public.auction_committee c where c.member_id = old.id;
  delete from public.auction_day_signups s using public.auction_events e
   where s.member_id = old.id and e.year = s.year and s.year = public.auction_year()
     and (e.event_date is null or e.event_date >= public.guild_today());
  return old;
end $$;
drop trigger if exists auction_keep_names on public.members;
create trigger auction_keep_names before delete on public.members
  for each row execute function public.auction_keep_names();

create or replace function public.auction_volunteer_list(p_year int)
returns table (member_id uuid, name text, role text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  return query
    select x.mid, x.who, x.task from (
      select v.member_id as mid, btrim(m.first_name || ' ' || m.last_name) as who, v.role as task, lower(m.last_name) as srt
        from public.auction_volunteers v join public.members m on m.id = v.member_id where v.year = p_year
      union all
      select null::uuid, h.name, h.key, lower(h.name)
        from public.auction_history h where h.year = p_year and h.kind = 'task' and p_year < public.auction_year()
    ) x order by x.task, x.srt, lower(x.who);
end $$;

create or replace function public.auction_committee_list(p_year int)
returns table (pos text, member_id uuid, name text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  return query
    select c.position, c.member_id, btrim(m.first_name || ' ' || m.last_name)
      from public.auction_committee c join public.members m on m.id = c.member_id where c.year = p_year
    union all
    select h.key, null::uuid, string_agg(h.name, ', ' order by h.name)
      from public.auction_history h
     where h.year = p_year and h.kind = 'committee' and p_year < public.auction_year()
       and not exists (select 1 from public.auction_committee c where c.year = p_year and c.position = h.key)
     group by h.key;
end $$;

-- Reset the Site (the version in 102, plus auction_history).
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
  delete from public.auction_history where true;
  select min(year) into v_first from public.auction_events;
  delete from public.auction_events where year <> v_first;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null, page_open = false,
    event_date = null, event_time = null, place = null, due_date = null, how_donate = null, how_works = null where true;
  return new;
end $$;

commit;
