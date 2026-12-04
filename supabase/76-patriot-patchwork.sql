-- =====================================================================
-- 76-patriot-patchwork.sql  (run once in the Supabase SQL editor, after 75)
-- Patriot Patchwork: a second outreach program that works like Comfort Quilts
-- but has its own tables, files, permissions and Chair role. Nothing belonging
-- to Comfort Quilts is changed. Also replaces the two Reset the Site functions
-- so they include Patriot Patchwork.
-- Safe to run twice. If 38, 75 or an earlier reset script is ever run again,
-- run this after it.
--
-- WHAT THIS ADDS (for the backup list): role patriot_patchwork_chair; tables
-- patriot_settings, patriot_sizes, patriot_orgs, patriot_patterns,
-- patriot_kit_claims, patriot_quilts_needing_work, patriot_log_in,
-- patriot_log_out, patriot_year_start; private Storage bucket patriot-patterns.
-- =====================================================================

begin;

-- The new committee chair. A Board role like the other chairs.
insert into public.roles (role_key, label, sort_order, is_board)
values ('patriot_patchwork_chair', 'Patriot Patchwork Chair', 33, true)
on conflict (role_key) do update
  set label = excluded.label, sort_order = excluded.sort_order, is_board = true;

create or replace function public.can_manage_patriot()
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_admin() or public.has_role('patriot_patchwork_chair')
$$;

-- ---------------------------------------------------------------------
-- Page text, sizes, organizations (everyone reads)
-- ---------------------------------------------------------------------
create table if not exists public.patriot_settings (
  id         boolean primary key default true check (id),   -- one row only
  intro      text not null default '',
  drop_off   text not null default '',
  needs      jsonb not null default '[]'::jsonb,            -- list of short text lines
  updated_at timestamptz not null default now()
);
insert into public.patriot_settings (id, intro, drop_off)
values (true,
  'Patriot Patchwork is one of our Guild''s outreach programs. Anyone is welcome to help.',
  'Bring finished quilts to any Guild meeting, or contact the Patriot Patchwork Chair.')
on conflict (id) do nothing;

create table if not exists public.patriot_sizes (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (length(btrim(name)) > 0),
  finished_size text,
  sort_order    int not null default 0
);

create table if not exists public.patriot_orgs (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (length(btrim(name)) > 0),
  address    text,
  what       text,                  -- what the Guild gives them
  website    text check (website is null or website ~* '^https?://'),
  sort_order int not null default 0
);

create or replace function public.patriot_sort_stamp()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' and coalesce(new.sort_order, 0) = 0 then
    execute format('select coalesce(max(sort_order), 0) + 1 from public.%I', tg_table_name) into new.sort_order;
  end if;
  return new;
end $$;
drop trigger if exists patriot_sizes_sort on public.patriot_sizes;
create trigger patriot_sizes_sort before insert on public.patriot_sizes for each row execute function public.patriot_sort_stamp();
drop trigger if exists patriot_orgs_sort on public.patriot_orgs;
create trigger patriot_orgs_sort before insert on public.patriot_orgs for each row execute function public.patriot_sort_stamp();

alter table public.patriot_settings enable row level security;
alter table public.patriot_sizes    enable row level security;
alter table public.patriot_orgs     enable row level security;
grant select on public.patriot_settings, public.patriot_sizes, public.patriot_orgs to anon;
grant select, insert, update, delete on public.patriot_settings, public.patriot_sizes, public.patriot_orgs to authenticated;

do $$
declare t text;
begin
  foreach t in array array['patriot_settings', 'patriot_sizes', 'patriot_orgs'] loop
    execute format('drop policy if exists %I on public.%I', t || '_select', t);
    execute format('create policy %I on public.%I for select to anon, authenticated using (true)', t || '_select', t);
    execute format('drop policy if exists %I on public.%I', t || '_insert', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.can_manage_patriot())', t || '_insert', t);
    execute format('drop policy if exists %I on public.%I', t || '_update', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.can_manage_patriot()) with check (public.can_manage_patriot())', t || '_update', t);
    execute format('drop policy if exists %I on public.%I', t || '_delete', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.can_manage_patriot())', t || '_delete', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- Pattern Library and kit claims (members only)
-- ---------------------------------------------------------------------
create table if not exists public.patriot_patterns (
  id             uuid primary key default gen_random_uuid(),
  name           text not null check (length(btrim(name)) > 0),
  size_name      text,
  level          text not null default 'Beginner' check (level in ('Beginner', 'Easy', 'Intermediate')),
  pdf_path       text,                    -- file in the private bucket patriot-patterns
  photo_path     text,
  kits_available int  not null default 0 check (kits_available >= 0),
  created_by     uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
drop trigger if exists patriot_patterns_updated on public.patriot_patterns;
create trigger patriot_patterns_updated before update on public.patriot_patterns
  for each row execute function public.set_updated_at();

create table if not exists public.patriot_kit_claims (
  id             uuid primary key default gen_random_uuid(),
  pattern_id     uuid not null references public.patriot_patterns (id) on delete cascade,
  member_id      uuid not null references public.members (id) on delete cascade,
  claimed_at     timestamptz not null default now(),
  seen_by_chair  boolean not null default false,
  unique (pattern_id, member_id)           -- one kit per member per pattern
);

-- handed out = the kit has left the shelf
alter table public.patriot_kit_claims
  add column if not exists handed_out_at timestamptz,
  add column if not exists handed_out_by uuid references public.members (id) on delete set null;

alter table public.patriot_patterns   enable row level security;
alter table public.patriot_kit_claims enable row level security;
revoke all on public.patriot_patterns, public.patriot_kit_claims from anon;
grant select, insert, update, delete on public.patriot_patterns, public.patriot_kit_claims to authenticated;

drop policy if exists patriot_patterns_select on public.patriot_patterns;
create policy patriot_patterns_select on public.patriot_patterns
  for select to authenticated using (public.can_see_members_area() or public.can_manage_patriot());
drop policy if exists patriot_patterns_insert on public.patriot_patterns;
create policy patriot_patterns_insert on public.patriot_patterns
  for insert to authenticated with check (public.can_manage_patriot());
drop policy if exists patriot_patterns_update on public.patriot_patterns;
create policy patriot_patterns_update on public.patriot_patterns
  for update to authenticated using (public.can_manage_patriot()) with check (public.can_manage_patriot());
drop policy if exists patriot_patterns_delete on public.patriot_patterns;
create policy patriot_patterns_delete on public.patriot_patterns
  for delete to authenticated using (public.can_manage_patriot());

-- Members create a claim only through patriot_kit_claim() below (no insert policy).
drop policy if exists patriot_kit_claims_select on public.patriot_kit_claims;
create policy patriot_kit_claims_select on public.patriot_kit_claims
  for select to authenticated using (member_id = public.current_member_id() or public.can_manage_patriot());
drop policy if exists patriot_kit_claims_update on public.patriot_kit_claims;
create policy patriot_kit_claims_update on public.patriot_kit_claims
  for update to authenticated using (public.can_manage_patriot()) with check (public.can_manage_patriot());
drop policy if exists patriot_kit_claims_delete on public.patriot_kit_claims;
create policy patriot_kit_claims_delete on public.patriot_kit_claims
  for delete to authenticated
  using ((member_id = public.current_member_id() and handed_out_at is null) or public.can_manage_patriot());

-- The list members see: kits left and whether the member already has one. "New" = added in the last 30 days.
drop function if exists public.patriot_patterns_list();
create or replace function public.patriot_patterns_list()
returns table (id uuid, name text, size_name text, level text, pdf_path text, photo_path text,
               kits_left int, mine boolean, is_new boolean, received boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.name, p.size_name, p.level, p.pdf_path, p.photo_path,
         greatest(0, p.kits_available - (select count(*) from public.patriot_kit_claims c
                                          where c.pattern_id = p.id and c.handed_out_at is null))::int,
         exists (select 1 from public.patriot_kit_claims c where c.pattern_id = p.id and c.member_id = public.current_member_id()),
         p.created_at > now() - interval '30 days',
         exists (select 1 from public.patriot_kit_claims c where c.pattern_id = p.id and c.member_id = public.current_member_id()
                   and c.handed_out_at is not null)
  from public.patriot_patterns p
  where public.can_see_members_area() or public.can_manage_patriot()
  order by p.name
$$;

create or replace function public.patriot_kit_claim(p_pattern uuid)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := public.current_member_id(); pat public.patriot_patterns; taken int;
begin
  if me is null or not (public.can_see_members_area() or public.can_manage_patriot()) then
    raise exception 'Please sign in as a member to claim a kit.';
  end if;
  select * into pat from public.patriot_patterns where id = p_pattern for update;
  if not found then raise exception 'That pattern is no longer in the library.'; end if;
  if exists (select 1 from public.patriot_kit_claims where pattern_id = p_pattern and member_id = me) then return; end if;
  select count(*) into taken from public.patriot_kit_claims where pattern_id = p_pattern and handed_out_at is null;
  if pat.kits_available - taken <= 0 then raise exception 'All of the kits for this pattern have been claimed.'; end if;
  insert into public.patriot_kit_claims (pattern_id, member_id) values (p_pattern, me);
end $$;

create or replace function public.patriot_kit_release(p_pattern uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.patriot_kit_claims
   where pattern_id = p_pattern and member_id = public.current_member_id() and handed_out_at is null;
end $$;

-- The chair sees who claimed which kit.
drop function if exists public.patriot_kit_claims_list();
create or replace function public.patriot_kit_claims_list()
returns table (id uuid, pattern_id uuid, pattern_name text, size_name text, level text,
               member_name text, claimed_at timestamptz, seen_by_chair boolean, handed_out_at timestamptz)
language sql stable security definer set search_path = public as $$
  select c.id, c.pattern_id, p.name, p.size_name, p.level,
         btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')), c.claimed_at, c.seen_by_chair, c.handed_out_at
  from public.patriot_kit_claims c
  join public.patriot_patterns p on p.id = c.pattern_id
  join public.members m on m.id = c.member_id
  where public.can_manage_patriot()
  order by c.claimed_at desc
$$;

create or replace function public.patriot_kit_hand_out(p_claim uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.patriot_kit_claims; pat public.patriot_patterns;
begin
  if not public.can_manage_patriot() then raise exception 'Not allowed.'; end if;
  select * into c from public.patriot_kit_claims where id = p_claim for update;
  if not found then raise exception 'That claim is no longer there.'; end if;
  if c.handed_out_at is not null then return; end if;
  select * into pat from public.patriot_patterns where id = c.pattern_id for update;
  if pat.kits_available < 1 then
    raise exception 'There are no kits on hand for this pattern. Raise "Kits available" first.';
  end if;
  update public.patriot_patterns set kits_available = kits_available - 1 where id = pat.id;
  update public.patriot_kit_claims
     set handed_out_at = now(), handed_out_by = public.current_member_id(), seen_by_chair = true
   where id = p_claim;
end $$;

-- Undo a mistake: the kit goes back on the shelf and the claim is open again.
create or replace function public.patriot_kit_undo_hand_out(p_claim uuid)
returns void language plpgsql security definer set search_path = public as $$
declare c public.patriot_kit_claims;
begin
  if not public.can_manage_patriot() then raise exception 'Not allowed.'; end if;
  select * into c from public.patriot_kit_claims where id = p_claim for update;
  if not found or c.handed_out_at is null then return; end if;
  update public.patriot_patterns set kits_available = kits_available + 1 where id = c.pattern_id;
  update public.patriot_kit_claims set handed_out_at = null, handed_out_by = null where id = p_claim;
end $$;

create or replace function public.patriot_kits_mark_seen()
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.can_manage_patriot() then raise exception 'Not allowed.'; end if;
  update public.patriot_kit_claims set seen_by_chair = true where not seen_by_chair;
end $$;

-- ---------------------------------------------------------------------
-- Quilts Needing Work (members only)
-- ---------------------------------------------------------------------
create table if not exists public.patriot_quilts_needing_work (
  id            uuid primary key default gen_random_uuid(),
  name          text not null check (length(btrim(name)) > 0),
  size_name     text,
  need          text not null default 'Quilting' check (need in ('Quilting', 'Binding')),
  note          text,
  added_at      timestamptz not null default now(),
  claimed_by    uuid references public.members (id) on delete set null,
  claimed_at    timestamptz,
  seen_by_chair boolean not null default false,
  finished_at   timestamptz
);
create index if not exists pqnw_open on public.patriot_quilts_needing_work (added_at) where finished_at is null;

alter table public.patriot_quilts_needing_work enable row level security;
revoke all on public.patriot_quilts_needing_work from anon;
grant select, insert, update, delete on public.patriot_quilts_needing_work to authenticated;
drop policy if exists pqnw_select on public.patriot_quilts_needing_work;
create policy pqnw_select on public.patriot_quilts_needing_work for select to authenticated using (public.can_manage_patriot());
drop policy if exists pqnw_insert on public.patriot_quilts_needing_work;
create policy pqnw_insert on public.patriot_quilts_needing_work for insert to authenticated with check (public.can_manage_patriot());
drop policy if exists pqnw_update on public.patriot_quilts_needing_work;
create policy pqnw_update on public.patriot_quilts_needing_work for update to authenticated
  using (public.can_manage_patriot()) with check (public.can_manage_patriot());
drop policy if exists pqnw_delete on public.patriot_quilts_needing_work;
create policy pqnw_delete on public.patriot_quilts_needing_work for delete to authenticated using (public.can_manage_patriot());

-- Members see the open list through this function (no names of other claimers; the chair gets names).
create or replace function public.patriot_quilts_nw_list()
returns table (id uuid, name text, size_name text, need text, note text, added_at timestamptz,
               claimed boolean, mine boolean, claimed_by_name text, claimed_at timestamptz, seen_by_chair boolean)
language sql stable security definer set search_path = public as $$
  select q.id, q.name, q.size_name, q.need, q.note, q.added_at,
         q.claimed_by is not null,
         q.claimed_by is not null and q.claimed_by = public.current_member_id(),
         case when public.can_manage_patriot() and q.claimed_by is not null
              then (select btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) from public.members m where m.id = q.claimed_by) end,
         q.claimed_at, q.seen_by_chair
  from public.patriot_quilts_needing_work q
  where q.finished_at is null and (public.can_see_members_area() or public.can_manage_patriot())
  order by q.added_at
$$;

create or replace function public.patriot_quilt_claim(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := public.current_member_id(); q public.patriot_quilts_needing_work;
begin
  if me is null or not (public.can_see_members_area() or public.can_manage_patriot()) then
    raise exception 'Please sign in as a member to claim a quilt.';
  end if;
  select * into q from public.patriot_quilts_needing_work where id = p_id and finished_at is null for update;
  if not found then raise exception 'That quilt is no longer on the list.'; end if;
  if q.claimed_by is not null and q.claimed_by <> me then raise exception 'Another member is finishing this one.'; end if;
  update public.patriot_quilts_needing_work set claimed_by = me, claimed_at = coalesce(q.claimed_at, now()),
         seen_by_chair = case when q.claimed_by = me then q.seen_by_chair else false end
   where id = p_id;
end $$;

-- A member gives back their own claim; the chair can release any claim.
create or replace function public.patriot_quilt_release(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.patriot_quilts_needing_work
     set claimed_by = null, claimed_at = null, seen_by_chair = false
   where id = p_id and finished_at is null
     and (claimed_by = public.current_member_id() or public.can_manage_patriot());
end $$;

create or replace function public.patriot_quilts_mark_seen()
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.can_manage_patriot() then raise exception 'Not allowed.'; end if;
  update public.patriot_quilts_needing_work set seen_by_chair = true
   where claimed_by is not null and not seen_by_chair and finished_at is null;
end $$;

-- ---------------------------------------------------------------------
-- Quilts in and out (the statistics). Raw log is chair-only; the public
-- numbers come from patriot_public_stats() below.
-- ---------------------------------------------------------------------
create table if not exists public.patriot_log_in (
  id          uuid primary key default gen_random_uuid(),
  received_on date not null,
  n           int  not null check (n > 0),
  source      text not null default 'manual',        -- manual, or finished (from Quilts Needing Work)
  created_by  uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at  timestamptz not null default now()
);
create table if not exists public.patriot_log_out (
  id         uuid primary key default gen_random_uuid(),
  given_on   date not null,
  n          int  not null check (n > 0),
  org_id     uuid references public.patriot_orgs (id) on delete set null,
  org_label  text not null,                           -- the organization's name when logged, or the "other" name
  created_by uuid default public.current_member_id() references public.members (id) on delete set null,
  created_at timestamptz not null default now()
);
create table if not exists public.patriot_year_start (
  year    smallint primary key check (year between 2000 and 2100),
  on_hand int not null check (on_hand >= 0)           -- quilts on hand on January 1
);
create index if not exists patriot_log_in_date  on public.patriot_log_in (received_on);
create index if not exists patriot_log_out_date on public.patriot_log_out (given_on);

alter table public.patriot_log_in     enable row level security;
alter table public.patriot_log_out    enable row level security;
alter table public.patriot_year_start enable row level security;
revoke all on public.patriot_log_in, public.patriot_log_out, public.patriot_year_start from anon;
grant select, insert, update, delete on public.patriot_log_in, public.patriot_log_out, public.patriot_year_start to authenticated;

do $$
declare t text;
begin
  foreach t in array array['patriot_log_in', 'patriot_log_out', 'patriot_year_start'] loop
    execute format('drop policy if exists %I on public.%I', t || '_all', t);
    execute format('create policy %I on public.%I for all to authenticated using (public.can_manage_patriot()) with check (public.can_manage_patriot())', t || '_all', t);
  end loop;
end $$;

-- "By the numbers" on the public Patriot Patchwork page.
create or replace function public.patriot_public_stats()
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
  from public.patriot_orgs o
  left join (select org_id, sum(n)::int n from public.patriot_log_out
              where given_on >= ys and given_on <= today and org_id is not null group by org_id) g on g.org_id = o.id;
  select coalesce(sum(n), 0)::int into other_n from public.patriot_log_out
   where given_on >= ys and given_on <= today and org_id is null;
  return jsonb_build_object(
    'as_of', today, 'year', y, 'month', m,
    'month_in',  (select coalesce(sum(n), 0)::int from public.patriot_log_in  where received_on >= ms and received_on <= today),
    'month_out', (select coalesce(sum(n), 0)::int from public.patriot_log_out where given_on    >= ms and given_on    <= today),
    'ytd_in',    (select coalesce(sum(n), 0)::int from public.patriot_log_in  where received_on >= ys and received_on <= today),
    'ytd_out',   (select coalesce(sum(n), 0)::int from public.patriot_log_out where given_on    >= ys and given_on    <= today),
    'orgs', orgs, 'other_given', other_n);
end $$;

-- Marking a quilt finished takes it off the list and counts one more quilt in, today.
create or replace function public.patriot_quilt_finish(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.can_manage_patriot() then raise exception 'Not allowed.'; end if;
  update public.patriot_quilts_needing_work set finished_at = now() where id = p_id and finished_at is null;
  if found then
    insert into public.patriot_log_in (received_on, n, source) values (public.guild_today(), 1, 'finished');
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Counts: badge for the chair, and the unclaimed count for the members' button
-- ---------------------------------------------------------------------
create or replace function public.patriot_chair_counts()
returns table (new_quilts int, new_kits int)
language sql stable security definer set search_path = public as $$
  select case when public.can_manage_patriot()
              then (select count(*)::int from public.patriot_quilts_needing_work where claimed_by is not null and not seen_by_chair and finished_at is null) else 0 end,
         case when public.can_manage_patriot()
              then (select count(*)::int from public.patriot_kit_claims where not seen_by_chair) else 0 end
$$;

create or replace function public.patriot_quilts_unclaimed_count()
returns int language sql stable security definer set search_path = public as $$
  select case when public.can_see_members_area() or public.can_manage_patriot()
              then (select count(*)::int from public.patriot_quilts_needing_work where finished_at is null and claimed_by is null) else 0 end
$$;

-- ---------------------------------------------------------------------
-- Private Storage bucket for pattern PDFs and photos (members read, the chair writes)
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('patriot-patterns', 'patriot-patterns', false, 20971520,
        array['application/pdf', 'image/jpeg', 'image/png'])
on conflict (id) do update set file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists pp_files_select on storage.objects;
create policy pp_files_select on storage.objects
  for select to authenticated
  using (bucket_id = 'patriot-patterns' and (public.can_see_members_area() or public.can_manage_patriot()));
drop policy if exists pp_files_insert on storage.objects;
create policy pp_files_insert on storage.objects
  for insert to authenticated with check (bucket_id = 'patriot-patterns' and public.can_manage_patriot());
drop policy if exists pp_files_update on storage.objects;
create policy pp_files_update on storage.objects
  for update to authenticated
  using (bucket_id = 'patriot-patterns' and public.can_manage_patriot())
  with check (bucket_id = 'patriot-patterns' and public.can_manage_patriot());
drop policy if exists pp_files_delete on storage.objects;
create policy pp_files_delete on storage.objects
  for delete to authenticated using (bucket_id = 'patriot-patterns' and public.can_manage_patriot());

-- ---------------------------------------------------------------------
-- Function permissions
-- ---------------------------------------------------------------------
revoke all on function
  public.patriot_patterns_list(), public.patriot_kit_claim(uuid), public.patriot_kit_release(uuid),
  public.patriot_kit_claims_list(), public.patriot_kits_mark_seen(), public.patriot_kit_hand_out(uuid), public.patriot_kit_undo_hand_out(uuid),
  public.patriot_quilts_nw_list(), public.patriot_quilt_claim(uuid), public.patriot_quilt_release(uuid), public.patriot_quilts_mark_seen(),
  public.patriot_quilt_finish(uuid), public.patriot_chair_counts(), public.patriot_quilts_unclaimed_count()
  from public, anon;
grant execute on function
  public.patriot_patterns_list(), public.patriot_kit_claim(uuid), public.patriot_kit_release(uuid),
  public.patriot_kit_claims_list(), public.patriot_kits_mark_seen(), public.patriot_kit_hand_out(uuid), public.patriot_kit_undo_hand_out(uuid),
  public.patriot_quilts_nw_list(), public.patriot_quilt_claim(uuid), public.patriot_quilt_release(uuid), public.patriot_quilts_mark_seen(),
  public.patriot_quilt_finish(uuid), public.patriot_chair_counts(), public.patriot_quilts_unclaimed_count()
  to authenticated;
revoke all on function public.patriot_public_stats() from public;
grant execute on function public.patriot_public_stats() to anon, authenticated;

-- ---------- Reset the Site (the two functions from 75, plus Patriot Patchwork) ----------
-- ---------- preview counts ----------
create or replace function public.reset_site_counts(p_keep jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_admins boolean := coalesce((p_keep->>'admins')::boolean, true);
  t text;
  out jsonb := '{}'::jsonb;
begin
  if not public.is_superuser() then raise exception 'Only the Superuser can do this.'; end if;
  out := out || jsonb_build_object('members', (
    select count(*) from public.members m
     where not exists (select 1 from public.member_roles r where r.member_id = m.id
                        and (r.role_key = 'superuser' or (v_admins and r.role_key = 'administrator')))));
  foreach t in array array['membership_requests','workshop_registrations','whats_new','last_seen','notices','special_notices',
      'member_emails','sunshine_notes','comfort_kit_claims','quilts_needing_work','comfort_log_in','comfort_log_out',
      'comfort_year_start','patriot_kit_claims','patriot_quilts_needing_work','patriot_log_in','patriot_log_out','patriot_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors',
      'board_attendance','board_guests','board_quorum','board_agendas','board_minutes','board_reports',
      'board_todos','program_months','program_month_costs','program_costs','nonmember_fees','workshop_materials','newsletters','charities',
      'bees','guild_history_entries','comfort_patterns','patriot_patterns','news_items','retreats','events','guild_contact','site_appearance',
      'conversations','message_blocks','member_messaging',
      'bom_years','bom_months','bom_files'] loop
    out := out || jsonb_build_object(t, public._count_rows(t));
  end loop;
  return jsonb_build_object('counts', out,
    'mode', (select site_mode from public.site_config where id),
    'last_reset_at', (select last_reset_at from public.site_config where id));
end $$;

-- ---------- the reset ----------
-- p_keep: {"settings":true,"dues":true,"admins":true,"content":true}; a missing key counts as true.
create or replace function public.reset_site(p_keep jsonb, p_phrase text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_settings boolean := coalesce((p_keep->>'settings')::boolean, true);
  v_dues     boolean := coalesce((p_keep->>'dues')::boolean, true);
  v_admins   boolean := coalesce((p_keep->>'admins')::boolean, true);
  v_content  boolean := coalesce((p_keep->>'content')::boolean, true);
  v_me       uuid := public.current_member_id();
  v_ids      uuid[];
  v_users    uuid[];
  v_removed  bigint;
  t          text;
  counts     jsonb := '{}'::jsonb;
  buckets    text[] := array['special-notices'];
  n          bigint;
  content_tables text[] := array['workshop_materials','program_month_costs','program_costs','program_months',
      'nonmember_fees','newsletters','charities','bees','guild_history_entries','comfort_patterns','patriot_patterns','news_items','retreats','events','board_todos',
      'bom_files','bom_months','bom_years','bom_settings',
      'board_agendas','board_minutes','board_reports'];
  existing   text[] := '{}';
begin
  if not public.is_superuser() then
    raise exception 'Only the Superuser can reset the site.';
  end if;
  if (select site_mode from public.site_config where id) <> 'testing' then
    raise exception 'The site is live. It cannot be reset.';
  end if;
  if p_phrase is distinct from 'RESET' then
    raise exception 'Type RESET in capital letters to confirm.';
  end if;
  if not exists (select 1 from public.site_log
                  where action = 'backup exported' and actor_member_id = v_me and at > now() - interval '30 minutes') then
    raise exception 'Download a backup first (it must be made within the last 30 minutes).';
  end if;

  -- people to remove: everyone except Superusers (and Administrators if kept)
  select coalesce(array_agg(m.id), '{}'), coalesce(array_agg(m.auth_user_id) filter (where m.auth_user_id is not null), '{}')
    into v_ids, v_users
    from public.members m
   where not exists (select 1 from public.member_roles r where r.member_id = m.id
                      and (r.role_key = 'superuser' or (v_admins and r.role_key = 'administrator')));

  -- test activity (always cleared)
  foreach t in array array['membership_requests','workshop_registrations','whats_new','last_seen','notices','special_notices',
      'member_emails','sunshine_notes','comfort_kit_claims','quilts_needing_work','comfort_log_in','comfort_log_out',
      'comfort_year_start','patriot_kit_claims','patriot_quilts_needing_work','patriot_log_in','patriot_log_out','patriot_year_start','member_imports','board_todo_done','board_todo_checks','personal_todo_done','personal_todos','meeting_attendance','meeting_visitors','board_attendance','board_guests','board_quorum','signin_link_requests',
      'conversations','message_blocks','member_messaging'] loop
    if to_regclass('public.' || quote_ident(t)) is not null then
      execute format('delete from public.%I where true', t);
      get diagnostics n = row_count;
      counts := counts || jsonb_build_object(t, n);
    end if;
  end loop;

  delete from public.members where id = any(v_ids);
  get diagnostics v_removed = row_count;
  counts := counts || jsonb_build_object('members', v_removed);
  delete from auth.users where id = any(v_users);

  -- pages and files the chairs prepared
  if not v_content then
    foreach t in array content_tables loop
      if to_regclass('public.' || quote_ident(t)) is not null then
        counts := counts || jsonb_build_object(t, public._count_rows(t));
        existing := existing || t;
      end if;
    end loop;
    if array_length(existing, 1) is not null then
      execute 'truncate table ' || (select string_agg(format('public.%I', e), ', ') from unnest(existing) e) || ' cascade';
    end if;
    buckets := buckets || array['program-photos','workshop-materials','comfort-patterns','patriot-patterns','newsletters','bees','block-of-the-month','board-files'];
  end if;

  -- settings and appearance
  if not v_settings then
    delete from public.guild_contact where true;
    delete from public.site_appearance where true;
    buckets := buckets || array['site-appearance'];
  end if;
  if not v_dues then
    update public.site_config set
      renew_dues_regular = 25.00, renew_dues_junior = 15.00, renew_dues_exempt = 0,
      join_dues_regular  = 25.00, join_dues_junior  = 15.00, join_dues_exempt  = 0,
      renewals_open = false
    where id;
  end if;

  update public.site_config set last_reset_at = now() where id;
  insert into public.site_log (actor_member_id, action, details)
  values (v_me, 'site reset', jsonb_build_object('keep', jsonb_build_object('settings', v_settings, 'dues', v_dues,
          'admins', v_admins, 'content', v_content), 'counts', counts));
  return jsonb_build_object('counts', counts, 'buckets', to_jsonb(buckets),
                            'kept', jsonb_build_object('settings', v_settings, 'dues', v_dues, 'admins', v_admins, 'content', v_content));
end $$;

revoke all on function public.reset_site_counts(jsonb) from public, anon;
revoke all on function public.reset_site(jsonb, text) from public, anon;
grant execute on function public.reset_site_counts(jsonb) to authenticated;
grant execute on function public.reset_site(jsonb, text) to authenticated;

-- ---------- let the Superuser list and remove files in the buckets the reset empties ----------
drop policy if exists reset_files_select on storage.objects;
create policy reset_files_select on storage.objects for select to authenticated
  using (public.is_superuser() and bucket_id in
    ('special-notices','program-photos','workshop-materials','comfort-patterns','patriot-patterns','newsletters','bees','site-appearance'));
drop policy if exists reset_files_delete on storage.objects;
create policy reset_files_delete on storage.objects for delete to authenticated
  using (public.is_superuser() and bucket_id in
    ('special-notices','program-photos','workshop-materials','comfort-patterns','patriot-patterns','newsletters','bees','site-appearance'));

commit;
