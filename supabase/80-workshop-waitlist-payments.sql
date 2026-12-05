-- =====================================================================
-- 80-workshop-waitlist-payments.sql  (run once in the Supabase SQL editor; safe to run twice)
-- Recording a payment and giving someone a spot are now handled separately.
--
-- Replaces workshop_mark_paid (same name and arguments; no new tables or columns):
--   not paid, a spot is open    -> records the payment, status waiting (holds a spot)
--   not paid, workshop is full  -> records the payment, status stays waitlist (paid)
--   paid, on the waitlist       -> takes an open spot (status waiting) and KEEPS the
--                                  method, check number and date already on file;
--                                  refused while the workshop is full
-- The sign-up date is never changed, so waitlist order is kept.
-- It also locks the month, as workshop_chair_add does, so two people cannot both
-- take the last spot.
--
-- Run this FIRST, then push the new pages. If 22, 23 or 24 is ever rerun, run this again.
-- =====================================================================

create or replace function public.workshop_mark_paid(p_id uuid, p_method text, p_ref text default null)
returns text language plpgsql security definer set search_path = public as $$
declare r public.workshop_registrations%rowtype; m public.program_months%rowtype;
        v_method text := lower(btrim(coalesce(p_method, '')));
        v_month uuid; v_full boolean; v_status text;
begin
  if not public.can_manage_workshops() then raise exception 'not allowed'; end if;
  select month_id into v_month from public.workshop_registrations where id = p_id;
  if not found then raise exception 'No such registration.'; end if;
  -- Month first, then the registration (one order everywhere).
  select * into m from public.program_months where id = v_month for update;
  select * into r from public.workshop_registrations where id = p_id for update;
  if not found then raise exception 'No such registration.'; end if;
  if r.status = 'cancelled' then raise exception 'That registration was cancelled.'; end if;
  if r.status in ('waiting', 'accepted') then return r.status; end if;
  v_full := m.ws_spots is not null and public.workshop_held(r.month_id) >= m.ws_spots;

  if r.paid then
    if v_full then raise exception 'The workshop is full.'; end if;
    update public.workshop_registrations set status = 'waiting' where id = p_id;
    return 'waiting';
  end if;

  if v_method not in ('cash', 'check', 'online') then raise exception 'Please choose how it was paid.'; end if;
  v_status := case when v_full then 'waitlist' else 'waiting' end;
  update public.workshop_registrations
     set paid = true, paid_at = coalesce(paid_at, now()), status = v_status,
         pay_method = v_method, pay_ref = nullif(btrim(coalesce(p_ref, '')), '')
   where id = p_id;
  return v_status;
end $$;
grant execute on function public.workshop_mark_paid(uuid, text, text) to authenticated;
