-- 94-auction-undo-delivery.sql  (run once in the Supabase SQL editor, after 93; safe to run twice)
-- Delivery volunteers can take back a "delivered" mark made by mistake. Each use is written to the site log.

begin;

create or replace function public.auction_undo_delivery(p_bidder uuid, p_quilt_number int)
returns boolean language plpgsql security definer set search_path = public as $$
declare y int := public.auction_year();
begin
  if not public.auction_can(y, 'delivery') then raise exception 'not allowed'; end if;
  update public.auction_deliveries d set delivered_at = null
    from public.auction_checkouts c, public.auction_quilts q
   where d.checkout_id = c.id and c.bidder_id = p_bidder and c.year = y
     and q.id = d.quilt_id and q.quilt_number = p_quilt_number and d.delivered_at is not null;
  if not found then return false; end if;
  insert into public.site_log (actor_member_id, action, details)
  values (public.current_member_id(), 'auction delivery undone', jsonb_build_object(
    'year', y,
    'bidder_number', (select bidder_number from public.auction_bidders where id = p_bidder),
    'quilt_number', p_quilt_number));
  return true;
end $$;

revoke all on function public.auction_undo_delivery(uuid, int) from public, anon;
grant execute on function public.auction_undo_delivery(uuid, int) to authenticated;

commit;
