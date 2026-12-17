-- =====================================================================
-- 115-speaker-contact-log.sql  (run once in the Supabase SQL editor, after 114; safe to run twice)
-- The Vice President's contact log: dated notes, by month, about contacts with the speaker.
--   See, add, change, delete: Vice President, Administrators, Superuser. Nobody else.
--   The date and time are set by the database when the note is added and cannot be changed.
--   Notes are not tied to the program record, so deleting a month in Program Planning keeps them.
-- Reset the Site clears the notes (they are test activity until go-live).
--
-- WHAT THIS ADDS (for the backup list): table speaker_contact_log (backups pick it up by itself).
-- =====================================================================

begin;

create or replace function public.can_use_contact_log()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.is_admin()
     or (public.can_see_members_area() and public.has_role('vice_president')), false)
$$;
revoke all on function public.can_use_contact_log() from public, anon;
grant execute on function public.can_use_contact_log() to authenticated;

create table if not exists public.speaker_contact_log (
  id         uuid primary key default gen_random_uuid(),
  month_on   date not null check (extract(day from month_on) = 1),
  note       text not null check (length(btrim(note)) between 1 and 5000),
  created_at timestamptz not null default now()
);
create index if not exists speaker_contact_log_by_month on public.speaker_contact_log (month_on, created_at);

alter table public.speaker_contact_log enable row level security;
revoke all on public.speaker_contact_log from anon, authenticated;
-- only month and note can be written from the website; created_at stays as the database set it
grant select, delete on public.speaker_contact_log to authenticated;
grant insert (month_on, note) on public.speaker_contact_log to authenticated;
grant update (note) on public.speaker_contact_log to authenticated;

drop policy if exists spk_log_read on public.speaker_contact_log;
create policy spk_log_read on public.speaker_contact_log
  for select to authenticated using (public.can_use_contact_log());
drop policy if exists spk_log_add on public.speaker_contact_log;
create policy spk_log_add on public.speaker_contact_log
  for insert to authenticated with check (public.can_use_contact_log());
drop policy if exists spk_log_change on public.speaker_contact_log;
create policy spk_log_change on public.speaker_contact_log
  for update to authenticated using (public.can_use_contact_log()) with check (public.can_use_contact_log());
drop policy if exists spk_log_remove on public.speaker_contact_log;
create policy spk_log_remove on public.speaker_contact_log
  for delete to authenticated using (public.can_use_contact_log());

create or replace function public.contact_log_after_site_reset()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  delete from public.speaker_contact_log where true;
  return new;
end $$;
drop trigger if exists contact_log_after_site_reset on public.site_log;
create trigger contact_log_after_site_reset after insert on public.site_log
  for each row when (new.action = 'site reset') execute function public.contact_log_after_site_reset();

commit;
