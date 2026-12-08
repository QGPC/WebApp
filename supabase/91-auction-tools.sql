-- 91-auction-tools.sql  (run once in the Supabase SQL editor, after 90; safe to run twice)
-- 1. auction_cancel_checkout : the Auction Chair (and Administrators, Superuser) can cancel a checkout so it can be redone.
--      The checkout, its payments and its delivery marks are removed; the winning bids stay. Written to the site log.
-- 2. Clear Practice Data, keeping contacts, now gives the kept bidders new numbers straight away.
-- 3. Reset the Site also clears all auction information (it hooks the "site reset" log entry, so reset_site is unchanged).
-- Backups and Restore already include every auction table and the auction-photos files; nothing to add for them.
-- If 88 is ever run again, run this again after it.

begin;

create or replace function public.auction_cancel_checkout(p_bidder uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  y int := public.auction_year();
  c public.auction_checkouts%rowtype;
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  select * into c from public.auction_checkouts where bidder_id = p_bidder and year = y for update;
  if not found then raise exception 'There is no checkout to cancel for this bidder.'; end if;
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'auction checkout cancelled', jsonb_build_object(
    'year', y,
    'bidder_number', (select bidder_number from public.auction_bidders where id = p_bidder),
    'total', c.total_due,
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('method', method, 'amount', amount, 'reference', reference)), '[]'::jsonb)
                   from public.auction_payments where checkout_id = c.id),
    'quilts_delivered', (select count(*) from public.auction_deliveries where checkout_id = c.id and delivered_at is not null)));
  delete from public.auction_checkouts where id = c.id;   -- payments and deliveries go with it
end $$;
revoke all on function public.auction_cancel_checkout(uuid) from public, anon;
grant execute on function public.auction_cancel_checkout(uuid) to authenticated;

create or replace function public.auction_bidder_number()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.has_card then
    if not exists (select 1 from public.auction_cards where year = new.year and card_number = new.bidder_number) then
      raise exception 'Card number not recognised. Scan the card or check the number.';
    end if;
  elsif new.bidder_number is null then
    -- Clear Practice Data empties every number first, then numbers the kept bidders again.
    if coalesce(current_setting('auction.keep_null', true), '') <> 'on' then
      new.bidder_number := public.auction_next_number(new.year, 'bidder');
    end if;
  end if;
  return new;
end $$;

create or replace function public.auction_clear_practice(p_year int, p_keep_contacts boolean, p_phrase text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  if p_year is distinct from public.auction_year() then raise exception 'Only the current auction can be cleared.'; end if;
  if p_phrase is distinct from 'RESET' then raise exception 'Type RESET in capital letters to confirm.'; end if;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null where year = p_year;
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

-- ---------- Reset the Site ----------
create or replace function public.auction_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_first int;
begin
  delete from public.auction_checkouts where true;
  delete from public.auction_bids where true;
  delete from public.auction_quilts where true;
  delete from public.auction_cards where true;
  delete from public.auction_bidders where true;
  delete from public.auction_volunteers where true;
  select min(year) into v_first from public.auction_events;
  delete from public.auction_events where year <> v_first;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null where true;
  return new;
end $$;
drop trigger if exists auction_after_site_reset on public.site_log;
create trigger auction_after_site_reset after insert on public.site_log
  for each row when (new.action = 'site reset') execute function public.auction_after_site_reset();

commit;
