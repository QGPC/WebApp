-- =====================================================================
-- 111-asset-manager.sql  (run once in the Supabase SQL editor, after 110; safe to run twice)
-- The Asset Manager: a Board role, and the Guild's list of assets.
--   Asset Manager, Administrators, Superuser: see, add, change and delete assets.
--   Nobody else can see the list (it is not shown to other members or to visitors).
--   Each asset has a name, an asset number (never used twice), a quantity, a current location,
--   a QR code (the page draws the picture; the table keeps the link it points to),
--   a disposition and a note.
--   The Asset Manager is a Board role: it counts for the Board section, board calendar,
--   attendance and quorum, and the Board To-Do List, like the other Committee chairs.
-- Not cleared by Reset the Site (the list is real Guild property, not test activity).
--
-- WHAT THIS ADDS (for the backup list): table assets (backups pick it up by themselves);
-- role asset_manager.
-- If 72, 75, 78 or 89 is ever run again, run this file after it only if the Asset Manager
-- is no longer marked as a Board role on the Roles page.
-- =====================================================================

begin;

-- ---------- role ----------
insert into public.roles (role_key, label, sort_order, is_board)
values ('asset_manager', 'Asset Manager', 44, true)
on conflict (role_key) do update set label = excluded.label, sort_order = excluded.sort_order, is_board = true;

-- ---------- who may use the list ----------
create or replace function public.asset_is_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.is_admin() or (public.can_see_members_area() and public.has_role('asset_manager')), false)
$$;
revoke all on function public.asset_is_manager() from public, anon;
grant execute on function public.asset_is_manager() to authenticated;

-- ---------- table ----------
create table if not exists public.assets (
  id               uuid primary key default gen_random_uuid(),
  asset_name       text not null check (length(btrim(asset_name)) between 1 and 120),
  asset_number     text not null check (length(btrim(asset_number)) between 1 and 40),
  quantity         int  not null default 1 check (quantity between 0 and 100000),
  current_location text not null default '' check (length(current_location) <= 160),
  qr_code          text not null check (length(qr_code) between 1 and 200),
  disposition      text not null default 'In use'
                   check (disposition in ('In use', 'In storage', 'On loan', 'Needs repair', 'Sold', 'Donated', 'Discarded', 'Lost')),
  note             text not null default '' check (length(note) <= 1000),
  created_by       uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

-- One asset number, once (capitals and spaces at the ends do not make a new number).
create unique index if not exists assets_number_unique on public.assets (lower(btrim(asset_number)));
create index if not exists assets_name on public.assets (lower(asset_name));

drop trigger if exists assets_updated on public.assets;
create trigger assets_updated before update on public.assets
  for each row execute function public.set_updated_at();

-- ---------- row rules ----------
alter table public.assets enable row level security;
revoke all on public.assets from anon, authenticated;
grant select, insert, update, delete on public.assets to authenticated;

drop policy if exists assets_read on public.assets;
create policy assets_read on public.assets for select to authenticated using (public.asset_is_manager());
drop policy if exists assets_add on public.assets;
create policy assets_add on public.assets for insert to authenticated with check (public.asset_is_manager());
drop policy if exists assets_change on public.assets;
create policy assets_change on public.assets for update to authenticated
  using (public.asset_is_manager()) with check (public.asset_is_manager());
drop policy if exists assets_remove on public.assets;
create policy assets_remove on public.assets for delete to authenticated using (public.asset_is_manager());

commit;
