-- =====================================================================
-- 117-speaker-website.sql  (run once in the Supabase SQL editor, after 116; safe to run twice)
-- Run this BEFORE pushing the pages that go with it.
--   * Adds a website for a workshop speaker who is different from the program speaker.
--   * speaker_list() also returns the speaker's website. The program speaker's comes from
--     the website already entered in Program Planning (program_months.prog_site).
-- =====================================================================

begin;

alter table public.speaker_contacts
  add column if not exists website text not null default '' check (length(website) <= 310);

drop function if exists public.speaker_list();
create function public.speaker_list()
returns table (month_on date, kind text, name text, title text, same_speaker boolean, status text, website text)
language sql stable security definer set search_path = public as $$
  select p.month_on, 'program', coalesce(btrim(p.prog_speaker), ''), coalesce(btrim(p.prog_title), ''), false, p.status,
         coalesce(btrim(p.prog_site), '')
    from public.program_months p
   where public.can_view_speakers()
     and (coalesce(btrim(p.prog_speaker), '') <> '' or coalesce(btrim(p.prog_title), '') <> '')
  union all
  select p.month_on, 'workshop',
         coalesce(btrim(case when p.ws_same then p.prog_speaker else p.ws_speaker end), ''),
         coalesce(btrim(p.ws_title), ''), p.ws_same, p.status,
         case when p.ws_same then '' else coalesce((select c.website from public.speaker_contacts c
           where c.month_on = p.month_on and c.kind = 'workshop'), '') end
    from public.program_months p
   where public.can_view_speakers() and p.has_workshop
$$;
revoke all on function public.speaker_list() from public, anon;
grant execute on function public.speaker_list() to authenticated;

commit;
