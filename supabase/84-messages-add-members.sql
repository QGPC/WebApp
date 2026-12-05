-- 84-messages-add-members.sql  (run once in the Supabase SQL editor, after 83)
-- Members can be added to a group after it starts (Rex, 2026-12-05):
--   * anyone currently in the group may add; groups only, never a one-to-one; 24 people at most;
--   * a person who is added sees only messages sent from then on (also if they had left and are added back);
--   * the conversation shows who added whom;
--   * the same Allow messages, block and current-membership rules as New message.
-- Adds two columns (conversation_members.added_by, conversations.additions) and no new tables, so the
-- backup, restore and Reset the Site lists do not change.
-- Safe to run more than once. If 43 or 56 is ever run again, run 83 and then this file again afterward.

begin;

alter table public.conversation_members add column if not exists added_by uuid references public.members (id) on delete set null;
alter table public.conversations        add column if not exists additions jsonb not null default '[]'::jsonb;

-- ---------- who can I add to this group? ----------
-- The same list as New message (messaging_directory), less the people already in the group.
create or replace function public.conversation_add_candidates(p_conversation uuid)
returns table (id uuid, first_name text, last_name text)
language plpgsql stable security definer set search_path = public as $$
declare me uuid := public._msg_me();
begin
  if not exists (select 1 from public.conversation_members cm join public.conversations c on c.id = cm.conversation_id
                  where cm.conversation_id = p_conversation and cm.member_id = me and cm.left_at is null and c.is_group) then
    raise exception 'You can only add members to a group conversation that you are in.';
  end if;
  return query
    select d.id, d.first_name, d.last_name
      from public.messaging_directory() d
     where not exists (select 1 from public.conversation_members x
                        where x.conversation_id = p_conversation and x.member_id = d.id and x.left_at is null);
end $$;

-- ---------- add members to a group ----------
-- Anyone in the group may add. A person added (or added back) sees only messages sent from then on.
create or replace function public.add_conversation_members(p_conversation uuid, p_members uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare
  me     uuid := public._msg_me();
  rec    uuid[];
  n      int;
  inside int;
begin
  -- lock the conversation so two people adding at once cannot pass the limit together
  perform 1 from public.conversations where id = p_conversation and is_group for update;
  if not found or not exists (select 1 from public.conversation_members
                               where conversation_id = p_conversation and member_id = me and left_at is null) then
    raise exception 'You can only add members to a group conversation that you are in.';
  end if;
  perform public._msg_can_send(me);

  -- people already in the group are skipped
  select coalesce(array_agg(distinct x), '{}') into rec
    from unnest(coalesce(p_members, '{}')) x
   where x is not null and x <> me
     and not exists (select 1 from public.conversation_members cm
                      where cm.conversation_id = p_conversation and cm.member_id = x and cm.left_at is null);
  n := coalesce(array_length(rec, 1), 0);
  if n = 0 then raise exception 'Choose at least one member to add.'; end if;

  select count(*) into inside from public.conversation_members
   where conversation_id = p_conversation and left_at is null;
  if inside + n > 24 then raise exception 'A group can have up to 24 people, including you.'; end if;

  if exists (select 1 from unnest(rec) r(rid)
              where not exists (select 1 from public.messaging_directory() d where d.id = r.rid)) then
    raise exception 'One or more of those members cannot receive private messages.';
  end if;

  insert into public.conversation_members (conversation_id, member_id, joined_at, last_read_at, left_at, added_by)
  select p_conversation, r, now(), null, null, me from unnest(rec) r
  on conflict (conversation_id, member_id) do update
    set joined_at = excluded.joined_at, last_read_at = null, left_at = null, added_by = excluded.added_by;

  update public.conversations
     set additions = additions || (select jsonb_agg(jsonb_build_object('member_id', r, 'by_id', me, 'at', now())) from unnest(rec) r)
   where id = p_conversation;
  return n;
end $$;

revoke all on function public.conversation_add_candidates(uuid), public.add_conversation_members(uuid, uuid[])
  from public, anon;
grant execute on function public.conversation_add_candidates(uuid), public.add_conversation_members(uuid, uuid[])
  to authenticated;

-- ---------- replaced: each person sees only messages from when they joined ----------
create or replace function public.my_conversations()
returns table (id uuid, title text, is_group boolean, participants jsonb, last_body text, last_sender text,
               last_sent_at timestamptz, last_deleted boolean, unread int)
language plpgsql stable security definer set search_path = public as $$
declare me uuid := public._msg_me();
begin
  return query
    select c.id, c.title, c.is_group,
           coalesce((select jsonb_agg(jsonb_build_object('id', p.member_id, 'name', pm.first_name || ' ' || pm.last_name)
                                      order by lower(pm.first_name), lower(pm.last_name))
                       from public.conversation_members p
                       join public.members pm on pm.id = p.member_id
                      where p.conversation_id = c.id and p.left_at is null and p.member_id <> me), '[]'::jsonb),
           case when lm.sent_at is null and cm.added_by is not null then 'You were added to this group'
                when lm.deleted_at is null then lm.body else null end,
           case when lm.sent_at is null then null else coalesce(sm.first_name, 'Former member') end,
           greatest(coalesce(lm.sent_at, c.created_at), cm.joined_at),
           coalesce(lm.deleted_at is not null, false),
           (select count(*)::int from public.messages m
             where m.conversation_id = c.id
               and m.sent_at >= cm.joined_at
               and m.sender_id is distinct from me
               and m.deleted_at is null
               and (cm.last_read_at is null or m.sent_at > cm.last_read_at)
               and not exists (select 1 from public.message_blocks b where b.blocker_id = me and b.blocked_id = m.sender_id))
             -- being added counts as one unread until the conversation is opened
             + (case when cm.added_by is not null and cm.last_read_at is null then 1 else 0 end)
      from public.conversation_members cm
      join public.conversations c on c.id = cm.conversation_id
      left join lateral (
        select m.body, m.sent_at, m.deleted_at, m.sender_id
          from public.messages m
         where m.conversation_id = c.id
           and m.sent_at >= cm.joined_at
           and not exists (select 1 from public.message_blocks b where b.blocker_id = me and b.blocked_id = m.sender_id)
         order by m.sent_at desc, m.id desc limit 1) lm on true
      left join public.members sm on sm.id = lm.sender_id
     where cm.member_id = me and cm.left_at is null
     order by greatest(coalesce(lm.sent_at, c.created_at), cm.joined_at) desc;
end $$;

create or replace function public.conversation_thread(p_conversation uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me uuid := public._msg_me(); j jsonb; since timestamptz;
begin
  select joined_at into since from public.conversation_members
   where conversation_id = p_conversation and member_id = me and left_at is null;
  if not found then
    raise exception 'You are not part of that conversation.';
  end if;
  select jsonb_build_object(
    'id', c.id, 'title', c.title, 'is_group', c.is_group,
    'can_send', not exists (select 1 from public.member_messaging where member_id = me and suspended),
    'participants', coalesce((select jsonb_agg(jsonb_build_object('id', p.member_id, 'name', pm.first_name || ' ' || pm.last_name, 'me', p.member_id = me)
                                               order by lower(pm.first_name), lower(pm.last_name))
                                from public.conversation_members p
                                join public.members pm on pm.id = p.member_id
                               where p.conversation_id = c.id and p.left_at is null), '[]'::jsonb),
    'added', coalesce((
      select jsonb_agg(jsonb_build_object(
               'at', a->>'at',
               'member', coalesce(am.first_name || ' ' || am.last_name, 'Former member'),
               'by', coalesce(ab.first_name || ' ' || ab.last_name, 'Former member'),
               'me', a->>'member_id' = me::text, 'by_me', a->>'by_id' = me::text)
             order by (a->>'at')::timestamptz)
        from jsonb_array_elements(c.additions) a
        left join public.members am on am.id = (a->>'member_id')::uuid
        left join public.members ab on ab.id = (a->>'by_id')::uuid
       where (a->>'at')::timestamptz >= since), '[]'::jsonb),
    'messages', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'sender_id', t.sender_id,
               'sender', coalesce(t.first_name || ' ' || t.last_name, 'Former member'),
               'mine', t.sender_id = me,
               'body', case when t.deleted_at is null then t.body else null end,
               'sent_at', t.sent_at, 'deleted', t.deleted_at is not null, 'removed', t.removed_by_admin,
               'reported', exists (select 1 from public.message_reports r where r.message_id = t.id and r.reported_by = me))
             order by t.sent_at, t.id)
        from (select m.*, sm.first_name, sm.last_name
                from public.messages m
                left join public.members sm on sm.id = m.sender_id
               where m.conversation_id = c.id
                 and m.sent_at >= since
                 and not exists (select 1 from public.message_blocks b where b.blocker_id = me and b.blocked_id = m.sender_id)
               order by m.sent_at desc, m.id desc limit 500) t), '[]'::jsonb))
    into j
    from public.conversations c where c.id = p_conversation;
  return j;
end $$;

create or replace function public.unread_message_count()
returns int language plpgsql stable security definer set search_path = public as $$
declare me uuid := public._msg_me();
begin
  return (select count(*)::int from public.conversation_members
           where member_id = me and left_at is null and added_by is not null and last_read_at is null)
       + coalesce((
    select count(*)::int
      from public.conversation_members cm
      join public.messages m on m.conversation_id = cm.conversation_id
     where cm.member_id = me and cm.left_at is null
       and m.sent_at >= cm.joined_at
       and m.sender_id is distinct from me and m.deleted_at is null
       and (cm.last_read_at is null or m.sent_at > cm.last_read_at)
       and not exists (select 1 from public.message_blocks b where b.blocker_id = me and b.blocked_id = m.sender_id)), 0);
end $$;

create or replace function public.report_message(p_message uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare
  me    uuid := public._msg_me();
  since timestamptz;
  m     public.messages;
  snap  jsonb;
  why   text := nullif(btrim(coalesce(p_reason, '')), '');
  n     int;
begin
  select * into m from public.messages where id = p_message;
  if not found then raise exception 'That message could not be found.'; end if;
  select joined_at into since from public.conversation_members
   where conversation_id = m.conversation_id and member_id = me and left_at is null;
  if not found or m.sent_at < since then
    raise exception 'That message could not be found.';
  end if;
  if m.sender_id is not distinct from me then raise exception 'You cannot report your own message.'; end if;
  if m.deleted_at is not null then raise exception 'That message has been deleted.'; end if;
  if why is not null and length(why) > 1000 then raise exception 'Please keep the reason under 1000 characters.'; end if;

  -- save the message and the two before and after NOW, so deleting it later does not erase what the Administrators need
  with ordered as (
    select x.*, sm.first_name, sm.last_name, row_number() over (order by x.sent_at, x.id) rn
      from public.messages x left join public.members sm on sm.id = x.sender_id
     where x.conversation_id = m.conversation_id and x.sent_at >= since),
  target as (select rn from ordered where id = p_message)
  select jsonb_agg(jsonb_build_object(
           'sender', coalesce(o.first_name || ' ' || o.last_name, 'Former member'),
           'body', case when o.deleted_at is null then o.body else null end,
           'sent_at', o.sent_at, 'deleted', o.deleted_at is not null,
           'reported', o.id = p_message) order by o.rn)
    into snap
    from ordered o, target t where o.rn between t.rn - 2 and t.rn + 2;

  insert into public.message_reports (message_id, reported_by, reported_member_id, reason, snapshot)
  values (p_message, me, m.sender_id, why, coalesce(snap, '[]'::jsonb))
  on conflict (message_id, reported_by) do nothing;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'You have already reported that message.'; end if;
end $$;

commit;
