-- 93-auction-record-safety.sql  (run once in the Supabase SQL editor, after 92; safe to run twice)
-- From the 2026-12-08 auction reviews:
--   * A quilt with a bid entered can no longer be deleted (before, the bid was deleted with it).
--   * Clear Practice Data is refused from the auction date on, and each use is written to the site log.
--   * A bid can be cleared only while bidding is open, and clearing it is written to the site log.
--   * Bidders can be added while bidding is open (still not changed or deleted).
--   * Messages say "Open Bidding" instead of "lock data".
-- If 88, 89, 91 or 92 is ever run again, run this again after it.

begin;

alter table public.auction_bids drop constraint if exists auction_bids_quilt_id_fkey;
alter table public.auction_bids add constraint auction_bids_quilt_id_fkey
  foreign key (quilt_id) references public.auction_quilts (id);

create or replace function public.auction_lock_guard()
returns trigger language plpgsql as $$
declare v_year int;
begin
  if tg_op = 'DELETE' then v_year := old.year; else v_year := new.year; end if;
  if current_user in ('anon','authenticated') then
    if v_year <> public.auction_year() then
      raise exception 'Earlier auctions can be viewed but not changed.';
    end if;
    -- while bidding is open, bidders may still be added; nothing else may change
    if (select data_locked from public.auction_events where year = v_year)
       and not (tg_op = 'INSERT' and tg_table_name = 'auction_bidders') then
      raise exception 'Bidding is open. The Auction Chair can close it.';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' and new.year <> old.year then raise exception 'The auction year cannot be changed.'; end if;
  new.updated_at := now();
  return new;
end $$;

create or replace function public.auction_enter_bid(p_quilt uuid, p_side int, p_amount numeric, p_bidder_number int)
returns text language plpgsql security definer set search_path = public as $$
declare
  y    int := public.auction_year();
  me   uuid := public.current_member_id();
  b    public.auction_bids%rowtype;
  v_id uuid;
begin
  if me is null or p_side is null or p_side not in (1, 2)
     or not public.auction_can(y, case p_side when 1 then 'doc1' else 'doc2' end) then
    raise exception 'not allowed';
  end if;
  if not (select data_locked from public.auction_events where year = y) then
    raise exception 'Bidding is not open. The Auction Chair must open it first.';
  end if;
  if not exists (select 1 from public.auction_quilts where id = p_quilt and year = y) then
    raise exception 'That quilt is not in this auction.';
  end if;
  if p_amount is null or round(p_amount, 2) <= 0 then raise exception 'Type the winning bid amount.'; end if;
  if not exists (select 1 from public.auction_bidders where year = y and bidder_number = p_bidder_number) then
    raise exception 'Bidder % was not found.', p_bidder_number;
  end if;

  insert into public.auction_bids (quilt_id, year) values (p_quilt, y) on conflict do nothing;
  select * into b from public.auction_bids where quilt_id = p_quilt for update;
  if b.is_final then raise exception 'This bid is already final. Use Modify to enter it again.'; end if;
  if (p_side = 1 and b.b_member = me) or (p_side = 2 and b.a_member = me) then
    raise exception 'Two different people must enter each bid.';
  end if;

  if p_side = 1 then
    b.a_member := me; b.a_amount := p_amount; b.a_bidder_number := p_bidder_number; b.a_at := now();
  else
    b.b_member := me; b.b_amount := p_amount; b.b_bidder_number := p_bidder_number; b.b_at := now();
  end if;

  b.mismatch := false;
  if b.a_at is not null and b.b_at is not null then
    if b.a_amount = b.b_amount and b.a_bidder_number = b.b_bidder_number then
      select id into v_id from public.auction_bidders where year = y and bidder_number = b.a_bidder_number;
      b.is_final := true; b.final_amount := b.a_amount; b.final_bidder_id := v_id;
    else
      b.mismatch := true;
    end if;
  end if;

  update public.auction_bids set
    a_member = b.a_member, a_amount = b.a_amount, a_bidder_number = b.a_bidder_number, a_at = b.a_at,
    b_member = b.b_member, b_amount = b.b_amount, b_bidder_number = b.b_bidder_number, b_at = b.b_at,
    mismatch = b.mismatch, is_final = b.is_final, final_amount = b.final_amount, final_bidder_id = b.final_bidder_id
  where quilt_id = p_quilt;
  return case when b.is_final then 'final' when b.mismatch then 'mismatch' else 'open' end;
end $$;

create or replace function public.auction_reset_bid(p_quilt uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  y int := public.auction_year();
  b public.auction_bids%rowtype;
begin
  if not public.auction_can(y, 'doc1', 'doc2') then raise exception 'not allowed'; end if;
  if not (select data_locked from public.auction_events where year = y) then
    raise exception 'Bidding is not open. The Auction Chair must open it first.';
  end if;
  -- hold the bid first, so a checkout made at the same moment finishes before we look for it
  select * into b from public.auction_bids where quilt_id = p_quilt and year = y for update;
  if not found then return; end if;
  if exists (select 1 from public.auction_deliveries where quilt_id = p_quilt) then
    raise exception 'The winner has already checked out, so this bid cannot be changed.';
  end if;
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'auction bid cleared', jsonb_build_object(
    'year', y,
    'quilt_number', (select quilt_number from public.auction_quilts where id = p_quilt),
    'recorder_1', jsonb_build_object('amount', b.a_amount, 'bidder_number', b.a_bidder_number),
    'recorder_2', jsonb_build_object('amount', b.b_amount, 'bidder_number', b.b_bidder_number),
    'was_final', b.is_final));
  delete from public.auction_bids where quilt_id = p_quilt;
end $$;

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
      raise exception 'Bidding is open. The Auction Chair can close it.';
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

create or replace function public.auction_clear_practice(p_year int, p_keep_contacts boolean, p_phrase text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  if p_year is distinct from public.auction_year() then raise exception 'Only the current auction can be cleared.'; end if;
  if p_phrase is distinct from 'RESET' then raise exception 'Type RESET in capital letters to confirm.'; end if;
  if exists (select 1 from public.auction_events where year = p_year and event_date <= public.guild_today()) then
    raise exception 'The auction date has arrived, so this auction can no longer be cleared.';
  end if;
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'auction practice data cleared', jsonb_build_object(
    'year', p_year, 'kept_contacts', coalesce(p_keep_contacts, false),
    'quilts', (select count(*) from public.auction_quilts where year = p_year),
    'bidders', (select count(*) from public.auction_bidders where year = p_year),
    'bids', (select count(*) from public.auction_bids where year = p_year),
    'checkouts', (select count(*) from public.auction_checkouts where year = p_year),
    'donations', (select count(*) from public.auction_donations where year = p_year)));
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

commit;
