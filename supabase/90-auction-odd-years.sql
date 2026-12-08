-- 90-auction-odd-years.sql  (run once in the Supabase SQL editor, after 89; safe to run twice)
-- Auctions are held in odd years: the only year that can be started is the next odd year (2027, then 2029).
-- If 89 is ever run again, run this again after it.

drop policy if exists p_insert on public.auction_events;
create policy p_insert on public.auction_events for insert to authenticated
  with check (public.auction_manager()
    and year = public.auction_year() + case when public.auction_year() % 2 = 1 then 2 else 1 end);
