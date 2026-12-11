-- 105-access-check-fixes.sql  (access check of 2026-12-10)
-- Run once in the Supabase SQL editor, after 104. Safe to run again.
-- The result shown after it runs lists the role holders whose role is now paused.
--
--   1. Only the Superuser can change which sign-in account a member record belongs to, and only the
--      Superuser (or the person) can change the email of an Administrator or Superuser record.
--   2. (Turning off public sign-up is a dashboard setting, not part of this file.)
--   3. Accepted members can open locked workshop handouts.
--   4. Every role except Superuser and Administrator needs a current membership (active or grace).
--      The role stays assigned and works again as soon as the membership is renewed.

begin;

-- ---------------------------------------------------------------------
-- 1. Protect sign-in links and officers' email addresses
-- ---------------------------------------------------------------------
-- The Membership Chair cannot see who holds Superuser or Administrator, so the guard asks this.
create or replace function public._member_is_officer(p_member uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select (public.is_admin() or public.has_role('membership_chair'))
     and exists (select 1 from public.member_roles
                  where member_id = p_member and role_key in ('superuser', 'administrator'))
$$;
revoke all on function public._member_is_officer(uuid) from public, anon;
grant execute on function public._member_is_officer(uuid) to authenticated;

create or replace function public.members_guard()
returns trigger language plpgsql as $$
begin
  new.email := lower(btrim(new.email));
  new.updated_at := now();
  if current_user in ('anon', 'authenticated') then
    if not (public.is_admin() or public.has_role('membership_chair')) then
      if tg_op = 'INSERT' then
        raise exception 'Only the Membership Chair, an Administrator or the Superuser can add members.';
      end if;
      if old.auth_user_id is distinct from auth.uid() then
        raise exception 'You can change only your own record.';
      end if;
      if new.id              is distinct from old.id
         or new.auth_user_id    is distinct from old.auth_user_id
         or new.email           is distinct from old.email
         or new.membership_type is distinct from old.membership_type
         or new.member_since    is distinct from old.member_since
         or new.paid_through_year is distinct from old.paid_through_year
         or new.import_batch_id is distinct from old.import_batch_id then
        raise exception 'You can change your contact details, but not your membership record. Ask the Membership Chair.';
      end if;
    end if;
    if not public.is_superuser() then
      if tg_op = 'INSERT' then
        new.auth_user_id := null;   -- the next trigger links an existing account by email
      else
        if new.id is distinct from old.id or new.auth_user_id is distinct from old.auth_user_id then
          raise exception 'Only the Superuser can change which sign-in account a member record belongs to.';
        end if;
        if new.email is distinct from old.email
           and old.auth_user_id is distinct from auth.uid()
           and public._member_is_officer(old.id) then
          raise exception 'Only the Superuser can change the email address of an Administrator or Superuser.';
        end if;
      end if;
    end if;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------
-- 3. Workshop handouts: compare the month with the FILE's folder
--    (before, "name" meant the registrant's name)
-- ---------------------------------------------------------------------
drop policy if exists wm_files_select on storage.objects;
create policy wm_files_select on storage.objects for select to authenticated
  using (bucket_id = 'workshop-materials' and (
    public.can_edit_programs() or public.can_manage_workshops()
    or exists (select 1 from public.workshop_registrations r
               where r.member_id = public.current_member_id() and r.status = 'accepted'
                 and r.month_id::text = split_part(storage.objects.name, '/', 1))
  ));

-- ---------------------------------------------------------------------
-- 4. Roles need a current membership (Superuser and Administrator excepted)
-- ---------------------------------------------------------------------
create or replace function public.has_role(p_role text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1
    from public.member_roles mr
    join public.members m on m.id = mr.member_id
    where m.auth_user_id = auth.uid() and mr.role_key = p_role
      and (p_role in ('superuser', 'administrator')
           or public.membership_status(m.paid_through_year) in ('active', 'grace'))
  )
$$;

create or replace function public.is_board_member()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or (public.can_see_members_area() and exists (
    select 1
    from public.member_roles mr
    join public.roles r on r.role_key = mr.role_key
    where mr.member_id = public.current_member_id() and r.is_board
  ))
$$;

create or replace function public.can_post_whats_new()
returns boolean language sql stable security definer set search_path = public as $$
  select public.can_see_members_area() and exists (
    select 1 from public.member_roles mr
    where mr.member_id = public.current_member_id()
  )
$$;

-- A person whose role is paused no longer receives it, so the pages hide that role's tools.
-- Administrators still see every assignment.
drop policy if exists member_roles_select on public.member_roles;
create policy member_roles_select on public.member_roles for select to authenticated
  using ((member_id = public.current_member_id()
          and (role_key in ('superuser', 'administrator') or public.can_see_members_area()))
         or public.is_admin());

commit;

-- Role holders whose role is paused now (no current membership):
select m.first_name, m.last_name, r.label as role, m.paid_through_year
  from public.member_roles mr
  join public.members m on m.id = mr.member_id
  join public.roles r on r.role_key = mr.role_key
 where mr.role_key not in ('superuser', 'administrator')
   and public.membership_status(m.paid_through_year) not in ('active', 'grace')
 order by m.last_name, m.first_name, r.sort_order;
