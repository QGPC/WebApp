-- 119: the coordinator decides whether the Beginner's Piecing Class tile shows.
-- The tile shows when (the switch is on AND there is room in the class or waitlist),
-- or for a person already signed up for an active class. Safe to run twice. Run after 118.
begin;

alter table public.class_info add column if not exists show_tile boolean not null default false;

-- What this person should see: the class tile, and the class sign-in button on the visitor page.
-- (A class student who is not a member is recognised by the page from their class sign-in.)
create or replace function public.class_tile()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tile',
      (i.show_tile and not public._class_over() and (r.spots > 0 or r.wspots > 0))
      or public.class_member_open()
      or (not public._class_over() and exists (
            select 1 from public.class_students s
              join public.members m on m.id = public.current_member_id()
             where s.ended_on is null and (s.member_id = m.id or lower(s.email) = lower(m.email)))),
    -- the sign-in button stays while anyone accepted still has access, or they could not get in
    'signin', exists (select 1 from public.class_students s where public._class_open(s.status, s.ended_on, s.access_until)))
    from public.class_info i, public._class_room() r where i.id = 1
$$;
revoke all on function public.class_tile() from public;
grant execute on function public.class_tile() to anon, authenticated;

-- a new class starts with the tile off, until the coordinator has set it up
create or replace function public.class_tile_off()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.class_info set show_tile = false where id = 1;
  return new;
end $$;
revoke all on function public.class_tile_off() from public, anon, authenticated;
drop trigger if exists class_tile_off on public.class_history;
create trigger class_tile_off after insert on public.class_history
  for each row execute function public.class_tile_off();

-- a site reset turns it off too
drop trigger if exists class_tile_off_reset on public.site_log;
create trigger class_tile_off_reset after insert on public.site_log
  for each row when (new.action = 'site reset') execute function public.class_tile_off();

commit;
