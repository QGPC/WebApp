-- Run in the Supabase SQL editor, once, after 100. Run it BEFORE pushing.
-- Auction Committee members can keep their own personal To-Do items, as Board members already can.
-- Owner only on the site. It does not let them see the Board To-Do List.
-- Someone who leaves the committee keeps their items, hidden until they hold a position or role again.
-- Safe to run twice. If 73 is ever run again, run this file again afterward.

begin;

create or replace function public.can_keep_own_todos()
returns boolean language sql stable security definer set search_path = public as $$
  select public.can_see_todos() or cardinality(public.auction_my_positions()) > 0
$$;
revoke all on function public.can_keep_own_todos() from public, anon;
grant execute on function public.can_keep_own_todos() to authenticated;

drop policy if exists pt_own on public.personal_todos;
create policy pt_own on public.personal_todos for all to authenticated
  using (member_id = public.current_member_id() and public.can_keep_own_todos())
  with check (member_id = public.current_member_id() and public.can_keep_own_todos());

commit;
