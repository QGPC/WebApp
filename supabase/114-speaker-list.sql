-- =====================================================================
-- 114-speaker-list.sql  (run once in the Supabase SQL editor, after 113; safe to run twice)
-- Run this BEFORE pushing the pages that go with it.
--   * Adds an email address to the speaker contact information.
--   * speaker_list(): the speakers from every planned month (drafts included), for the
--     Speakers and Contracts page. It gives only month, names, titles and draft/published,
--     and only to the people who may see speakers (can_view_speakers()); no costs or other
--     draft details. Address, email, phone and contracts still come from their own tables.
-- =====================================================================

begin;

alter table public.speaker_contacts
  add column if not exists email text not null default '' check (length(email) <= 254);

create or replace function public.speaker_list()
returns table (month_on date, kind text, name text, title text, same_speaker boolean, status text)
language sql stable security definer set search_path = public as $$
  select p.month_on, 'program', coalesce(btrim(p.prog_speaker), ''), coalesce(btrim(p.prog_title), ''), false, p.status
    from public.program_months p
   where public.can_view_speakers()
     and (coalesce(btrim(p.prog_speaker), '') <> '' or coalesce(btrim(p.prog_title), '') <> '')
  union all
  select p.month_on, 'workshop',
         coalesce(btrim(case when p.ws_same then p.prog_speaker else p.ws_speaker end), ''),
         coalesce(btrim(p.ws_title), ''), p.ws_same, p.status
    from public.program_months p
   where public.can_view_speakers() and p.has_workshop
$$;
revoke all on function public.speaker_list() from public, anon;
grant execute on function public.speaker_list() to authenticated;

commit;
