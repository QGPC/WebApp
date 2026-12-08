-- Run in the Supabase SQL editor, once, after 102. Run it BEFORE pushing: the program editor will not save until it has run.
-- The quilt auction's date, time and place come from Programs & Workshops.
--   A month's program is ticked "This is the quilt auction" and PUBLISHED: that auction year takes its date,
--   time and place (a blank place means the usual meeting place). One ticked month in a year.
--   Unticked, unpublished or deleted: the auction keeps what it had, and the Auction Chair can change it again.
-- Safe to run twice.
-- BACKUP LIST ADDITION: none (one new column, program_months.is_auction).

begin;

alter table public.program_months add column if not exists is_auction boolean not null default false;
create unique index if not exists program_one_auction_a_year
  on public.program_months ((extract(year from month_on))) where is_auction;

-- Whatever is saved on the auction, a published auction program wins.
create or replace function public.auction_date_from_program()
returns trigger language plpgsql security definer set search_path = public as $$
declare p public.program_months%rowtype; v_place text;
begin
  select * into p from public.program_months m
   where m.is_auction and m.status = 'published' and m.prog_date is not null
     and extract(year from m.month_on) = new.year;
  if p.id is null then return new; end if;
  v_place := nullif(btrim(coalesce(p.prog_place, '')), '');
  if v_place is null then
    select nullif(concat_ws(', ', nullif(btrim(coalesce(s.prog_place, '')), ''), nullif(btrim(coalesce(s.prog_address, '')), '')), '')
      into v_place from public.program_settings s where s.id = 1;
  end if;
  new.event_date := p.prog_date;
  new.event_time := left(p.prog_time, 80);
  new.place      := left(v_place, 300);
  return new;
end $$;
drop trigger if exists auction_date_from_program on public.auction_events;
create trigger auction_date_from_program before insert or update on public.auction_events
  for each row execute function public.auction_date_from_program();

-- A change on Programs & Workshops reaches the auction at once.
create or replace function public.auction_program_changed()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_years numeric[] := '{}';
begin
  if tg_op <> 'DELETE' then
    if new.is_auction then v_years := v_years || extract(year from new.month_on); end if;
  end if;
  if tg_op <> 'INSERT' then
    if old.is_auction then v_years := v_years || extract(year from old.month_on); end if;
  end if;
  if cardinality(v_years) > 0 then
    update public.auction_events set page_open = page_open where year = any (v_years);
  end if;
  return null;
end $$;
drop trigger if exists auction_program_changed on public.program_months;
create trigger auction_program_changed after insert or update or delete on public.program_months
  for each row execute function public.auction_program_changed();

-- A change to the usual meeting place also reaches an auction that uses it.
create or replace function public.auction_usual_place_changed()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.auction_events set page_open = page_open where year = public.auction_year();
  return null;
end $$;
drop trigger if exists auction_usual_place_changed on public.program_settings;
create trigger auction_usual_place_changed after update on public.program_settings
  for each row execute function public.auction_usual_place_changed();

commit;
