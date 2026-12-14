-- TAFI SYSTEM SUPABASE SCHEMA - PART 18 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: employee_app_messaging.sql =====
begin;

-- Run after employee_app_authentication.sql and employee_app_data_access.sql.
-- Chat identity is always derived from the validated employee-app session.

do $$
begin
  if to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Run supabase/employee_app_data_access.sql before employee_app_messaging.sql';
  end if;

  if to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null then
    raise exception
      'Employee app session, account, employee, and branch tables are required';
  end if;
end;
$$;

create table if not exists public.employee_app_chat_conversation (
  id uuid primary key default gen_random_uuid(),
  conversation_type text not null
    check (conversation_type in ('direct', 'group')),
  title text,
  created_by_employee_id uuid not null
    references public.employee(id) on delete restrict,
  direct_employee_low_id uuid
    references public.employee(id) on delete restrict,
  direct_employee_high_id uuid
    references public.employee(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_message_at timestamptz,
  constraint employee_app_chat_conversation_shape_check check (
    (
      conversation_type = 'direct'
      and title is null
      and direct_employee_low_id is not null
      and direct_employee_high_id is not null
      and direct_employee_low_id < direct_employee_high_id
    )
    or
    (
      conversation_type = 'group'
      and nullif(trim(title), '') is not null
      and char_length(trim(title)) <= 100
      and direct_employee_low_id is null
      and direct_employee_high_id is null
    )
  )
);

create unique index if not exists employee_app_chat_direct_pair_uidx
  on public.employee_app_chat_conversation (
    direct_employee_low_id,
    direct_employee_high_id
  )
  where conversation_type = 'direct';

create index if not exists employee_app_chat_conversation_recent_idx
  on public.employee_app_chat_conversation (last_message_at desc, created_at desc);

create table if not exists public.employee_app_chat_participant (
  conversation_id uuid not null
    references public.employee_app_chat_conversation(id) on delete cascade,
  employee_id uuid not null
    references public.employee(id) on delete restrict,
  member_role text not null default 'member'
    check (member_role in ('admin', 'member')),
  joined_at timestamptz not null default now(),
  last_read_at timestamptz not null default now(),
  left_at timestamptz,
  added_by_employee_id uuid
    references public.employee(id) on delete restrict,
  primary key (conversation_id, employee_id)
);

create index if not exists employee_app_chat_participant_employee_idx
  on public.employee_app_chat_participant (employee_id, left_at, conversation_id);

create table if not exists public.employee_app_chat_message (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null,
  sender_employee_id uuid not null,
  body text not null
    check (
      char_length(trim(body)) between 1 and 4000
      and body = trim(body)
    ),
  sent_at timestamptz not null default now(),
  constraint employee_app_chat_message_sender_fk
    foreign key (conversation_id, sender_employee_id)
    references public.employee_app_chat_participant(conversation_id, employee_id)
    on delete restrict
);

create index if not exists employee_app_chat_message_recent_idx
  on public.employee_app_chat_message (conversation_id, sent_at desc, id desc);

alter table public.employee_app_chat_conversation enable row level security;
alter table public.employee_app_chat_participant enable row level security;
alter table public.employee_app_chat_message enable row level security;

revoke all on table public.employee_app_chat_conversation,
  public.employee_app_chat_participant,
  public.employee_app_chat_message
from public, anon, authenticated;

create or replace function public.employee_app_chat_list_contacts(
  p_session_token uuid,
  p_search text default null,
  p_offset integer default 0,
  p_limit integer default 50
)
returns table (
  employee_id uuid,
  employee_code text,
  employee_name text,
  branch_name text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Invalid contact pagination';
  end if;

  return query
  select employee.id,
    employee.employee_code,
    employee.name,
    branch.name
  from public.employee as employee
  join public.branch as branch
    on branch.id = employee.branch_id
  where employee.id <> v_employee_id
    and employee.employment_status = 'active'
    and exists (
      select 1
      from public.employee_account as account
      where account.employee_id = employee.id
    )
    and (
      nullif(trim(p_search), '') is null
      or employee.name ilike '%' || trim(p_search) || '%'
      or employee.employee_code ilike '%' || trim(p_search) || '%'
      or branch.name ilike '%' || trim(p_search) || '%'
    )
  order by employee.name, employee.employee_code
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.employee_app_chat_start_direct(
  p_session_token uuid,
  p_other_employee_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_low_id uuid;
  v_high_id uuid;
  v_conversation_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if p_other_employee_id is null or p_other_employee_id = v_employee_id then
    raise exception 'Choose another employee for a direct conversation';
  end if;

  if not exists (
    select 1
    from public.employee as employee
    where employee.id = p_other_employee_id
      and employee.employment_status = 'active'
      and exists (
        select 1
        from public.employee_account as account
        where account.employee_id = employee.id
      )
  ) then
    raise exception 'The selected employee cannot use employee chat';
  end if;

  if v_employee_id < p_other_employee_id then
    v_low_id := v_employee_id;
    v_high_id := p_other_employee_id;
  else
    v_low_id := p_other_employee_id;
    v_high_id := v_employee_id;
  end if;

  insert into public.employee_app_chat_conversation (
    conversation_type,
    created_by_employee_id,
    direct_employee_low_id,
    direct_employee_high_id
  )
  values ('direct', v_employee_id, v_low_id, v_high_id)
  on conflict (direct_employee_low_id, direct_employee_high_id)
    where conversation_type = 'direct'
  do nothing;

  select conversation.id
  into v_conversation_id
  from public.employee_app_chat_conversation as conversation
  where conversation.conversation_type = 'direct'
    and conversation.direct_employee_low_id = v_low_id
    and conversation.direct_employee_high_id = v_high_id;

  insert into public.employee_app_chat_participant as existing_participant (
    conversation_id,
    employee_id,
    member_role,
    added_by_employee_id
  )
  values
    (v_conversation_id, v_employee_id, 'member', v_employee_id),
    (v_conversation_id, p_other_employee_id, 'member', v_employee_id)
  on conflict (conversation_id, employee_id) do update
  set joined_at = case
          when existing_participant.left_at is not null then now()
          else existing_participant.joined_at
      end,
      last_read_at = case
          when existing_participant.left_at is not null then now()
          else existing_participant.last_read_at
      end,
      left_at = null;

  return v_conversation_id;
end;
$$;

create or replace function public.employee_app_chat_create_group(
  p_session_token uuid,
  p_title text,
  p_member_employee_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_conversation_id uuid;
  v_member_count integer;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if nullif(trim(p_title), '') is null or char_length(trim(p_title)) > 100 then
    raise exception 'Group title must contain 1 to 100 characters';
  end if;

  if p_member_employee_ids is null or cardinality(p_member_employee_ids) = 0 then
    raise exception 'Choose at least one other employee for the group';
  end if;

  if exists (
    select 1
    from unnest(p_member_employee_ids) as requested(employee_id)
    where requested.employee_id is null
  ) then
    raise exception 'Group member IDs cannot be null';
  end if;

  select count(distinct requested.employee_id)::integer
  into v_member_count
  from unnest(p_member_employee_ids) as requested(employee_id)
  where requested.employee_id <> v_employee_id;

  if v_member_count < 1 or v_member_count > 49 then
    raise exception 'A group must have 2 to 50 employees, including its creator';
  end if;

  if exists (
    select 1
    from unnest(p_member_employee_ids) as requested(employee_id)
    where requested.employee_id <> v_employee_id
      and not exists (
        select 1
        from public.employee as employee
        where employee.id = requested.employee_id
          and employee.employment_status = 'active'
          and exists (
            select 1
            from public.employee_account as account
            where account.employee_id = employee.id
          )
      )
  ) then
    raise exception 'One or more selected employees cannot use employee chat';
  end if;

  insert into public.employee_app_chat_conversation (
    conversation_type,
    title,
    created_by_employee_id
  )
  values ('group', trim(p_title), v_employee_id)
  returning id into v_conversation_id;

  insert into public.employee_app_chat_participant (
    conversation_id,
    employee_id,
    member_role,
    added_by_employee_id
  )
  values (v_conversation_id, v_employee_id, 'admin', v_employee_id);

  insert into public.employee_app_chat_participant (
    conversation_id,
    employee_id,
    member_role,
    added_by_employee_id
  )
  select v_conversation_id,
    selected.employee_id,
    'member',
    v_employee_id
  from (
    select distinct requested.employee_id
    from unnest(p_member_employee_ids) as requested(employee_id)
    where requested.employee_id <> v_employee_id
  ) as selected;

  return v_conversation_id;
end;
$$;

create or replace function public.employee_app_chat_add_members(
  p_session_token uuid,
  p_conversation_id uuid,
  p_member_employee_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_conversation_type text;
  v_active_count integer;
  v_new_count integer;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if p_member_employee_ids is null or cardinality(p_member_employee_ids) = 0 then
    raise exception 'Choose at least one employee to add';
  end if;

  if exists (
    select 1
    from unnest(p_member_employee_ids) as requested(employee_id)
    where requested.employee_id is null or requested.employee_id = v_employee_id
  ) then
    raise exception 'Group member IDs must be other employees';
  end if;

  select conversation.conversation_type
  into v_conversation_type
  from public.employee_app_chat_conversation as conversation
  join public.employee_app_chat_participant as actor
    on actor.conversation_id = conversation.id
  where conversation.id = p_conversation_id
    and actor.employee_id = v_employee_id
    and actor.member_role = 'admin'
    and actor.left_at is null
  for update of conversation;

  if not found or v_conversation_type <> 'group' then
    raise exception 'Only an active group admin can add members';
  end if;

  if exists (
    select 1
    from unnest(p_member_employee_ids) as requested(employee_id)
    where not exists (
      select 1
      from public.employee as employee
      where employee.id = requested.employee_id
        and employee.employment_status = 'active'
        and exists (
          select 1
          from public.employee_account as account
          where account.employee_id = employee.id
        )
    )
  ) then
    raise exception 'One or more selected employees cannot use employee chat';
  end if;

  select count(*)::integer
  into v_active_count
  from public.employee_app_chat_participant as participant
  where participant.conversation_id = p_conversation_id
    and participant.left_at is null;

  select count(distinct requested.employee_id)::integer
  into v_new_count
  from unnest(p_member_employee_ids) as requested(employee_id)
  where not exists (
    select 1
    from public.employee_app_chat_participant as participant
    where participant.conversation_id = p_conversation_id
      and participant.employee_id = requested.employee_id
      and participant.left_at is null
  );

  if v_active_count + v_new_count > 50 then
    raise exception 'A group cannot have more than 50 active members';
  end if;

  insert into public.employee_app_chat_participant as existing_participant (
    conversation_id,
    employee_id,
    member_role,
    joined_at,
    last_read_at,
    left_at,
    added_by_employee_id
  )
  select p_conversation_id,
    selected.employee_id,
    'member',
    now(),
    now(),
    null,
    v_employee_id
  from (
    select distinct requested.employee_id
    from unnest(p_member_employee_ids) as requested(employee_id)
  ) as selected
  on conflict (conversation_id, employee_id) do update
  set member_role = 'member',
      joined_at = now(),
      last_read_at = now(),
      left_at = null,
      added_by_employee_id = v_employee_id
  where existing_participant.left_at is not null;

  update public.employee_app_chat_conversation as conversation
  set updated_at = now()
  where conversation.id = p_conversation_id;

  return v_new_count;
end;
$$;

create or replace function public.employee_app_chat_remove_member(
  p_session_token uuid,
  p_conversation_id uuid,
  p_member_employee_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_conversation_type text;
  v_target_role text;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  select conversation.conversation_type
  into v_conversation_type
  from public.employee_app_chat_conversation as conversation
  join public.employee_app_chat_participant as actor
    on actor.conversation_id = conversation.id
  where conversation.id = p_conversation_id
    and actor.employee_id = v_employee_id
    and actor.member_role = 'admin'
    and actor.left_at is null
  for update of conversation;

  if not found or v_conversation_type <> 'group' then
    raise exception 'Only an active group admin can remove members';
  end if;

  if p_member_employee_id is null or p_member_employee_id = v_employee_id then
    raise exception 'Use the leave-group action to remove yourself';
  end if;

  select participant.member_role
  into v_target_role
  from public.employee_app_chat_participant as participant
  where participant.conversation_id = p_conversation_id
    and participant.employee_id = p_member_employee_id
    and participant.left_at is null;

  if not found then
    raise exception 'The selected employee is not an active group member';
  end if;

  if v_target_role = 'admin' and not exists (
    select 1
    from public.employee_app_chat_participant as other_admin
    where other_admin.conversation_id = p_conversation_id
      and other_admin.employee_id <> p_member_employee_id
      and other_admin.member_role = 'admin'
      and other_admin.left_at is null
  ) then
    raise exception 'Promote another admin before removing the only admin';
  end if;

  update public.employee_app_chat_participant as participant
  set left_at = now()
  where participant.conversation_id = p_conversation_id
    and participant.employee_id = p_member_employee_id
    and participant.left_at is null;

  update public.employee_app_chat_conversation as conversation
  set updated_at = now()
  where conversation.id = p_conversation_id;

  return true;
end;
$$;

create or replace function public.employee_app_chat_leave_group(
  p_session_token uuid,
  p_conversation_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_conversation_type text;
  v_member_role text;
  v_next_admin_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  select conversation.conversation_type,
    participant.member_role
  into v_conversation_type, v_member_role
  from public.employee_app_chat_conversation as conversation
  join public.employee_app_chat_participant as participant
    on participant.conversation_id = conversation.id
  where conversation.id = p_conversation_id
    and participant.employee_id = v_employee_id
    and participant.left_at is null
  for update of conversation;

  if not found or v_conversation_type <> 'group' then
    raise exception 'Only an active group member can leave a group';
  end if;

  if v_member_role = 'admin' then
    select participant.employee_id
    into v_next_admin_employee_id
    from public.employee_app_chat_participant as participant
    where participant.conversation_id = p_conversation_id
      and participant.employee_id <> v_employee_id
      and participant.left_at is null
    order by participant.joined_at, participant.employee_id
    limit 1;

    if v_next_admin_employee_id is not null then
      update public.employee_app_chat_participant as participant
      set member_role = 'admin'
      where participant.conversation_id = p_conversation_id
        and participant.employee_id = v_next_admin_employee_id
        and participant.left_at is null;
    end if;
  end if;

  update public.employee_app_chat_participant as participant
  set left_at = now()
  where participant.conversation_id = p_conversation_id
    and participant.employee_id = v_employee_id
    and participant.left_at is null;

  update public.employee_app_chat_conversation as conversation
  set updated_at = now()
  where conversation.id = p_conversation_id;

  return true;
end;
$$;

create or replace function public.employee_app_chat_list_conversations(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 50
)
returns table (
  conversation_id uuid,
  conversation_type text,
  title text,
  other_employee_id uuid,
  other_employee_name text,
  other_branch_name text,
  last_message_id uuid,
  last_message_body text,
  last_message_sender_id uuid,
  last_message_at timestamptz,
  unread_count bigint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Invalid conversation pagination';
  end if;

  return query
  select conversation.id,
    conversation.conversation_type,
    conversation.title,
    peer.employee_id,
    peer.employee_name,
    peer.branch_name,
    latest.id,
    latest.body,
    latest.sender_employee_id,
    latest.sent_at,
    (
      select count(*)::bigint
      from public.employee_app_chat_message as unread
      where unread.conversation_id = conversation.id
        and unread.sender_employee_id <> v_employee_id
        and unread.sent_at >= membership.joined_at
        and unread.sent_at > membership.last_read_at
    )
  from public.employee_app_chat_participant as membership
  join public.employee_app_chat_conversation as conversation
    on conversation.id = membership.conversation_id
  left join lateral (
    select other_employee.id as employee_id,
      other_employee.name as employee_name,
      branch.name as branch_name
    from public.employee_app_chat_participant as other_membership
    join public.employee as other_employee
      on other_employee.id = other_membership.employee_id
    join public.branch as branch
      on branch.id = other_employee.branch_id
    where other_membership.conversation_id = conversation.id
      and other_membership.employee_id <> v_employee_id
      and other_membership.left_at is null
    order by other_membership.joined_at, other_employee.id
    limit 1
  ) as peer on conversation.conversation_type = 'direct'
  left join lateral (
    select message.id,
      message.body,
      message.sender_employee_id,
      message.sent_at
    from public.employee_app_chat_message as message
    where message.conversation_id = conversation.id
      and message.sent_at >= membership.joined_at
    order by message.sent_at desc, message.id desc
    limit 1
  ) as latest on true
  where membership.employee_id = v_employee_id
    and membership.left_at is null
  order by coalesce(conversation.last_message_at, conversation.created_at) desc,
    conversation.id
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.employee_app_chat_list_messages(
  p_session_token uuid,
  p_conversation_id uuid,
  p_before_message_id uuid default null,
  p_limit integer default 50
)
returns table (
  message_id uuid,
  sender_employee_id uuid,
  sender_employee_name text,
  message_body text,
  sent_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_joined_at timestamptz;
  v_before_sent_at timestamptz;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Message page size must be from 1 to 100';
  end if;

  select participant.joined_at
  into v_joined_at
  from public.employee_app_chat_participant as participant
  where participant.conversation_id = p_conversation_id
    and participant.employee_id = v_employee_id
    and participant.left_at is null;

  if not found then
    raise exception 'You are not an active member of this conversation'
      using errcode = '42501';
  end if;

  if p_before_message_id is not null then
    select message.sent_at
    into v_before_sent_at
    from public.employee_app_chat_message as message
    where message.id = p_before_message_id
      and message.conversation_id = p_conversation_id
      and message.sent_at >= v_joined_at;

    if not found then
      raise exception 'The message cursor does not belong to this conversation';
    end if;
  end if;

  update public.employee_app_chat_participant as participant
  set last_read_at = greatest(participant.last_read_at, now())
  where participant.conversation_id = p_conversation_id
    and participant.employee_id = v_employee_id
    and participant.left_at is null;

  return query
  select message.id,
    message.sender_employee_id,
    employee.name,
    message.body,
    message.sent_at
  from public.employee_app_chat_message as message
  join public.employee as employee
    on employee.id = message.sender_employee_id
  where message.conversation_id = p_conversation_id
    and message.sent_at >= v_joined_at
    and (
      p_before_message_id is null
      or (message.sent_at, message.id) < (v_before_sent_at, p_before_message_id)
    )
  order by message.sent_at desc, message.id desc
  limit p_limit;
end;
$$;

create or replace function public.employee_app_chat_send_message(
  p_session_token uuid,
  p_conversation_id uuid,
  p_body text
)
returns table (
  message_id uuid,
  conversation_id uuid,
  sender_employee_id uuid,
  message_body text,
  sent_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_sent_at timestamptz;
  v_message_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if nullif(trim(p_body), '') is null or char_length(trim(p_body)) > 4000 then
    raise exception 'Message must contain 1 to 4000 characters';
  end if;

  if not exists (
    select 1
    from public.employee_app_chat_participant as participant
    where participant.conversation_id = p_conversation_id
      and participant.employee_id = v_employee_id
      and participant.left_at is null
  ) then
    raise exception 'You are not an active member of this conversation'
      using errcode = '42501';
  end if;

  insert into public.employee_app_chat_message (
    conversation_id,
    sender_employee_id,
    body
  )
  values (p_conversation_id, v_employee_id, trim(p_body))
  returning id, employee_app_chat_message.sent_at
  into v_message_id, v_sent_at;

  update public.employee_app_chat_conversation as conversation
  set last_message_at = greatest(
        coalesce(conversation.last_message_at, v_sent_at),
        v_sent_at
      ),
      updated_at = greatest(conversation.updated_at, v_sent_at)
  where conversation.id = p_conversation_id;

  return query
  select message.id,
    message.conversation_id,
    message.sender_employee_id,
    message.body,
    message.sent_at
  from public.employee_app_chat_message as message
  where message.id = v_message_id;
end;
$$;

revoke all on function public.employee_app_chat_list_contacts(uuid, text, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_start_direct(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_create_group(uuid, text, uuid[])
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_add_members(uuid, uuid, uuid[])
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_remove_member(uuid, uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_leave_group(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_list_conversations(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_list_messages(uuid, uuid, uuid, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_chat_send_message(uuid, uuid, text)
  from public, anon, authenticated;

grant execute on function public.employee_app_chat_list_contacts(uuid, text, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_chat_start_direct(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_chat_create_group(uuid, text, uuid[])
  to anon, authenticated;
grant execute on function public.employee_app_chat_add_members(uuid, uuid, uuid[])
  to anon, authenticated;
grant execute on function public.employee_app_chat_remove_member(uuid, uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_chat_leave_group(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_chat_list_conversations(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_chat_list_messages(uuid, uuid, uuid, integer)
  to anon, authenticated;
grant execute on function public.employee_app_chat_send_message(uuid, uuid, text)
  to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: employee_app_social_feed.sql =====
begin;

-- Run after employee_app_authentication.sql,
-- employee_app_data_access.sql, and tafi_admin_management.sql.
do $$
begin
  if to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.tafi_admin_session') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply employee app authentication/data access and TAFI Admin migrations first.';
  end if;
end;
$$;

create table if not exists public.employee_feed_post (
  id uuid primary key default gen_random_uuid(),
  author_employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  post_text text not null default ''
    check (char_length(post_text) <= 5000),
  created_at timestamptz not null default now()
);

create index if not exists employee_feed_post_recent_idx
  on public.employee_feed_post (created_at desc, id desc);

create table if not exists public.employee_feed_post_media (
  post_id uuid primary key
    references public.employee_feed_post(id) on delete cascade,
  content_type text not null
    check (content_type in ('image/jpeg', 'image/png', 'image/webp')),
  image_data bytea not null
    check (octet_length(image_data) between 1 and 2097152),
  created_at timestamptz not null default now()
);

create table if not exists public.employee_feed_comment (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null
    references public.employee_feed_post(id) on delete cascade,
  author_employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  comment_text text not null
    check (
      char_length(trim(comment_text)) between 1 and 2000
      and comment_text = trim(comment_text)
    ),
  created_at timestamptz not null default now()
);

create index if not exists employee_feed_comment_post_recent_idx
  on public.employee_feed_comment (post_id, created_at, id);

create table if not exists public.employee_feed_reaction (
  post_id uuid not null
    references public.employee_feed_post(id) on delete cascade,
  employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  reaction_type text not null
    check (reaction_type in ('like', 'love', 'care', 'haha', 'wow', 'sad', 'angry')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (post_id, employee_account_id)
);

create index if not exists employee_feed_reaction_post_type_idx
  on public.employee_feed_reaction (post_id, reaction_type);

alter table public.employee_feed_post enable row level security;
alter table public.employee_feed_post_media enable row level security;
alter table public.employee_feed_comment enable row level security;
alter table public.employee_feed_reaction enable row level security;

revoke all on table public.employee_feed_post,
  public.employee_feed_post_media,
  public.employee_feed_comment,
  public.employee_feed_reaction
from public, anon, authenticated;

create or replace function public.employee_app_create_feed_post(
  p_session_token uuid,
  p_post_text text default null,
  p_image_content_type text default null,
  p_image_base64 text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '30s'
as $$
declare
  v_employee_id uuid;
  v_employee_account_id uuid;
  v_post_text text := nullif(trim(p_post_text), '');
  v_image_data bytea;
  v_post_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;

  if v_post_text is not null and char_length(v_post_text) > 5000 then
    raise exception 'Post text must be 5,000 characters or fewer.';
  end if;

  if p_image_base64 is null then
    if p_image_content_type is not null then
      raise exception 'Image content type requires an image.';
    end if;
  else
    if p_image_content_type is null
      or p_image_content_type not in ('image/jpeg', 'image/png', 'image/webp') then
      raise exception 'Choose a JPEG, PNG, or WebP image.';
    end if;
    if length(p_image_base64) = 0 or length(p_image_base64) > 2796204 then
      raise exception 'Post images must be no larger than 2 MB.';
    end if;

    v_image_data := decode(p_image_base64, 'base64');
    if octet_length(v_image_data) = 0 or octet_length(v_image_data) > 2097152 then
      raise exception 'Post images must be no larger than 2 MB.';
    end if;
  end if;

  if v_post_text is null and v_image_data is null then
    raise exception 'Enter post text or attach an image.';
  end if;

  if not exists (
    select 1
    from public.employee as employee
    where employee.id = v_employee_id
      and employee.employment_status = 'active'
  ) then
    raise exception 'An active employee account is required.';
  end if;

  insert into public.employee_feed_post (
    author_employee_account_id,
    post_text
  )
  values (v_employee_account_id, coalesce(v_post_text, ''))
  returning id into v_post_id;

  if v_image_data is not null then
    insert into public.employee_feed_post_media (
      post_id,
      content_type,
      image_data
    )
    values (v_post_id, p_image_content_type, v_image_data);
  end if;

  return v_post_id;
end;
$$;

create or replace function public.employee_app_list_feed_posts(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 20
)
returns table (
  post_id uuid,
  author_employee_id uuid,
  author_name text,
  employee_code text,
  branch_name text,
  post_text text,
  has_image boolean,
  image_content_type text,
  created_at timestamptz,
  reaction_counts jsonb,
  comment_count bigint,
  my_reaction text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
begin
  perform public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 50 then
    raise exception 'Feed pagination must use an offset of zero or greater and a page size from 1 to 50.';
  end if;

  return query
  select post.id,
         employee.id,
         employee.name,
         employee.employee_code,
         branch.name,
         post.post_text,
         media.post_id is not null,
         media.content_type,
         post.created_at,
         coalesce(reaction_summary.reaction_counts, '{}'::jsonb),
         (
           select count(*)::bigint
           from public.employee_feed_comment as comment
           where comment.post_id = post.id
         ),
         my_reaction.reaction_type
  from public.employee_feed_post as post
  join public.employee_account as account
    on account.id = post.author_employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_feed_post_media as media
    on media.post_id = post.id
  left join lateral (
    select jsonb_object_agg(counts.reaction_type, counts.reaction_count) as reaction_counts
    from (
      select reaction.reaction_type, count(*)::integer as reaction_count
      from public.employee_feed_reaction as reaction
      where reaction.post_id = post.id
      group by reaction.reaction_type
    ) as counts
  ) as reaction_summary on true
  left join public.employee_feed_reaction as my_reaction
    on my_reaction.post_id = post.id
    and my_reaction.employee_account_id = v_employee_account_id
  order by post.created_at desc, post.id desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.employee_app_get_feed_post_image(
  p_session_token uuid,
  p_post_id uuid
)
returns table (
  content_type text,
  image_base64 text
)
language plpgsql
security definer
set search_path = ''
set statement_timeout = '30s'
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  return query
  select media.content_type,
         encode(media.image_data, 'base64')
  from public.employee_feed_post_media as media
  where media.post_id = p_post_id;
end;
$$;

create or replace function public.employee_app_list_feed_comments(
  p_session_token uuid,
  p_post_id uuid,
  p_offset integer default 0,
  p_limit integer default 50
)
returns table (
  comment_id uuid,
  post_id uuid,
  author_employee_id uuid,
  author_name text,
  employee_code text,
  branch_name text,
  comment_text text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  if p_post_id is null or not exists (
    select 1 from public.employee_feed_post as post where post.id = p_post_id
  ) then
    raise exception 'The selected post was not found.';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Comment pagination must use an offset of zero or greater and a page size from 1 to 100.';
  end if;

  return query
  select comment.id,
         comment.post_id,
         employee.id,
         employee.name,
         employee.employee_code,
         branch.name,
         comment.comment_text,
         comment.created_at
  from public.employee_feed_comment as comment
  join public.employee_account as account
    on account.id = comment.author_employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where comment.post_id = p_post_id
  order by comment.created_at, comment.id
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.employee_app_add_feed_comment(
  p_session_token uuid,
  p_post_id uuid,
  p_comment_text text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_employee_account_id uuid;
  v_comment_text text := nullif(trim(p_comment_text), '');
  v_comment_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_post_id is null or not exists (
    select 1 from public.employee_feed_post as post where post.id = p_post_id
  ) then
    raise exception 'The selected post was not found.';
  end if;
  if v_comment_text is null or char_length(v_comment_text) > 2000 then
    raise exception 'Comment text must contain 1 to 2,000 characters.';
  end if;
  if not exists (
    select 1 from public.employee as employee
    where employee.id = v_employee_id and employee.employment_status = 'active'
  ) then
    raise exception 'An active employee account is required.';
  end if;

  insert into public.employee_feed_comment (
    post_id,
    author_employee_account_id,
    comment_text
  )
  values (p_post_id, v_employee_account_id, v_comment_text)
  returning id into v_comment_id;

  return v_comment_id;
end;
$$;

create or replace function public.employee_app_set_feed_reaction(
  p_session_token uuid,
  p_post_id uuid,
  p_reaction_type text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
begin
  perform public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_post_id is null or not exists (
    select 1 from public.employee_feed_post as post where post.id = p_post_id
  ) then
    raise exception 'The selected post was not found.';
  end if;
  if p_reaction_type is not null and p_reaction_type not in (
    'like', 'love', 'care', 'haha', 'wow', 'sad', 'angry'
  ) then
    raise exception 'Choose a supported post reaction or null to remove your reaction.';
  end if;

  if p_reaction_type is null then
    delete from public.employee_feed_reaction as reaction
    where reaction.post_id = p_post_id
      and reaction.employee_account_id = v_employee_account_id;
    return null;
  end if;

  insert into public.employee_feed_reaction as saved (
    post_id,
    employee_account_id,
    reaction_type
  )
  values (p_post_id, v_employee_account_id, p_reaction_type)
  on conflict (post_id, employee_account_id) do update
  set reaction_type = excluded.reaction_type,
      updated_at = now();

  return p_reaction_type;
end;
$$;

create or replace function public.tafi_admin_list_employee_feed_posts(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 50
)
returns table (
  post_id uuid,
  author_employee_id uuid,
  author_name text,
  employee_code text,
  branch_name text,
  post_text text,
  has_image boolean,
  image_content_type text,
  created_at timestamptz,
  reaction_counts jsonb,
  comment_count bigint
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Post pagination must use an offset of zero or greater and a page size from 1 to 100.';
  end if;

  return query
  select post.id,
         employee.id,
         employee.name,
         employee.employee_code,
         branch.name,
         post.post_text,
         media.post_id is not null,
         media.content_type,
         post.created_at,
         coalesce(reaction_summary.reaction_counts, '{}'::jsonb),
         (
           select count(*)::bigint
           from public.employee_feed_comment as comment
           where comment.post_id = post.id
         )
  from public.employee_feed_post as post
  join public.employee_account as account
    on account.id = post.author_employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_feed_post_media as media
    on media.post_id = post.id
  left join lateral (
    select jsonb_object_agg(counts.reaction_type, counts.reaction_count) as reaction_counts
    from (
      select reaction.reaction_type, count(*)::integer as reaction_count
      from public.employee_feed_reaction as reaction
      where reaction.post_id = post.id
      group by reaction.reaction_type
    ) as counts
  ) as reaction_summary on true
  order by post.created_at desc, post.id desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.tafi_admin_get_employee_feed_post_image(
  p_session_token uuid,
  p_post_id uuid
)
returns table (
  content_type text,
  image_base64 text
)
language plpgsql
security definer
set search_path = ''
set statement_timeout = '30s'
as $$
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;

  return query
  select media.content_type,
         encode(media.image_data, 'base64')
  from public.employee_feed_post_media as media
  where media.post_id = p_post_id;
end;
$$;

create or replace function public.tafi_admin_delete_employee_feed_post(
  p_session_token uuid,
  p_post_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_post_id is null then
    raise exception 'A post is required.';
  end if;

  delete from public.employee_feed_post as post
  where post.id = p_post_id;

  return found;
end;
$$;

revoke all on function public.employee_app_create_feed_post(uuid, text, text, text)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_feed_posts(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_feed_post_image(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_feed_comments(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_add_feed_comment(uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.employee_app_set_feed_reaction(uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_employee_feed_posts(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_get_employee_feed_post_image(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_employee_feed_post(uuid, uuid)
  from public, anon, authenticated;

grant execute on function public.employee_app_create_feed_post(uuid, text, text, text)
  to anon, authenticated;
grant execute on function public.employee_app_list_feed_posts(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_get_feed_post_image(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_feed_comments(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_add_feed_comment(uuid, uuid, text)
  to anon, authenticated;
grant execute on function public.employee_app_set_feed_reaction(uuid, uuid, text)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_employee_feed_posts(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_get_employee_feed_post_image(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_delete_employee_feed_post(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: guest_expense_read_only.sql =====
-- Run after Guest accounts, Branch CDJ, TAFI CDJ, and AP Subsidiary Ledger migrations.
begin;

do $$
begin
  if to_regclass('public.guest_session') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.branch_cdj') is null
    or to_regclass('public.branch_daily_summary_cdj') is null
    or to_regclass('public.tafi_cdj') is null
    or to_regclass('public.tafi_ap_subsidiary_ledger') is null then
    raise exception 'Install Guest accounts and Expense migrations first.';
  end if;
end;
$$;

create or replace function public.guest_assert_expense_session(
  p_session_token uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.guest_session as guest_session
    where guest_session.session_token = p_session_token
      and guest_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired Guest session' using errcode = '28000';
  end if;
end;
$$;

create or replace function public.guest_assert_expense_branch(
  p_session_token uuid,
  p_branch_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_expense_session(p_session_token);

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
end;
$$;

create or replace function public.guest_list_branch_cdj_entries(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
  branch_id uuid,
  "date" date,
  ref_no text,
  disbursement_voucher_no text,
  description text,
  account_titles text,
  payee_supplier text,
  tin text,
  cash numeric,
  bank_transfer numeric,
  gcash numeric,
  cwt numeric,
  total numeric,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_expense_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Branch Cash Disbursement Journal page range';
  end if;

  return query
  select entry.id,
         entry.branch_id,
         entry."date",
         entry.ref_no,
         entry.disbursement_voucher_no,
         entry.description,
         entry.account_titles,
         entry.payee_supplier,
         entry.tin,
         entry.cash,
         entry.bank_transfer,
         entry.gcash,
         entry.cwt,
         entry.total,
         entry.created_at
  from public.branch_cdj as entry
  where entry.branch_id = p_branch_id
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.guest_list_branch_daily_summary_cdj(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns setof public.branch_daily_summary_cdj
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_expense_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Branch Cash Disbursement Journal summary page range';
  end if;

  return query
  select summary.*
  from public.branch_daily_summary_cdj as summary
  where summary.branch_id = p_branch_id
  order by summary."date" desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.guest_list_tafi_cdj_entries(
  p_session_token uuid,
  p_offset integer,
  p_limit integer
)
returns setof public.tafi_cdj
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_expense_session(p_session_token);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid TAFI Cash Disbursement Journal page range';
  end if;

  return query
  select entry.*
  from public.tafi_cdj as entry
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

drop function if exists public.guest_list_tafi_ap_subsidiary_ledger(uuid);

create or replace function public.guest_list_tafi_ap_subsidiary_ledger(
  p_session_token uuid
)
returns table (
  ledger_id uuid,
  delivery_date date,
  po_no text,
  dv_no text,
  coverage_period text,
  billing_invoice text,
  description text,
  payee_supplier_name text,
  terms text,
  amount numeric,
  discount numeric,
  wth numeric,
  net_amount numeric,
  payment_made numeric,
  check_no text,
  check_date text,
  invoice_no_ref_no text,
  date_payment text,
  balance_due numeric,
  status text,
  remarks text,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_expense_session(p_session_token);

  return query
  select ledger.id,
         ledger.delivery_date,
         ledger.po_no,
         ledger.dv_no,
         ledger.coverage_period,
         ledger.billing_invoice,
         ledger.description,
         ledger.payee_supplier_name,
         ledger.terms,
         ledger.amount,
         ledger.discount,
         ledger.wth,
         ledger.net_amount,
         ledger.payment_made,
         ledger.check_no,
         ledger.check_date,
         ledger.invoice_no_ref_no,
         ledger.date_payment,
         ledger.balance_due,
         ledger.status,
         ledger.remarks,
         ledger.created_at,
         ledger.updated_at
  from public.tafi_ap_subsidiary_ledger as ledger
  order by ledger.delivery_date desc nulls last, ledger.created_at desc;
end;
$$;

revoke all on function public.guest_assert_expense_session(uuid)
  from public, anon, authenticated;
revoke all on function public.guest_assert_expense_branch(uuid, uuid)
  from public, anon, authenticated;

revoke all on function public.guest_list_branch_cdj_entries(uuid, uuid, integer, integer)
  from public;
grant execute on function public.guest_list_branch_cdj_entries(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.guest_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  from public;
grant execute on function public.guest_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.guest_list_tafi_cdj_entries(uuid, integer, integer)
  from public;
grant execute on function public.guest_list_tafi_cdj_entries(uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.guest_list_tafi_ap_subsidiary_ledger(uuid)
  from public;
grant execute on function public.guest_list_tafi_ap_subsidiary_ledger(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: tafi_admin_add_manual_barcode_inventory.sql =====
-- Run after tafi_admin_stock_in_scans.sql and the latest barcode inventory migrations.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Install TAFI Admin barcode inventory, TAFI stock inventory, and session migrations first.';
  end if;
end;
$$;

create or replace function public.tafi_admin_add_manual_barcode_inventory(
  p_session_token uuid,
  p_barcode text,
  p_stock_inventory_id uuid,
  p_quantity bigint
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  price numeric,
  total_price numeric,
  scan_count bigint,
  needs_stock_selection boolean,
  updated_at timestamptz,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_stock record;
  v_saved public.tafi_admin_stock_in_scans%rowtype;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if v_barcode is null then
    raise exception 'A barcode is required.';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 99999999999 then
    raise exception 'Quantity must be a whole number from 1 to 99,999,999,999.';
  end if;
  if p_stock_inventory_id is null then
    raise exception 'Select an inventory item.';
  end if;

  select stock.stock_no, stock.item_description, stock.unit_of_measure
  into v_stock
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id;
  if not found then
    raise exception 'The selected inventory item was not found.';
  end if;

  insert into public.tafi_admin_stock_in_scans as saved (
    barcode,
    stock_no,
    item_description,
    unit_of_measure,
    scan_count
  )
  values (
    v_barcode,
    v_stock.stock_no,
    v_stock.item_description,
    v_stock.unit_of_measure,
    p_quantity
  )
  on conflict on constraint tafi_admin_stock_in_scans_pkey do nothing
  returning saved.* into v_saved;

  if not found then
    raise exception 'This barcode already exists in Barcode Inventory.';
  end if;

  return query
  select v_saved.barcode,
         v_saved.stock_no,
         v_saved.item_description,
         v_saved.unit_of_measure,
         v_saved.price,
         v_saved.total_price,
         v_saved.scan_count,
         false,
         v_saved.updated_at,
         v_saved.created_at;
end;
$$;

revoke all on function public.tafi_admin_add_manual_barcode_inventory(uuid, text, uuid, bigint)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_add_manual_barcode_inventory(uuid, text, uuid, bigint)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
