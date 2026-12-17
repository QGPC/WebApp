-- =====================================================================
-- 101-stars-receiving-person.sql  (run once in the Supabase SQL editor)
-- Stars and Stitches Statistics: a quilt given out is logged to a person and
-- a service branch, one quilt per entry, in place of an organization.
-- Names stay in stars_log_out, which only the Stars and Stitches Chair,
-- Administrators and the Superuser can read. The public page gets totals only.
-- Entries logged earlier keep their organization. Safe to run twice.
-- =====================================================================
begin;

alter table public.stars_log_out add column if not exists recipient text;
alter table public.stars_log_out add column if not exists branch    text;
alter table public.stars_log_out alter column org_label drop not null;

alter table public.stars_log_out drop constraint if exists stars_log_out_who;
alter table public.stars_log_out add constraint stars_log_out_who check (
  case when recipient is null
       then org_label is not null and branch is null
       else length(btrim(recipient)) > 0 and n = 1 and branch is not null
            and branch in ('Army', 'Marine Corps', 'Navy', 'Air Force', 'Space Force', 'Coast Guard', 'National Guard')
  end);

-- Same as before, except "other organizations" no longer counts quilts given to a person.
create or replace function public.stars_public_stats()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  today date := public.guild_today();
  y int := extract(year from public.guild_today());
  m int := extract(month from public.guild_today());
  ys date := make_date(extract(year from public.guild_today())::int, 1, 1);
  ms date := make_date(extract(year from public.guild_today())::int, extract(month from public.guild_today())::int, 1);
  orgs jsonb; other_n int;
begin
  select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'given', coalesce(g.n, 0)) order by o.sort_order), '[]'::jsonb)
    into orgs
  from public.stars_orgs o
  left join (select org_id, sum(n)::int n from public.stars_log_out
              where given_on >= ys and given_on <= today and org_id is not null group by org_id) g on g.org_id = o.id;
  select coalesce(sum(n), 0)::int into other_n from public.stars_log_out
   where given_on >= ys and given_on <= today and org_id is null and recipient is null;
  return jsonb_build_object(
    'as_of', today, 'year', y, 'month', m,
    'month_in',  (select coalesce(sum(n), 0)::int from public.stars_log_in  where received_on >= ms and received_on <= today),
    'month_out', (select coalesce(sum(n), 0)::int from public.stars_log_out where given_on    >= ms and given_on    <= today),
    'ytd_in',    (select coalesce(sum(n), 0)::int from public.stars_log_in  where received_on >= ys and received_on <= today),
    'ytd_out',   (select coalesce(sum(n), 0)::int from public.stars_log_out where given_on    >= ys and given_on    <= today),
    'orgs', orgs, 'other_given', other_n);
end $$;

commit;
notify pgrst, 'reload schema';
