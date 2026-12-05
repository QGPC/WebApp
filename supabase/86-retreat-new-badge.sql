-- 86-retreat-new-badge.sql  (run once in the Supabase SQL editor, after 85; safe to run twice)
-- A count of new retreat registrations for the Retreats Chair.
--   * retreat_registrations.seen_by_chair : false until someone on the chair's page chooses "Mark as seen".
--   * A member who registers themselves is new; a registration added for someone by another person is already seen.
--   * Only those who may change registrations (Chair, Administrators, Superuser: policy rr_update in 85) can mark them.
-- If 85 is ever run again, run this again after it.
-- Nothing to add to backup or reset: this is a column on a table already covered.

begin;

alter table public.retreat_registrations add column if not exists seen_by_chair boolean not null default false;
grant update (seen_by_chair) on public.retreat_registrations to authenticated;

-- as in 85, except that it also sets seen_by_chair
create or replace function public.retreat_register(
  p_retreat uuid,
  p_member uuid default null,      -- null = the person signed in
  p_email text default null,       -- blank = the email on the member record
  p_phone text default null,
  p_note text default null)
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
    insert into public.retreat_registrations (retreat_id, member_id, name, email, phone, note, added_by, seen_by_chair)
    values (p_retreat, v_who, btrim(mem.first_name || ' ' || mem.last_name), v_email,
            case when p_phone is null then mem.cell_phone else p_phone end, p_note, v_me, v_who <> v_me)
    returning id into v_id;
  exception when unique_violation then
    raise exception 'That member is already registered for this retreat.';
  end;
  return v_id;
end $$;
revoke all on function public.retreat_register(uuid, uuid, text, text, text) from public, anon;
grant execute on function public.retreat_register(uuid, uuid, text, text, text) to authenticated;

commit;
