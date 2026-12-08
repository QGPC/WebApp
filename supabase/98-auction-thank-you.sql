-- Run in the Supabase SQL editor, once, after 97. Run it BEFORE pushing auction-review.html.
-- When a donated quilt is accepted, the reviewer's page sends the donor a private message of thanks.
-- It follows the normal private message rules. One thank-you for each donation.
-- BACKUP LIST ADDITION: column auction_donations.thanked_at (backups pick it up by themselves).
-- Safe to run twice.

begin;

alter table public.auction_donations add column if not exists thanked_at timestamptz;

-- returns 'sent', 'self' (your own quilt), 'unavailable' (the donor cannot receive it) or 'failed'
create or replace function public.auction_thank(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  d public.auction_donations%rowtype;
  me uuid := public.current_member_id();
begin
  if not public.auction_can(public.auction_year(), 'quilt') then raise exception 'not allowed'; end if;
  select * into d from public.auction_donations where id = p_id and year = public.auction_year() for update;
  if not found or d.status <> 'accepted' then raise exception 'This quilt has not been accepted.'; end if;
  if d.thanked_at is not null then return 'sent'; end if;
  if d.member_id = me then return 'self'; end if;
  begin
    perform public.start_conversation(array[d.member_id], null,
      'Thank you for the donation of your quilt ''' || d.name || ''' to the auction. Your support is appreciated!');
  exception when others then
    return case when sqlerrm like '%cannot receive private messages%' then 'unavailable' else 'failed' end;
  end;
  update public.auction_donations set thanked_at = now() where id = p_id;
  return 'sent';
end $$;

revoke all on function public.auction_thank(uuid) from public, anon;
grant execute on function public.auction_thank(uuid) to authenticated;

commit;
