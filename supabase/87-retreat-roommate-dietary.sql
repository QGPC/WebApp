-- 87-retreat-roommate-dietary.sql  (run once in the Supabase SQL editor, after 86; safe to run twice)
-- The single "note to the Retreats Chair" becomes two: Roommate Requests and Dietary Needs.
--   * retreat_registrations gains roommate_request and dietary_needs (500 characters each).
--   * The old note column is kept so nothing already typed is lost; the pages no longer ask for it.
--   * retreat_register() takes the two new values in place of the note.
-- If 85 or 86 is ever run again, run this again after it.
-- Nothing to add to backup or reset: these are columns on a table already covered.

begin;

alter table public.retreat_registrations
  add column if not exists roommate_request text check (length(roommate_request) <= 500),
  add column if not exists dietary_needs    text check (length(dietary_needs) <= 500);
grant update (roommate_request, dietary_needs) on public.retreat_registrations to authenticated;

-- as in 85, plus the two new columns
create or replace function public.retreat_registrations_stamp()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.name  := btrim(new.name);
  new.email := lower(btrim(new.email));
  new.phone := nullif(btrim(coalesce(new.phone, '')), '');
  new.note  := nullif(btrim(coalesce(new.note, '')), '');
  new.roommate_request := nullif(btrim(coalesce(new.roommate_request, '')), '');
  new.dietary_needs    := nullif(btrim(coalesce(new.dietary_needs, '')), '');
  new.updated_at := now();
  return new;
end $$;

-- the version that took a note (85, 86) goes, so there is only one retreat_register()
drop function if exists public.retreat_register(uuid, uuid, text, text, text);

create or replace function public.retreat_register(
  p_retreat uuid,
  p_member uuid default null,      -- null = the person signed in
  p_email text default null,       -- blank = the email on the member record
  p_phone text default null,
  p_roommate text default null,
  p_dietary text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_me    uuid := public.current_member_id();
  v_who   uuid := coalesce(p_member, public.current_member_id());
  v_chair boolean := coalesce(public.can_manage_retreats(), false);
  mem     public.members%rowtype;
  r       public.retreats%rowtype;
  v_email text;
  v_id    uuid;
begin
  if v_me is null then raise exception 'not allowed'; end if;
  if v_who <> v_me and not v_chair then raise exception 'not allowed'; end if;
  if not v_chair and not coalesce(public.can_see_members_area(), false) then raise exception 'not allowed'; end if;

  select * into r from public.retreats where id = p_retreat;
  if not found then raise exception 'That retreat is no longer listed.'; end if;
  if not v_chair and (now() at time zone 'America/Chicago')::date > r.starts_on then
    raise exception 'Registration for this retreat is closed.';
  end if;

  select * into mem from public.members where id = v_who;
  if not found then raise exception 'Please choose a member.'; end if;
  if v_who <> v_me and public.membership_status(mem.paid_through_year) not in ('active', 'grace') then
    raise exception 'That person is not a current member.';
  end if;

  v_email := coalesce(nullif(btrim(coalesce(p_email, '')), ''), mem.email);
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'Please type a valid email address.';
  end if;

  begin
    insert into public.retreat_registrations (retreat_id, member_id, name, email, phone, roommate_request, dietary_needs, added_by, seen_by_chair)
    values (p_retreat, v_who, btrim(mem.first_name || ' ' || mem.last_name), v_email,
            case when p_phone is null then mem.cell_phone else p_phone end, p_roommate, p_dietary, v_me, v_who <> v_me)
    returning id into v_id;
  exception when unique_violation then
    raise exception 'That member is already registered for this retreat.';
  end;
  return v_id;
end $$;
revoke all on function public.retreat_register(uuid, uuid, text, text, text, text) from public, anon;
grant execute on function public.retreat_register(uuid, uuid, text, text, text, text) to authenticated;

commit;
