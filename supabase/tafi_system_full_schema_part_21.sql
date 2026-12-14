-- TAFI SYSTEM SUPABASE SCHEMA - PART 21 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: employee_app_branch_daily_inventory.sql =====
begin;

-- Run after branch_inventory.sql, employee_app_authentication.sql,
-- super_admin_standalone_employee_accounts.sql, and tafi_admin_management.sql.
do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.tafi_admin') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.branch_inventory_daily_log') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.inventory_information') is null then
    raise exception
      'Apply the required TAFI Admin, employee account, employee app authentication, and branch inventory migrations first.';
  end if;
end;
$$;

create table if not exists public.employee_branch_daily_inventory_access (
  employee_account_id uuid primary key
    references public.employee_account(id) on delete cascade,
  can_use_daily_inventory_log boolean not null default false,
  updated_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.employee_branch_daily_inventory_access enable row level security;
revoke all on table public.employee_branch_daily_inventory_access
  from public, anon, authenticated;

alter table public.branch_inventory_daily_log
  add column if not exists created_by_employee_account_id uuid
    references public.employee_account(id) on delete set null,
  add column if not exists updated_by_employee_account_id uuid
    references public.employee_account(id) on delete set null;

create or replace function public.tafi_admin_list_branch_daily_inventory_access(
  p_session_token uuid
)
returns table (
  employee_account_id uuid,
  employee_id uuid,
  employee_code text,
  employee_name text,
  account_email text,
  branch_id uuid,
  branch_name text,
  employment_status text,
  can_use_daily_inventory_log boolean,
  updated_at timestamptz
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

  return query
  select account.id,
         employee.id,
         employee.employee_code,
         employee.name,
         account.email,
         branch.id,
         branch.name,
         employee.employment_status,
         coalesce(access.can_use_daily_inventory_log, false),
         access.updated_at
  from public.employee_account as account
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_branch_daily_inventory_access as access
    on access.employee_account_id = account.id
  where branch.name <> 'TAFI - HO'
  order by branch.name, employee.name, employee.employee_code;
end;
$$;

create or replace function public.tafi_admin_set_branch_daily_inventory_access(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_can_use_daily_inventory_log boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_employment_status text;
  v_branch_name text;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;

  if p_employee_account_id is null
    or p_can_use_daily_inventory_log is null then
    raise exception 'An employee account and access setting are required.';
  end if;

  select employee.employment_status, branch.name
  into v_employment_status, v_branch_name
  from public.employee_account as account
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where account.id = p_employee_account_id;

  if not found then
    raise exception 'The selected account is not linked to an employee.';
  end if;
  if p_can_use_daily_inventory_log and v_employment_status <> 'active' then
    raise exception 'Only active employees can be granted daily inventory access.';
  end if;
  if p_can_use_daily_inventory_log and v_branch_name = 'TAFI - HO' then
    raise exception 'Daily inventory access is only available to branch employees.';
  end if;

  insert into public.employee_branch_daily_inventory_access as access (
    employee_account_id,
    can_use_daily_inventory_log,
    updated_by_tafi_admin_id,
    created_at,
    updated_at
  )
  values (
    p_employee_account_id,
    p_can_use_daily_inventory_log,
    v_tafi_admin_id,
    now(),
    now()
  )
  on conflict (employee_account_id) do update
  set can_use_daily_inventory_log = excluded.can_use_daily_inventory_log,
      updated_by_tafi_admin_id = excluded.updated_by_tafi_admin_id,
      updated_at = now();

  return p_can_use_daily_inventory_log;
end;
$$;

create or replace function public.employee_app_get_branch_daily_inventory_access(
  p_session_token uuid
)
returns table (
  can_use_daily_inventory_log boolean,
  employee_account_id uuid,
  employee_id uuid,
  employee_code text,
  employee_name text,
  branch_id uuid,
  branch_name text
)
language sql
security definer
set search_path = ''
as $$
  select case
           when branch.name <> 'TAFI - HO'
             then coalesce(access.can_use_daily_inventory_log, false)
           else false
         end,
         account.id,
         employee.id,
         employee.employee_code,
         employee.name,
         branch.id,
         branch.name
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_branch_daily_inventory_access as access
    on access.employee_account_id = account.id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';
$$;

create or replace function public.employee_app_require_branch_daily_inventory_access(
  p_session_token uuid
)
returns table (
  employee_account_id uuid,
  employee_id uuid,
  branch_id uuid,
  branch_name text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
  v_employee_id uuid;
  v_branch_id uuid;
  v_branch_name text;
begin
  select account.id, employee.id, branch.id, branch.name
  into v_employee_account_id, v_employee_id, v_branch_id, v_branch_name
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if v_branch_name = 'TAFI - HO'
    or not exists (
      select 1
      from public.employee_branch_daily_inventory_access as access
      where access.employee_account_id = v_employee_account_id
        and access.can_use_daily_inventory_log
    ) then
    raise exception 'This employee account is not allowed to use the Branch Daily Inventory Log.'
      using errcode = '42501';
  end if;

  return query
  select v_employee_account_id, v_employee_id, v_branch_id, v_branch_name;
end;
$$;

create or replace function public.employee_app_list_branch_daily_inventory(
  p_session_token uuid
)
returns table (
  usage_date date,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  available numeric,
  beginning_stock numeric,
  usage_quantity numeric,
  ending_stock numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_usage_date date := (now() at time zone 'Asia/Manila')::date;
begin
  select access.branch_id
  into v_branch_id
  from public.employee_app_require_branch_daily_inventory_access(p_session_token)
    as access;

  return query
  select v_usage_date,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         branch_stock.available,
         coalesce(today_log.beginning_stock, previous_log.ending_stock, branch_stock.available),
         coalesce(today_log.usage_quantity, 0),
         coalesce(
           today_log.ending_stock,
           today_log.beginning_stock,
           previous_log.ending_stock,
           branch_stock.available
         )
  from public.branch_inventory as branch_stock
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join lateral (
    select daily_log.ending_stock
    from public.branch_inventory_daily_log as daily_log
    where daily_log.branch_inventory_id = branch_stock.id
      and daily_log.usage_date < v_usage_date
    order by daily_log.usage_date desc
    limit 1
  ) as previous_log on true
  left join public.branch_inventory_daily_log as today_log
    on today_log.branch_inventory_id = branch_stock.id
    and today_log.usage_date = v_usage_date
  where branch_stock.branch_id = v_branch_id
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.employee_app_record_branch_daily_inventory_usage(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_usage_quantity numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
  v_branch_id uuid;
  v_usage_date date := (now() at time zone 'Asia/Manila')::date;
  v_branch_available numeric(14, 3);
  v_beginning_stock numeric(14, 3);
  v_previous_usage numeric(14, 3);
  v_usage_delta numeric(14, 3);
  v_daily_log_id uuid;
begin
  select access.employee_account_id, access.branch_id
  into v_employee_account_id, v_branch_id
  from public.employee_app_require_branch_daily_inventory_access(p_session_token)
    as access;

  if p_branch_inventory_id is null then
    raise exception 'A branch inventory item is required.';
  end if;
  if p_usage_quantity is null or p_usage_quantity < 0 then
    raise exception 'Daily usage must be zero or greater.';
  end if;
  if p_usage_quantity <> round(p_usage_quantity, 3) then
    raise exception 'Daily usage can have up to three decimal places.';
  end if;

  select branch_stock.available
  into v_branch_available
  from public.branch_inventory as branch_stock
  where branch_stock.id = p_branch_inventory_id
    and branch_stock.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'The selected inventory item does not belong to this employee branch.';
  end if;

  select daily_log.id, daily_log.beginning_stock, daily_log.usage_quantity
  into v_daily_log_id, v_beginning_stock, v_previous_usage
  from public.branch_inventory_daily_log as daily_log
  where daily_log.branch_inventory_id = p_branch_inventory_id
    and daily_log.usage_date = v_usage_date
  for update;

  if found then
    if p_usage_quantity > v_beginning_stock then
      raise exception 'Daily usage cannot exceed the beginning stock.';
    end if;

    v_usage_delta := p_usage_quantity - v_previous_usage;
    if v_usage_delta > v_branch_available then
      raise exception 'Daily usage exceeds the available branch stock.';
    end if;

    update public.branch_inventory
    set available = available - v_usage_delta
    where id = p_branch_inventory_id;

    update public.branch_inventory_daily_log
    set usage_quantity = p_usage_quantity,
        updated_by_employee_account_id = v_employee_account_id
    where id = v_daily_log_id;

    return v_daily_log_id;
  end if;

  select coalesce(
    (
      select daily_log.ending_stock
      from public.branch_inventory_daily_log as daily_log
      where daily_log.branch_inventory_id = p_branch_inventory_id
        and daily_log.usage_date < v_usage_date
      order by daily_log.usage_date desc
      limit 1
    ),
    v_branch_available
  )
  into v_beginning_stock;

  if p_usage_quantity > v_beginning_stock
    or p_usage_quantity > v_branch_available then
    raise exception 'Daily usage exceeds the available beginning stock.';
  end if;

  insert into public.branch_inventory_daily_log (
    branch_inventory_id,
    usage_date,
    beginning_stock,
    usage_quantity,
    created_by_employee_account_id,
    updated_by_employee_account_id
  )
  values (
    p_branch_inventory_id,
    v_usage_date,
    v_beginning_stock,
    p_usage_quantity,
    v_employee_account_id,
    v_employee_account_id
  )
  returning id into v_daily_log_id;

  update public.branch_inventory
  set available = available - p_usage_quantity
  where id = p_branch_inventory_id;

  return v_daily_log_id;
end;
$$;

revoke all on function public.tafi_admin_list_branch_daily_inventory_access(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_set_branch_daily_inventory_access(uuid, uuid, boolean)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_branch_daily_inventory_access(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_require_branch_daily_inventory_access(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_branch_daily_inventory(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_record_branch_daily_inventory_usage(uuid, uuid, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_branch_daily_inventory_access(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_branch_daily_inventory_access(uuid, uuid, boolean)
  to anon, authenticated;
grant execute on function public.employee_app_get_branch_daily_inventory_access(uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_branch_daily_inventory(uuid)
  to anon, authenticated;
grant execute on function public.employee_app_record_branch_daily_inventory_usage(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: employee_app_chat_employee_photo.sql =====
begin;

-- Run after employee_app_messaging.sql and employee_app_data_access.sql.

do $$
begin
  if to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Run supabase/employee_app_data_access.sql before this migration';
  end if;

  if to_regclass('public.employee_profile_photo') is null
    or to_regclass('public.employee_app_chat_participant') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.employee_account') is null then
    raise exception
      'Employee photos, employee accounts, and chat participants are required';
  end if;
end;
$$;

create or replace function public.employee_app_chat_get_employee_photo(
  p_session_token uuid,
  p_employee_id uuid
)
returns table (
  content_type text,
  photo_base64 text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_current_employee_id uuid;
begin
  v_current_employee_id :=
    public.employee_app_current_employee_id(p_session_token);

  return query
  select photo.content_type,
    pg_catalog.replace(
      pg_catalog.encode(photo.image_data, 'base64'),
      E'\n',
      ''
    )
  from public.employee_profile_photo as photo
  join public.employee as target
    on target.id = photo.employee_id
  where target.id = p_employee_id
    and target.id <> v_current_employee_id
    and target.employment_status = 'active'
    and exists (
      select 1
      from public.employee_account as target_account
      where target_account.employee_id = target.id
    )
    and exists (
      select 1
      from public.employee_app_chat_participant as current_membership
      join public.employee_app_chat_participant as target_membership
        on target_membership.conversation_id =
          current_membership.conversation_id
      where current_membership.employee_id = v_current_employee_id
        and target_membership.employee_id = target.id
        and current_membership.left_at is null
        and target_membership.left_at is null
    );
end;
$$;

revoke all on function public.employee_app_chat_get_employee_photo(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.employee_app_chat_get_employee_photo(uuid, uuid)
  to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: employee_app_chat_realtime.sql =====
begin;

-- Run after employee_app_authentication.sql,
-- employee_app_data_access.sql, and employee_app_messaging.sql.

do $$
begin
  if to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.employee_app_chat_participant') is null
    or to_regclass('public.employee_app_chat_message') is null
    or to_regclass('realtime.messages') is null
    or to_regprocedure('realtime.send(jsonb, text, text, boolean)') is null then
    raise exception
      'Apply employee app authentication, data access, messaging, and Supabase Realtime prerequisites first';
  end if;
end;
$$;

create or replace function public.employee_app_chat_can_receive_topic(
  p_topic text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.employee_app_session as app_session
    join public.employee_account as account
      on account.id = app_session.employee_account_id
    join public.employee as employee
      on employee.id = account.employee_id
    where p_topic = 'employee-chat:' || app_session.session_token::text
      and app_session.expires_at > now()
      and employee.employment_status = 'active'
  );
$$;

revoke all on function public.employee_app_chat_can_receive_topic(text)
  from public, anon, authenticated;
grant execute on function public.employee_app_chat_can_receive_topic(text)
  to anon, authenticated;

drop policy if exists employee_app_chat_realtime_receive
  on realtime.messages;

create policy employee_app_chat_realtime_receive
on realtime.messages
for select
to anon, authenticated
using (
  extension = 'broadcast'
  and public.employee_app_chat_can_receive_topic(realtime.topic())
);

create or replace function public.employee_app_chat_broadcast_new_message()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session record;
begin
  for v_session in
    select app_session.session_token
    from public.employee_app_chat_participant as participant
    join public.employee as employee
      on employee.id = participant.employee_id
    join public.employee_account as account
      on account.employee_id = employee.id
    join public.employee_app_session as app_session
      on app_session.employee_account_id = account.id
    where participant.conversation_id = new.conversation_id
      and participant.left_at is null
      and participant.joined_at <= new.sent_at
      and employee.employment_status = 'active'
      and app_session.expires_at > now()
  loop
    perform realtime.send(
      payload => jsonb_build_object(
        'conversation_id', new.conversation_id,
        'message_id', new.id,
        'sender_employee_id', new.sender_employee_id,
        'message_body', new.body,
        'sent_at', new.sent_at
      ),
      event => 'new_message',
      topic => 'employee-chat:' || v_session.session_token::text,
      private => true
    );
  end loop;

  return new;
end;
$$;

revoke all on function public.employee_app_chat_broadcast_new_message()
  from public, anon, authenticated;

drop trigger if exists employee_app_chat_broadcast_new_message
  on public.employee_app_chat_message;

create trigger employee_app_chat_broadcast_new_message
after insert on public.employee_app_chat_message
for each row
execute function public.employee_app_chat_broadcast_new_message();

commit;
-- ===== SOURCE MIGRATION: tafi_admin_branch_inventory_reorder_level.sql =====
-- Run after branch_inventory.sql and tafi_admin_management.sql.
begin;

do $$
begin
  if to_regclass('public.branch_inventory') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Run branch_inventory.sql and tafi_admin_management.sql first.';
  end if;
end;
$$;

alter table public.branch_inventory
  add column if not exists branch_re_order_level numeric(14, 3) not null default 0;

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.branch_inventory'::regclass
      and conname = 'branch_inventory_branch_re_order_level_nonnegative'
  ) then
    alter table public.branch_inventory
      add constraint branch_inventory_branch_re_order_level_nonnegative
      check (branch_re_order_level >= 0);
  end if;
end;
$$;

create or replace function public.tafi_admin_list_branch_inventory_with_reorder_level(
  p_session_token uuid
)
returns table (
  branch_inventory_id uuid,
  branch_name text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric,
  branch_re_order_level numeric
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
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  return query
  select branch_stock.id,
         branch.name,
         stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(inventory.category, branch_stock.local_category),
         branch_stock.available,
         branch_stock.branch_re_order_level
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by branch.name,
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.tafi_admin_update_branch_inventory_re_order_level(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_re_order_level numeric
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_re_order_level numeric(14, 3);
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_inventory_id is null then
    raise exception 'A branch inventory item is required.';
  end if;

  if p_re_order_level is null
    or p_re_order_level < 0
    or p_re_order_level > 99999999999.999
    or p_re_order_level <> round(p_re_order_level, 3) then
    raise exception 'Re-order level must be between 0 and 99,999,999,999.999 with no more than three decimal places.';
  end if;

  update public.branch_inventory as branch_stock
  set branch_re_order_level = p_re_order_level
  where branch_stock.id = p_branch_inventory_id
  returning branch_stock.branch_re_order_level into v_re_order_level;

  if not found then
    raise exception 'The selected branch inventory item no longer exists.';
  end if;

  return v_re_order_level;
end;
$$;

revoke all on function public.tafi_admin_list_branch_inventory_with_reorder_level(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_branch_inventory_re_order_level(uuid, uuid, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_branch_inventory_with_reorder_level(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_branch_inventory_re_order_level(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: tafi_admin_inventory_item_management.sql =====
-- Run after accountant_management.sql, tafi_admin_management.sql,
-- tafi_admin_inventory.sql, tafi_stock_inventory.sql,
-- branch_management.sql, branch_inventory.sql,
-- tafi_admin_stock_in_scans.sql, and tafi_admin_stock_out_records.sql.
begin;

do $$
declare
  v_constraint_name text;
begin
  if to_regclass('public.inventory_information') is null
    or to_regclass('public.tafi_stock_inventory') is null then
    raise exception 'Run the inventory information and TAFI stock inventory migrations first.';
  end if;
  if to_regclass('public.tafi_admin_stock_in_scans') is null then
    raise exception 'Run tafi_admin_stock_in_scans.sql before this migration.';
  end if;
  if to_regclass('public.branch') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.branch_inventory_daily_log') is null then
    raise exception 'Run branch_management.sql and branch_inventory.sql before this migration.';
  end if;

  for v_constraint_name in
    select constraint_row.conname
    from pg_catalog.pg_constraint as constraint_row
    where constraint_row.conrelid = 'public.tafi_stock_inventory'::regclass
      and constraint_row.confrelid = 'public.inventory_information'::regclass
      and constraint_row.contype = 'f'
  loop
    execute format(
      'alter table public.tafi_stock_inventory drop constraint %I',
      v_constraint_name
    );
  end loop;

  execute 'alter table public.tafi_stock_inventory
    add constraint tafi_stock_inventory_inventory_information_fk
    foreign key (inventory_id, stock_no, item_description, unit_of_measure)
    references public.inventory_information(id, stock_no, item_description, unit_of_measure)
    on update cascade
    on delete restrict';
end;
$$;

create or replace function public.tafi_admin_create_stock_inventory_for_catalog_item()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.tafi_stock_inventory (
    inventory_id,
    stock_no,
    item_description,
    unit_of_measure
  )
  values (
    new.id,
    new.stock_no,
    new.item_description,
    new.unit_of_measure
  )
  on conflict (inventory_id) do nothing;

  return new;
end;
$$;

revoke all on function public.tafi_admin_create_stock_inventory_for_catalog_item()
  from public, anon, authenticated;

drop trigger if exists inventory_information_create_tafi_stock
  on public.inventory_information;
create trigger inventory_information_create_tafi_stock
  after insert on public.inventory_information
  for each row
  execute function public.tafi_admin_create_stock_inventory_for_catalog_item();

insert into public.tafi_stock_inventory (
  inventory_id,
  stock_no,
  item_description,
  unit_of_measure
)
select inventory.id,
       inventory.stock_no,
       inventory.item_description,
       inventory.unit_of_measure
from public.inventory_information as inventory
on conflict (inventory_id) do nothing;

create or replace function public.tafi_admin_create_branch_inventory_for_stock_item()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.branch_inventory (branch_id, stock_inventory_id, available)
  select branch.id, new.id, 0
  from public.branch
  on conflict (branch_id, stock_inventory_id) do nothing;

  return new;
end;
$$;

revoke all on function public.tafi_admin_create_branch_inventory_for_stock_item()
  from public, anon, authenticated;

drop trigger if exists tafi_stock_inventory_create_branch_rows
  on public.tafi_stock_inventory;
create trigger tafi_stock_inventory_create_branch_rows
  after insert on public.tafi_stock_inventory
  for each row
  execute function public.tafi_admin_create_branch_inventory_for_stock_item();

create or replace function public.tafi_admin_create_branch_rows_for_new_branch()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.branch_inventory (branch_id, stock_inventory_id, available)
  select new.id, stock.id, 0
  from public.tafi_stock_inventory as stock
  on conflict (branch_id, stock_inventory_id) do nothing;

  return new;
end;
$$;

revoke all on function public.tafi_admin_create_branch_rows_for_new_branch()
  from public, anon, authenticated;

drop trigger if exists branch_create_inventory_rows
  on public.branch;
create trigger branch_create_inventory_rows
  after insert on public.branch
  for each row
  execute function public.tafi_admin_create_branch_rows_for_new_branch();

insert into public.branch_inventory (branch_id, stock_inventory_id, available)
select branch.id, stock.id, 0
from public.branch as branch
cross join public.tafi_stock_inventory as stock
on conflict (branch_id, stock_inventory_id) do nothing;

create or replace function public.tafi_admin_update_inventory_information(
  p_session_token uuid,
  p_inventory_id uuid,
  p_stock_no text,
  p_category text,
  p_item_description text,
  p_unit_of_measure text,
  p_supplier text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inventory public.inventory_information%rowtype;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_inventory_id is null
    or nullif(trim(p_stock_no), '') is null
    or nullif(trim(p_category), '') is null
    or nullif(trim(p_item_description), '') is null
    or nullif(trim(p_unit_of_measure), '') is null
    or nullif(trim(p_supplier), '') is null then
    raise exception 'Inventory ID, stock number, category, item description, unit of measure, and supplier are required';
  end if;

  select inventory.*
  into v_inventory
  from public.inventory_information as inventory
  where inventory.id = p_inventory_id
  for update;

  if not found then
    raise exception 'The inventory item does not exist.';
  end if;

  if trim(p_stock_no) is distinct from v_inventory.stock_no
    and exists (
      select 1
      from public.inventory_information as other_inventory
      where other_inventory.stock_no = trim(p_stock_no)
        and other_inventory.id <> p_inventory_id
    ) then
    raise exception 'The stock number is already assigned to another inventory item.';
  end if;

  update public.inventory_information
  set stock_no = trim(p_stock_no),
      category = trim(p_category),
      item_description = trim(p_item_description),
      unit_of_measure = trim(p_unit_of_measure),
      supplier = trim(p_supplier)
  where id = p_inventory_id;

  update public.tafi_admin_stock_in_scans as barcode
  set stock_no = trim(p_stock_no),
      item_description = trim(p_item_description),
      unit_of_measure = trim(p_unit_of_measure),
      updated_at = now()
  where barcode.stock_no = v_inventory.stock_no;

  return true;
end;
$$;

create or replace function public.tafi_admin_delete_inventory_information(
  p_session_token uuid,
  p_inventory_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stock_no text;
  v_stock_inventory_id uuid;
  v_preparation_ids uuid[] := array[]::uuid[];
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_inventory_id is null then
    raise exception 'An inventory item is required.';
  end if;

  select inventory.stock_no
  into v_stock_no
  from public.inventory_information as inventory
  where inventory.id = p_inventory_id
  for update;

  if not found then
    raise exception 'The inventory item does not exist.';
  end if;

  select stock.id
  into v_stock_inventory_id
  from public.tafi_stock_inventory as stock
  where stock.inventory_id = p_inventory_id
  for update;

  if v_stock_inventory_id is not null
    and to_regclass('public.branch_stock_requests') is not null
    and to_regclass('public.tafi_stock_request_preparations') is not null
    and to_regclass('public.tafi_stock_request_preparation_items') is not null then
    execute $query$
      select coalesce(array_agg(preparation_id), array[]::uuid[])
      from (
        select request.preparation_id
        from public.branch_stock_requests as request
        where request.stock_inventory_id = $1
          and request.preparation_id is not null
        union
        select item.preparation_id
        from public.tafi_stock_request_preparation_items as item
        where item.stock_inventory_id = $1
      ) as linked_preparations
    $query$
    into v_preparation_ids
    using v_stock_inventory_id;
  end if;

  if v_stock_inventory_id is not null
    and to_regclass('public.branch_stock_receipt_history') is not null then
    if to_regclass('public.branch_stock_requests') is not null then
      execute $query$
        delete from public.branch_stock_receipt_history as history
        where history.stock_inventory_id = $1
          or history.request_id in (
            select request.id
            from public.branch_stock_requests as request
            where request.stock_inventory_id = $1
          )
      $query$
      using v_stock_inventory_id;
    else
      execute
        'delete from public.branch_stock_receipt_history where stock_inventory_id = $1'
      using v_stock_inventory_id;
    end if;
  end if;

  if v_stock_inventory_id is not null
    and to_regclass('public.branch_inventory_daily_log') is not null then
    delete from public.branch_inventory_daily_log as usage_log
    using public.branch_inventory as branch_stock
    where usage_log.branch_inventory_id = branch_stock.id
      and branch_stock.stock_inventory_id = v_stock_inventory_id;
  end if;

  if v_stock_inventory_id is not null
    and to_regclass('public.branch_stock_requests') is not null then
    execute
      'delete from public.branch_stock_requests where stock_inventory_id = $1'
    using v_stock_inventory_id;
  end if;

  if v_stock_inventory_id is not null
    and to_regclass('public.tafi_stock_request_preparation_items') is not null then
    execute
      'delete from public.tafi_stock_request_preparation_items where stock_inventory_id = $1'
    using v_stock_inventory_id;
  end if;

  if cardinality(v_preparation_ids) > 0 then
    execute $query$
      delete from public.tafi_stock_request_preparations as preparation
      where preparation.id = any($1)
        and not exists (
          select 1
          from public.branch_stock_requests as request
          where request.preparation_id = preparation.id
        )
        and not exists (
          select 1
          from public.tafi_stock_request_preparation_items as item
          where item.preparation_id = preparation.id
        )
    $query$
    using v_preparation_ids;
  end if;

  if v_stock_inventory_id is not null
    and to_regclass('public.tafi_stock_inventory_arrivals') is not null then
    execute
      'delete from public.tafi_stock_inventory_arrivals where stock_inventory_id = $1'
    using v_stock_inventory_id;
  end if;

  if to_regclass('public.stock_in_records') is not null then
    execute 'delete from public.stock_in_records where stock_no = $1'
    using v_stock_no;
  end if;

  if to_regclass('public.stock_out_records') is not null then
    execute 'delete from public.stock_out_records where stock_no = $1'
    using v_stock_no;
  end if;

  if to_regclass('public.inventory_add_manually_history') is not null then
    execute
      'delete from public.inventory_add_manually_history where stock_no = $1'
    using v_stock_no;
  end if;

  delete from public.tafi_admin_stock_in_scans
  where stock_no = v_stock_no;

  if v_stock_inventory_id is not null then
    delete from public.branch_inventory
    where stock_inventory_id = v_stock_inventory_id;

    delete from public.tafi_stock_inventory
    where id = v_stock_inventory_id;
  end if;

  delete from public.inventory_information
  where id = p_inventory_id;

  return true;
end;
$$;

revoke all on function public.tafi_admin_update_inventory_information(uuid, uuid, text, text, text, text, text)
  from public;
revoke all on function public.tafi_admin_delete_inventory_information(uuid, uuid)
  from public;

grant execute on function public.tafi_admin_update_inventory_information(uuid, uuid, text, text, text, text, text)
  to anon, authenticated;
grant execute on function public.tafi_admin_delete_inventory_information(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: tafi_admin_set_branch_inventory_available.sql =====
-- Run after branch_inventory.sql and tafi_admin_management.sql.
begin;

create table if not exists public.tafi_admin_branch_inventory_adjustment_history (
  id uuid primary key default gen_random_uuid(),
  branch_inventory_id uuid not null,
  branch_id uuid not null,
  branch_name text not null,
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  previous_available numeric(14, 3) not null check (previous_available >= 0),
  new_available numeric(14, 3) not null check (new_available >= 0),
  adjusted_by_tafi_admin_id uuid not null,
  adjusted_at timestamptz not null default now()
);

create index if not exists tafi_admin_branch_inventory_adjustment_history_branch_time_idx
  on public.tafi_admin_branch_inventory_adjustment_history (branch_id, adjusted_at desc);

alter table public.tafi_admin_branch_inventory_adjustment_history enable row level security;
revoke all on table public.tafi_admin_branch_inventory_adjustment_history
  from public, anon, authenticated;

create or replace function public.tafi_admin_set_branch_inventory_available(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_available numeric
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_branch_id uuid;
  v_branch_name text;
  v_stock_no text;
  v_item_description text;
  v_unit_of_measure text;
  v_previous_available numeric(14, 3);
  v_new_available numeric(14, 3);
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_inventory_id is null then
    raise exception 'A branch inventory item is required';
  end if;

  if p_available is null
    or p_available < 0
    or p_available > 99999999999.999
    or p_available <> round(p_available, 3) then
    raise exception 'Available quantity must be zero or greater and have at most three decimal places';
  end if;

  v_new_available := p_available;

  select branch_stock.available,
         branch_stock.branch_id,
         branch.name,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure)
  into v_previous_available,
       v_branch_id,
       v_branch_name,
       v_stock_no,
       v_item_description,
       v_unit_of_measure
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where branch_stock.id = p_branch_inventory_id
  for update of branch_stock;

  if not found then
    raise exception 'The selected branch inventory item was not found';
  end if;

  if v_previous_available = v_new_available then
    return true;
  end if;

  update public.branch_inventory
  set available = v_new_available
  where id = p_branch_inventory_id;

  insert into public.tafi_admin_branch_inventory_adjustment_history (
    branch_inventory_id,
    branch_id,
    branch_name,
    stock_no,
    item_description,
    unit_of_measure,
    previous_available,
    new_available,
    adjusted_by_tafi_admin_id
  )
  values (
    p_branch_inventory_id,
    v_branch_id,
    v_branch_name,
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    v_previous_available,
    v_new_available,
    v_tafi_admin_id
  );

  return true;
end;
$$;

revoke all on function public.tafi_admin_set_branch_inventory_available(uuid, uuid, numeric)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_set_branch_inventory_available(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: employee_app_crj_receipt_upload.sql =====
-- Apply after branch_crj_receipts_upload.sql and employee_app_branch_daily_inventory.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.tafi_admin') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.employee_branch_daily_inventory_access') is null
    or to_regclass('public.branch_crj_receipt_upload') is null then
    raise exception
      'Apply the TAFI Admin, employee app authentication, branch inventory access, and branch CRJ receipt upload migrations first.';
  end if;
end;
$$;

alter table public.employee_branch_daily_inventory_access
  add column if not exists can_upload_crj_receipts boolean not null default false;

alter table public.branch_crj_receipt_upload
  add column if not exists uploaded_by_employee_account_id uuid
    references public.employee_account(id) on delete set null;

create or replace function public.tafi_admin_list_employee_operations_access(
  p_session_token uuid
)
returns table (
  employee_account_id uuid,
  employee_id uuid,
  employee_code text,
  employee_name text,
  account_email text,
  branch_id uuid,
  branch_name text,
  employment_status text,
  can_use_daily_inventory_log boolean,
  can_upload_crj_receipts boolean,
  updated_at timestamptz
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

  return query
  select account.id,
         employee.id,
         employee.employee_code,
         employee.name,
         account.email,
         branch.id,
         branch.name,
         employee.employment_status,
         coalesce(access.can_use_daily_inventory_log, false),
         coalesce(access.can_upload_crj_receipts, false),
         access.updated_at
  from public.employee_account as account
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_branch_daily_inventory_access as access
    on access.employee_account_id = account.id
  where branch.name <> 'TAFI - HO'
  order by branch.name, employee.name, employee.employee_code;
end;
$$;

create or replace function public.tafi_admin_set_branch_crj_receipt_upload_access(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_can_upload_crj_receipts boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_employment_status text;
  v_branch_name text;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_employee_account_id is null or p_can_upload_crj_receipts is null then
    raise exception 'An employee account and access setting are required.';
  end if;

  select employee.employment_status, branch.name
  into v_employment_status, v_branch_name
  from public.employee_account as account
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where account.id = p_employee_account_id;

  if not found then
    raise exception 'The selected account is not linked to an employee.';
  end if;
  if p_can_upload_crj_receipts and v_employment_status <> 'active' then
    raise exception 'Only active employees can be granted CRJ upload access.';
  end if;
  if p_can_upload_crj_receipts and v_branch_name = 'TAFI - HO' then
    raise exception 'CRJ receipt upload access is only available to branch employees.';
  end if;

  insert into public.employee_branch_daily_inventory_access as access (
    employee_account_id,
    can_upload_crj_receipts,
    updated_by_tafi_admin_id,
    created_at,
    updated_at
  )
  values (
    p_employee_account_id,
    p_can_upload_crj_receipts,
    v_tafi_admin_id,
    now(),
    now()
  )
  on conflict (employee_account_id) do update
  set can_upload_crj_receipts = excluded.can_upload_crj_receipts,
      updated_by_tafi_admin_id = excluded.updated_by_tafi_admin_id,
      updated_at = now();

  return p_can_upload_crj_receipts;
end;
$$;

create or replace function public.employee_app_get_operations_access(
  p_session_token uuid
)
returns table (
  can_use_daily_inventory_log boolean,
  can_upload_crj_receipts boolean,
  branch_name text
)
language sql
security definer
set search_path = ''
as $$
  select case
           when branch.name <> 'TAFI - HO'
             then coalesce(access.can_use_daily_inventory_log, false)
           else false
         end,
         case
           when branch.name <> 'TAFI - HO'
             then coalesce(access.can_upload_crj_receipts, false)
           else false
         end,
         branch.name
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_branch_daily_inventory_access as access
    on access.employee_account_id = account.id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';
$$;

create or replace function public.employee_app_require_crj_receipt_upload_access(
  p_session_token uuid
)
returns table (
  employee_account_id uuid,
  employee_id uuid,
  branch_id uuid,
  branch_name text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
  v_employee_id uuid;
  v_branch_id uuid;
  v_branch_name text;
begin
  select account.id, employee.id, branch.id, branch.name
  into v_employee_account_id, v_employee_id, v_branch_id, v_branch_name
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if v_branch_name = 'TAFI - HO'
    or not exists (
      select 1
      from public.employee_branch_daily_inventory_access as access
      where access.employee_account_id = v_employee_account_id
        and access.can_upload_crj_receipts
    ) then
    raise exception 'This employee account is not allowed to upload CRJ receipts.'
      using errcode = '42501';
  end if;

  return query
  select v_employee_account_id, v_employee_id, v_branch_id, v_branch_name;
end;
$$;

create or replace function public.employee_app_list_crj_receipt_uploads(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  receipt_id uuid,
  receipt_date date,
  branch_id uuid,
  file_name text,
  content_type text,
  uploaded_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select access.branch_id
  into v_branch_id
  from public.employee_app_require_crj_receipt_upload_access(p_session_token)
    as access;

  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid receipt list page';
  end if;

  return query
  select receipt.id, receipt.receipt_date, receipt.branch_id,
         receipt.file_name, receipt.content_type, receipt.uploaded_at
  from public.branch_crj_receipt_upload as receipt
  where receipt.branch_id = v_branch_id
  order by receipt.receipt_date desc, receipt.uploaded_at desc, receipt.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_upload_crj_receipt_image(
  p_session_token uuid,
  p_receipt_date date,
  p_file_name text,
  p_content_type text,
  p_file_base64 text
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
declare
  v_employee_account_id uuid;
  v_branch_id uuid;
  v_image_data bytea;
  v_receipt_id uuid;
begin
  select access.employee_account_id, access.branch_id
  into v_employee_account_id, v_branch_id
  from public.employee_app_require_crj_receipt_upload_access(p_session_token)
    as access;

  if p_receipt_date is null then
    raise exception 'Select the receipt date';
  end if;
  if nullif(trim(p_file_name), '') is null or length(trim(p_file_name)) > 255 then
    raise exception 'Image file name must be between 1 and 255 characters';
  end if;
  if p_content_type is null
    or p_content_type not in ('image/jpeg', 'image/png', 'image/webp') then
    raise exception 'Upload a JPEG, PNG, or WebP image';
  end if;
  if p_file_base64 is null
    or length(p_file_base64) = 0 or length(p_file_base64) > 27962028 then
    raise exception 'Receipt images must be no larger than 20 MB';
  end if;

  v_image_data := decode(p_file_base64, 'base64');
  if octet_length(v_image_data) = 0 or octet_length(v_image_data) > 20971520 then
    raise exception 'Receipt images must be no larger than 20 MB';
  end if;

  insert into public.branch_crj_receipt_upload (
    branch_id,
    receipt_date,
    file_name,
    content_type,
    image_data,
    uploaded_by_employee_account_id
  )
  values (
    v_branch_id,
    p_receipt_date,
    trim(p_file_name),
    p_content_type,
    v_image_data,
    v_employee_account_id
  )
  returning id into v_receipt_id;

  return v_receipt_id;
end;
$$;

create or replace function public.employee_app_get_crj_receipt_image(
  p_session_token uuid,
  p_receipt_id uuid
)
returns table (
  receipt_id uuid,
  receipt_date date,
  branch_id uuid,
  file_name text,
  content_type text,
  file_base64 text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select access.branch_id
  into v_branch_id
  from public.employee_app_require_crj_receipt_upload_access(p_session_token)
    as access;

  if p_receipt_id is null then
    raise exception 'Select a receipt image';
  end if;
  if not exists (
    select 1
    from public.branch_crj_receipt_upload as receipt
    where receipt.id = p_receipt_id
      and receipt.branch_id = v_branch_id
  ) then
    raise exception 'Receipt image was not found in this branch';
  end if;

  return query
  select receipt.id, receipt.receipt_date, receipt.branch_id,
         receipt.file_name, receipt.content_type,
         replace(encode(receipt.image_data, 'base64'), E'\n', '')
  from public.branch_crj_receipt_upload as receipt
  where receipt.id = p_receipt_id
    and receipt.branch_id = v_branch_id;
end;
$$;

revoke all on function public.tafi_admin_list_employee_operations_access(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_set_branch_crj_receipt_upload_access(uuid, uuid, boolean)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_operations_access(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_require_crj_receipt_upload_access(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_crj_receipt_uploads(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_upload_crj_receipt_image(uuid, date, text, text, text)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_crj_receipt_image(uuid, uuid)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_employee_operations_access(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_branch_crj_receipt_upload_access(uuid, uuid, boolean)
  to anon, authenticated;
grant execute on function public.employee_app_get_operations_access(uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_crj_receipt_uploads(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_upload_crj_receipt_image(uuid, date, text, text, text)
  to anon, authenticated;
grant execute on function public.employee_app_get_crj_receipt_image(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
