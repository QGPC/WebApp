-- 88-auction.sql  (run once in the Supabase SQL editor, after 87; safe to run twice)
-- The Quilt Auction, moved into the web app: tables and access rules.
--   * Volunteers are members, listed per auction year. These are NOT board roles.
--     Roles: quilt, bidder, doc1, doc2, checkout, delivery. One person cannot be doc1 and doc2.
--   * The Auction Chair, Administrators and the Superuser can do everything.
--   * Volunteers reach only the current auction year (the newest one).
--   * Quilts and bidders cannot be changed while data is locked. Bids can be entered only while locked.
--   * Bids, checkout and delivery are written only through functions, so the checks cannot be skipped.
--   * A documentarian never receives the other documentarian's entry.
--
-- NOT YET INCLUDED (a later file): backup/restore and Reset the Site coverage.
--
-- WHAT THIS ADDS (backup list): tables auction_events, auction_volunteers, auction_quilts, auction_bidders,
-- auction_cards, auction_bids, auction_checkouts, auction_payments, auction_deliveries;
-- private Storage bucket auction-photos.

begin;

-- ---------- years and volunteers ----------
create table if not exists public.auction_events (
  year        int primary key check (year between 2020 and 2200),
  data_locked boolean not null default false,
  locked_at   timestamptz,
  locked_by   uuid references public.members (id) on delete set null,
  created_at  timestamptz not null default now()
);
insert into public.auction_events (year) values (2027) on conflict do nothing;

create table if not exists public.auction_volunteers (
  year        int  not null references public.auction_events (year),
  member_id   uuid not null references public.members (id) on delete cascade,
  role        text not null check (role in ('quilt','bidder','doc1','doc2','checkout','delivery')),
  assigned_by uuid default public.current_member_id() references public.members (id) on delete set null,
  assigned_at timestamptz not null default now(),
  primary key (year, member_id, role)
);
create unique index if not exists auction_one_documentarian_role
  on public.auction_volunteers (year, member_id) where role in ('doc1','doc2');

-- ---------- who may do what ----------
create or replace function public.auction_year()
returns int language sql stable security definer set search_path = public as $$
  select max(year) from public.auction_events
$$;
create or replace function public.auction_manager()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.is_admin() or (public.can_see_members_area() and public.has_role('auction_chair')), false)
$$;
-- manager, or a volunteer holding one of these roles in that year (current year only)
create or replace function public.auction_can(p_year int, variadic p_roles text[])
returns boolean language sql stable security definer set search_path = public as $$
  select public.auction_manager() or coalesce(
    p_year = public.auction_year() and public.can_see_members_area() and exists (
      select 1 from public.auction_volunteers v
       where v.year = p_year and v.member_id = public.current_member_id() and v.role = any(p_roles)), false)
$$;
create or replace function public.auction_anyone(p_year int)
returns boolean language sql stable security definer set search_path = public as $$
  select public.auction_can(p_year, 'quilt','bidder','doc1','doc2','checkout','delivery')
$$;

-- ---------- quilts, bidders, cards ----------
create table if not exists public.auction_quilts (
  id           uuid primary key default gen_random_uuid(),
  year         int  not null references public.auction_events (year),
  quilt_number int  not null check (quilt_number > 0),
  name         text not null check (length(btrim(name)) between 1 and 160),
  width_in     numeric not null check (width_in > 0),
  height_in    numeric not null check (height_in > 0),
  piecer_name  text not null check (length(btrim(piecer_name)) between 1 and 160),
  quilter_name text not null check (length(btrim(quilter_name)) between 1 and 160),
  sales_pitch  text check (length(sales_pitch) <= 2000),
  photo_path   text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (year, quilt_number)
);

create table if not exists public.auction_bidders (
  id            uuid primary key default gen_random_uuid(),
  year          int  not null references public.auction_events (year),
  bidder_number int  check (bidder_number > 0),
  has_card      boolean not null default false,   -- the number is that of a printed card
  name          text not null check (length(btrim(name)) between 1 and 160),
  address       text check (length(address) <= 300),
  phone         text check (length(phone) <= 30),
  email         text check (length(email) <= 200),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (year, bidder_number),
  check (not has_card or bidder_number is not null)
);

create table if not exists public.auction_cards (
  year        int  not null references public.auction_events (year),
  card_number int  not null check (card_number > 0),
  qr_token    text not null unique check (length(qr_token) between 4 and 100),
  created_at  timestamptz not null default now(),
  primary key (year, card_number)
);

-- numbers are given out automatically (a quilt always; a bidder when new and without a number)
create or replace function public.auction_next_number(p_year int, p_kind text)
returns int language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(hashtext('auction-' || p_kind), p_year);
  if p_kind = 'quilt' then
    return (select coalesce(max(quilt_number), 0) + 1 from public.auction_quilts where year = p_year);
  end if;
  return greatest(
    (select coalesce(max(bidder_number), 0) from public.auction_bidders where year = p_year),
    (select coalesce(max(card_number), 0) from public.auction_cards where year = p_year)) + 1;
end $$;

-- lock rule (applies to changes made from the website)
create or replace function public.auction_lock_guard()
returns trigger language plpgsql as $$
declare v_year int;
begin
  if tg_op = 'DELETE' then v_year := old.year; else v_year := new.year; end if;
  if current_user in ('anon','authenticated')
     and (select data_locked from public.auction_events where year = v_year) then
    raise exception 'Data is locked for the auction. The Auction Chair can unlock it.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if tg_op = 'UPDATE' and new.year <> old.year then raise exception 'The auction year cannot be changed.'; end if;
  new.updated_at := now();
  return new;
end $$;

create or replace function public.auction_quilt_number()
returns trigger language plpgsql as $$
begin
  if new.quilt_number is null then new.quilt_number := public.auction_next_number(new.year, 'quilt'); end if;
  return new;
end $$;

create or replace function public.auction_bidder_number()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.has_card then
    if not exists (select 1 from public.auction_cards where year = new.year and card_number = new.bidder_number) then
      raise exception 'Card number not recognised. Scan the card or check the number.';
    end if;
  elsif tg_op = 'INSERT' and new.bidder_number is null then
    new.bidder_number := public.auction_next_number(new.year, 'bidder');
  end if;
  return new;
end $$;

-- a new card cannot take a number that a bidder without that card already has
create or replace function public.auction_card_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.auction_bidders
              where year = new.year and bidder_number = new.card_number and not has_card) then
    raise exception 'Number % already belongs to a bidder. Choose a different starting number.', new.card_number;
  end if;
  return new;
end $$;

-- deleting a card leaves the bidder with the number but no card
create or replace function public.auction_card_removed()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- not a change to the bidder's details, so allowed even while locked
  update public.auction_bidders set has_card = false
   where year = old.year and bidder_number = old.card_number and has_card;
  return old;
end $$;

drop trigger if exists a_lock on public.auction_quilts;
create trigger a_lock before insert or update or delete on public.auction_quilts
  for each row execute function public.auction_lock_guard();
drop trigger if exists b_number on public.auction_quilts;
create trigger b_number before insert on public.auction_quilts
  for each row execute function public.auction_quilt_number();
drop trigger if exists a_lock on public.auction_bidders;
create trigger a_lock before insert or update or delete on public.auction_bidders
  for each row execute function public.auction_lock_guard();
drop trigger if exists b_number on public.auction_bidders;
create trigger b_number before insert or update of bidder_number, has_card on public.auction_bidders
  for each row execute function public.auction_bidder_number();
drop trigger if exists a_guard on public.auction_cards;
create trigger a_guard before insert on public.auction_cards
  for each row execute function public.auction_card_guard();
drop trigger if exists a_removed on public.auction_cards;
create trigger a_removed after delete on public.auction_cards
  for each row execute function public.auction_card_removed();

-- ---------- bids, checkout, delivery ----------
create table if not exists public.auction_bids (
  quilt_id        uuid primary key references public.auction_quilts (id) on delete cascade,
  year            int not null references public.auction_events (year),
  a_member        uuid references public.members (id) on delete set null,
  a_amount        numeric(10,2),
  a_bidder_number int,
  a_at            timestamptz,
  b_member        uuid references public.members (id) on delete set null,
  b_amount        numeric(10,2),
  b_bidder_number int,
  b_at            timestamptz,
  mismatch        boolean not null default false,
  is_final        boolean not null default false,
  final_amount    numeric(10,2),
  final_bidder_id uuid references public.auction_bidders (id)
);

create table if not exists public.auction_checkouts (
  id           uuid primary key default gen_random_uuid(),
  year         int  not null references public.auction_events (year),
  bidder_id    uuid not null unique references public.auction_bidders (id),
  total_due    numeric(10,2) not null,
  confirmed_by uuid references public.members (id) on delete set null,
  confirmed_at timestamptz not null default now()
);

create table if not exists public.auction_payments (
  id          uuid primary key default gen_random_uuid(),
  checkout_id uuid not null references public.auction_checkouts (id) on delete cascade,
  amount      numeric(10,2) not null check (amount > 0),
  method      text not null check (method in ('cash','check','credit card')),  -- Zeffy is added later
  reference   text check (length(reference) <= 100)
);

create table if not exists public.auction_deliveries (
  checkout_id  uuid not null references public.auction_checkouts (id) on delete cascade,
  quilt_id     uuid not null references public.auction_quilts (id),
  delivered_at timestamptz,
  primary key (checkout_id, quilt_id)
);

-- ---------- access rules ----------
do $$
declare t text;
begin
  foreach t in array array['auction_events','auction_volunteers','auction_quilts','auction_bidders','auction_cards',
                           'auction_bids','auction_checkouts','auction_payments','auction_deliveries'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;
grant insert (year), update (data_locked, locked_at, locked_by) on public.auction_events to authenticated;
grant insert (year, member_id, role), delete on public.auction_volunteers to authenticated;
grant insert, update, delete on public.auction_quilts, public.auction_bidders to authenticated;
grant insert, delete on public.auction_cards to authenticated;

drop policy if exists p_select on public.auction_events;
create policy p_select on public.auction_events for select to authenticated using (public.auction_anyone(year));
drop policy if exists p_insert on public.auction_events;
create policy p_insert on public.auction_events for insert to authenticated with check (public.auction_manager());
drop policy if exists p_update on public.auction_events;
create policy p_update on public.auction_events for update to authenticated
  using (public.auction_manager()) with check (public.auction_manager());

drop policy if exists p_select on public.auction_volunteers;
create policy p_select on public.auction_volunteers for select to authenticated
  using (public.auction_manager() or member_id = public.current_member_id());
drop policy if exists p_insert on public.auction_volunteers;
create policy p_insert on public.auction_volunteers for insert to authenticated with check (public.auction_manager());
drop policy if exists p_delete on public.auction_volunteers;
create policy p_delete on public.auction_volunteers for delete to authenticated using (public.auction_manager());

drop policy if exists p_select on public.auction_quilts;
create policy p_select on public.auction_quilts for select to authenticated using (public.auction_anyone(year));
drop policy if exists p_write on public.auction_quilts;
create policy p_write on public.auction_quilts for all to authenticated
  using (public.auction_can(year, 'quilt')) with check (public.auction_can(year, 'quilt'));

drop policy if exists p_select on public.auction_bidders;
create policy p_select on public.auction_bidders for select to authenticated
  using (public.auction_can(year, 'bidder','checkout','delivery'));
drop policy if exists p_write on public.auction_bidders;
create policy p_write on public.auction_bidders for all to authenticated
  using (public.auction_can(year, 'bidder')) with check (public.auction_can(year, 'bidder'));

drop policy if exists p_select on public.auction_cards;
create policy p_select on public.auction_cards for select to authenticated
  using (public.auction_can(year, 'bidder','checkout','delivery'));
drop policy if exists p_insert on public.auction_cards;
create policy p_insert on public.auction_cards for insert to authenticated with check (public.auction_manager());
drop policy if exists p_delete on public.auction_cards;
create policy p_delete on public.auction_cards for delete to authenticated using (public.auction_manager());

drop policy if exists p_select on public.auction_bids;
create policy p_select on public.auction_bids for select to authenticated
  using (public.auction_manager() or (is_final and public.auction_can(year, 'checkout','delivery')));
drop policy if exists p_select on public.auction_checkouts;
create policy p_select on public.auction_checkouts for select to authenticated
  using (public.auction_can(year, 'checkout','delivery'));
drop policy if exists p_select on public.auction_payments;
create policy p_select on public.auction_payments for select to authenticated
  using (exists (select 1 from public.auction_checkouts c where c.id = checkout_id and public.auction_can(c.year, 'checkout')));
drop policy if exists p_select on public.auction_deliveries;
create policy p_select on public.auction_deliveries for select to authenticated
  using (exists (select 1 from public.auction_checkouts c where c.id = checkout_id and public.auction_can(c.year, 'checkout','delivery')));

-- ---------- functions the pages call ----------
-- the signed-in person's roles this year (decides which tiles and cards show)
create or replace function public.auction_my_roles()
returns text[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(role order by role), '{}') from public.auction_volunteers
   where year = public.auction_year() and member_id = public.current_member_id() and public.can_see_members_area()
$$;

create or replace function public.auction_member_choices()
returns table (id uuid, name text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  return query select m.id, btrim(m.last_name || ', ' || m.first_name) from public.members m
    where public.membership_status(m.paid_through_year) in ('active','grace')
    order by lower(m.last_name), lower(m.first_name);
end $$;

create or replace function public.auction_volunteer_list(p_year int)
returns table (member_id uuid, name text, role text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  return query select v.member_id, btrim(m.first_name || ' ' || m.last_name), v.role
    from public.auction_volunteers v join public.members m on m.id = v.member_id
    where v.year = p_year order by v.role, lower(m.last_name), lower(m.first_name);
end $$;

-- bid status for each quilt, with only the caller's own side(s) filled in.
-- amount_matches / bidder_matches say which field differs, without showing the other entry.
drop function if exists public.auction_bid_list();   -- so an earlier run of this file can be replaced
create or replace function public.auction_bid_list()
returns table (quilt_id uuid, quilt_number int, name text, status text, final_amount numeric, final_bidder_number int,
               a_amount numeric, a_bidder_number int, b_amount numeric, b_bidder_number int,
               amount_matches boolean, bidder_matches boolean)
language plpgsql stable security definer set search_path = public as $$
declare
  y int := public.auction_year();
  see_a boolean := public.auction_can(public.auction_year(), 'doc1');
  see_b boolean := public.auction_can(public.auction_year(), 'doc2');
begin
  if not (see_a or see_b) then raise exception 'not allowed'; end if;
  return query
    select q.id, q.quilt_number, q.name,
           case when b.is_final then 'final' when b.mismatch then 'mismatch'
                when b.quilt_id is not null then 'open' else 'none' end,
           b.final_amount, fb.bidder_number,
           case when see_a then b.a_amount end, case when see_a then b.a_bidder_number end,
           case when see_b then b.b_amount end, case when see_b then b.b_bidder_number end,
           -- empty until both have entered
           b.a_amount = b.b_amount, b.a_bidder_number = b.b_bidder_number
      from public.auction_quilts q
      left join public.auction_bids b on b.quilt_id = q.id
      left join public.auction_bidders fb on fb.id = b.final_bidder_id
     where q.year = y order by q.quilt_number;
end $$;

-- one documentarian's entry; returns the resulting status
create or replace function public.auction_enter_bid(p_quilt uuid, p_side int, p_amount numeric, p_bidder_number int)
returns text language plpgsql security definer set search_path = public as $$
declare
  y    int := public.auction_year();
  me   uuid := public.current_member_id();
  b    public.auction_bids%rowtype;
  v_id uuid;
begin
  if me is null or p_side is null or p_side not in (1, 2)
     or not public.auction_can(y, case p_side when 1 then 'doc1' else 'doc2' end) then
    raise exception 'not allowed';
  end if;
  if not (select data_locked from public.auction_events where year = y) then
    raise exception 'Bidding is not open. The Auction Chair must lock the data first.';
  end if;
  if not exists (select 1 from public.auction_quilts where id = p_quilt and year = y) then
    raise exception 'That quilt is not in this auction.';
  end if;
  if p_amount is null or round(p_amount, 2) <= 0 then raise exception 'Type the winning bid amount.'; end if;
  if not exists (select 1 from public.auction_bidders where year = y and bidder_number = p_bidder_number) then
    raise exception 'Bidder % was not found.', p_bidder_number;
  end if;

  insert into public.auction_bids (quilt_id, year) values (p_quilt, y) on conflict do nothing;
  select * into b from public.auction_bids where quilt_id = p_quilt for update;
  if b.is_final then raise exception 'This bid is already final. Use Modify to enter it again.'; end if;
  if (p_side = 1 and b.b_member = me) or (p_side = 2 and b.a_member = me) then
    raise exception 'Two different people must enter each bid.';
  end if;

  if p_side = 1 then
    b.a_member := me; b.a_amount := p_amount; b.a_bidder_number := p_bidder_number; b.a_at := now();
  else
    b.b_member := me; b.b_amount := p_amount; b.b_bidder_number := p_bidder_number; b.b_at := now();
  end if;

  b.mismatch := false;
  if b.a_at is not null and b.b_at is not null then
    if b.a_amount = b.b_amount and b.a_bidder_number = b.b_bidder_number then
      select id into v_id from public.auction_bidders where year = y and bidder_number = b.a_bidder_number;
      b.is_final := true; b.final_amount := b.a_amount; b.final_bidder_id := v_id;
    else
      b.mismatch := true;
    end if;
  end if;

  update public.auction_bids set
    a_member = b.a_member, a_amount = b.a_amount, a_bidder_number = b.a_bidder_number, a_at = b.a_at,
    b_member = b.b_member, b_amount = b.b_amount, b_bidder_number = b.b_bidder_number, b_at = b.b_at,
    mismatch = b.mismatch, is_final = b.is_final, final_amount = b.final_amount, final_bidder_id = b.final_bidder_id
  where quilt_id = p_quilt;
  return case when b.is_final then 'final' when b.mismatch then 'mismatch' else 'open' end;
end $$;

-- clear a bid so both documentarians enter it again (not after the winner has checked out)
create or replace function public.auction_reset_bid(p_quilt uuid)
returns void language plpgsql security definer set search_path = public as $$
declare y int := public.auction_year();
begin
  if not public.auction_can(y, 'doc1', 'doc2') then raise exception 'not allowed'; end if;
  if exists (select 1 from public.auction_deliveries where quilt_id = p_quilt) then
    raise exception 'The winner has already checked out, so this bid cannot be changed.';
  end if;
  delete from public.auction_bids where quilt_id = p_quilt and year = y;
end $$;

-- p_payments: [{"method":"cash","amount":20,"reference":null}, ...]
create or replace function public.auction_checkout(p_bidder uuid, p_payments jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  y int := public.auction_year();
  v_due numeric; v_paid numeric; v_id uuid;
begin
  if not public.auction_can(y, 'checkout') then raise exception 'not allowed'; end if;
  perform 1 from public.auction_bidders where id = p_bidder and year = y for update;
  if not found then raise exception 'That bidder is not in this auction.'; end if;
  if exists (select 1 from public.auction_checkouts where bidder_id = p_bidder) then
    raise exception 'This bidder has already checked out.';
  end if;
  perform 1 from public.auction_bids where final_bidder_id = p_bidder and is_final for update;
  select coalesce(sum(final_amount), 0) into v_due from public.auction_bids where final_bidder_id = p_bidder and is_final;
  if v_due <= 0 then raise exception 'This bidder has not won any quilts.'; end if;
  select coalesce(sum(round((x->>'amount')::numeric, 2)), 0) into v_paid from jsonb_array_elements(p_payments) x;
  if v_paid <> v_due then raise exception 'The amount entered does not match the total due.'; end if;

  insert into public.auction_checkouts (year, bidder_id, total_due, confirmed_by)
    values (y, p_bidder, v_due, public.current_member_id()) returning id into v_id;
  insert into public.auction_payments (checkout_id, amount, method, reference)
    select v_id, (x->>'amount')::numeric, x->>'method', nullif(btrim(coalesce(x->>'reference', '')), '')
      from jsonb_array_elements(p_payments) x;
  insert into public.auction_deliveries (checkout_id, quilt_id)
    select v_id, quilt_id from public.auction_bids where final_bidder_id = p_bidder and is_final;
  return v_id;
end $$;

-- returns true if this quilt belongs to the bidder's checkout and is now marked delivered
create or replace function public.auction_deliver(p_bidder uuid, p_quilt_number int)
returns boolean language plpgsql security definer set search_path = public as $$
declare y int := public.auction_year();
begin
  if not public.auction_can(y, 'delivery') then raise exception 'not allowed'; end if;
  update public.auction_deliveries d set delivered_at = coalesce(d.delivered_at, now())
    from public.auction_checkouts c, public.auction_quilts q
   where d.checkout_id = c.id and c.bidder_id = p_bidder and c.year = y
     and q.id = d.quilt_id and q.quilt_number = p_quilt_number;
  return found;
end $$;

-- clear the current year's trial entries (earlier years are never touched)
create or replace function public.auction_clear_practice(p_year int, p_keep_contacts boolean, p_phrase text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.auction_manager() then raise exception 'not allowed'; end if;
  if p_year is distinct from public.auction_year() then raise exception 'Only the current auction can be cleared.'; end if;
  if p_phrase is distinct from 'RESET' then raise exception 'Type RESET in capital letters to confirm.'; end if;
  update public.auction_events set data_locked = false, locked_at = null, locked_by = null where year = p_year;
  delete from public.auction_checkouts where year = p_year;   -- payments and deliveries go with them
  delete from public.auction_bids where year = p_year;
  delete from public.auction_quilts where year = p_year;
  delete from public.auction_cards where year = p_year;
  if coalesce(p_keep_contacts, false) then
    update public.auction_bidders set bidder_number = null, has_card = false where year = p_year;
  else
    delete from public.auction_bidders where year = p_year;
  end if;
end $$;

do $$
declare f text;
begin
  foreach f in array array['auction_my_roles()','auction_member_choices()','auction_volunteer_list(int)','auction_bid_list()',
      'auction_enter_bid(uuid,int,numeric,int)','auction_reset_bid(uuid)','auction_checkout(uuid,jsonb)',
      'auction_deliver(uuid,int)','auction_clear_practice(int,boolean,text)','auction_next_number(int,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- ---------- quilt photos (private) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('auction-photos', 'auction-photos', false, 2097152, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists auction_photos_select on storage.objects;
create policy auction_photos_select on storage.objects for select to authenticated
  using (bucket_id = 'auction-photos' and public.auction_anyone(public.auction_year()));
drop policy if exists auction_photos_insert on storage.objects;
create policy auction_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt'));
drop policy if exists auction_photos_update on storage.objects;
create policy auction_photos_update on storage.objects for update to authenticated
  using (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt'))
  with check (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt'));
drop policy if exists auction_photos_delete on storage.objects;
create policy auction_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'auction-photos' and public.auction_can(public.auction_year(), 'quilt'));

commit;
