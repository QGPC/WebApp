-- =====================================================================
-- 113-speaker-contacts.sql  (run once in the Supabase SQL editor, after 112; safe to run twice)
-- Speaker contact information (address, phone) and speaker contracts, for each month's
-- program and workshop.
--   Kept in their own tables, NOT in program_months: a published month is readable by everyone.
--   See them:           Program Chair, Vice President, Administrators, Superuser.
--   Add/change/delete:  Program Chair, Administrators, Superuser (can_edit_programs()).
--   Other members and visitors cannot see any of it.
-- Deleting a month deletes its rows here. Reset the Site clears them with the programs.
--
-- WHAT THIS ADDS (for the backup list): tables speaker_contacts, speaker_contracts (backups pick
-- them up by themselves); private Storage bucket speaker-contracts.
-- =====================================================================

begin;

create or replace function public.can_view_speakers()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.can_edit_programs()
     or (public.can_see_members_area() and public.has_role('vice_president')), false)
$$;
revoke all on function public.can_view_speakers() from public, anon;
grant execute on function public.can_view_speakers() to authenticated;

create table if not exists public.speaker_contacts (
  month_on   date not null references public.program_months (month_on) on delete cascade,
  kind       text not null check (kind in ('program', 'workshop')),
  name       text not null default '' check (length(name) <= 120),
  address    text not null default '' check (length(address) <= 400),
  phone      text not null default '' check (length(phone) <= 40),
  updated_at timestamptz not null default now(),
  primary key (month_on, kind)
);

drop trigger if exists speaker_contacts_updated on public.speaker_contacts;
create trigger speaker_contacts_updated before update on public.speaker_contacts
  for each row execute function public.set_updated_at();

create table if not exists public.speaker_contracts (
  id         uuid primary key default gen_random_uuid(),
  month_on   date not null references public.program_months (month_on) on delete cascade,
  kind       text not null check (kind in ('program', 'workshop')),
  file_name  text not null check (length(file_name) between 1 and 255),
  path       text not null unique,
  bytes      int  check (bytes is null or bytes >= 0),
  created_at timestamptz not null default now()
);
create index if not exists speaker_contracts_by_month on public.speaker_contracts (month_on, kind);

alter table public.speaker_contacts  enable row level security;
alter table public.speaker_contracts enable row level security;
revoke all on public.speaker_contacts, public.speaker_contracts from anon, authenticated;
grant select, insert, update, delete on public.speaker_contacts  to authenticated;
grant select, insert, delete         on public.speaker_contracts to authenticated;

drop policy if exists spk_contacts_read on public.speaker_contacts;
create policy spk_contacts_read on public.speaker_contacts
  for select to authenticated using (public.can_view_speakers());
drop policy if exists spk_contacts_add on public.speaker_contacts;
create policy spk_contacts_add on public.speaker_contacts
  for insert to authenticated with check (public.can_edit_programs());
drop policy if exists spk_contacts_change on public.speaker_contacts;
create policy spk_contacts_change on public.speaker_contacts
  for update to authenticated using (public.can_edit_programs()) with check (public.can_edit_programs());
drop policy if exists spk_contacts_remove on public.speaker_contacts;
create policy spk_contacts_remove on public.speaker_contacts
  for delete to authenticated using (public.can_edit_programs());

drop policy if exists spk_contracts_read on public.speaker_contracts;
create policy spk_contracts_read on public.speaker_contracts
  for select to authenticated using (public.can_view_speakers());
drop policy if exists spk_contracts_add on public.speaker_contracts;
create policy spk_contracts_add on public.speaker_contracts
  for insert to authenticated with check (public.can_edit_programs());
drop policy if exists spk_contracts_remove on public.speaker_contracts;
create policy spk_contracts_remove on public.speaker_contracts
  for delete to authenticated using (public.can_edit_programs());

-- ---------- the files (private bucket): PDF, JPG or PNG, 10 MB at most ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('speaker-contracts', 'speaker-contracts', false, 10485760, array['application/pdf','image/jpeg','image/png'])
on conflict (id) do update
  set public = false, file_size_limit = 10485760, allowed_mime_types = array['application/pdf','image/jpeg','image/png'];

drop policy if exists spk_files_read on storage.objects;
create policy spk_files_read on storage.objects
  for select to authenticated using (bucket_id = 'speaker-contracts' and public.can_view_speakers());
drop policy if exists spk_files_add on storage.objects;
create policy spk_files_add on storage.objects
  for insert to authenticated with check (bucket_id = 'speaker-contracts' and public.can_edit_programs());
drop policy if exists spk_files_change on storage.objects;
create policy spk_files_change on storage.objects
  for update to authenticated
  using (bucket_id = 'speaker-contracts' and public.is_superuser())
  with check (bucket_id = 'speaker-contracts' and public.is_superuser());
drop policy if exists spk_files_remove on storage.objects;
create policy spk_files_remove on storage.objects
  for delete to authenticated using (bucket_id = 'speaker-contracts' and public.can_edit_programs());

commit;
