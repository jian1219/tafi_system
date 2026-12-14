-- TAFI SYSTEM SUPABASE SCHEMA - PART 08 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: accountant_management.sql =====
-- Run after super_admin_login.sql and tafi_admin_management.sql.
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.accountant (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  email text not null,
  password_hash text not null,
  created_at timestamptz not null default now()
);

create unique index if not exists accountant_email_lower_idx
  on public.accountant (lower(email));

alter table public.accountant enable row level security;
revoke all on table public.accountant from public, anon, authenticated;

create table if not exists public.accountant_session (
  session_token uuid primary key default gen_random_uuid(),
  accountant_id uuid not null references public.accountant(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);

alter table public.accountant_session enable row level security;
revoke all on table public.accountant_session from public, anon, authenticated;

do $$
begin
  if to_regclass('public.inventory_information') is not null then
    if to_regclass('public.accountant_inventory_information') is not null
      or to_regclass('public.tafi_inventory_information') is not null
      or to_regclass('public.tafi_invintory_information') is not null then
      raise exception 'Multiple inventory tables exist. Resolve or merge their records before renaming.';
    end if;
  elsif to_regclass('public.accountant_inventory_information') is not null then
    if to_regclass('public.tafi_inventory_information') is not null
      or to_regclass('public.tafi_invintory_information') is not null then
      raise exception 'Multiple inventory tables exist. Resolve or merge their records before renaming.';
    end if;
    alter table public.accountant_inventory_information
      rename to inventory_information;
  elsif to_regclass('public.tafi_inventory_information') is not null then
    if to_regclass('public.tafi_invintory_information') is not null then
      raise exception 'Multiple inventory tables exist. Resolve or merge their records before renaming.';
    end if;
    alter table public.tafi_inventory_information
      rename to inventory_information;
  elsif to_regclass('public.tafi_invintory_information') is not null then
    alter table public.tafi_invintory_information
      rename to inventory_information;
  end if;
end;
$$;

create table if not exists public.inventory_information (
  id uuid primary key default gen_random_uuid(),
  stock_no text not null,
  category text not null,
  item_description text not null,
  unit_of_measure text not null,
  supplier text not null,
  created_by_accountant_id uuid not null
    references public.accountant(id) on delete restrict,
  created_at timestamptz not null default now()
);

alter table public.inventory_information enable row level security;
revoke all on table public.inventory_information from public, anon, authenticated;

create or replace function public.super_admin_list_accountants(
  p_super_admin_email text,
  p_super_admin_password text
)
returns table (
  accountant_id uuid,
  accountant_name text,
  accountant_email text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(p_super_admin_password, account.password_hash)
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  return query
  select accountant.id, accountant.name, accountant.email, accountant.created_at
  from public.accountant
  order by accountant.created_at desc;
end;
$$;

create or replace function public.super_admin_create_accountant(
  p_super_admin_email text,
  p_super_admin_password text,
  p_accountant_name text,
  p_accountant_email text,
  p_accountant_password text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  new_accountant_id uuid;
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(p_super_admin_password, account.password_hash)
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if nullif(trim(p_accountant_name), '') is null
    or nullif(trim(p_accountant_email), '') is null
    or nullif(p_accountant_password, '') is null then
    raise exception 'Accountant name, email, and password are required';
  end if;

  if length(p_accountant_password) < 8 then
    raise exception 'Accountant password must be at least 8 characters';
  end if;

  if exists (
    select 1
    from public.accountant
    where lower(email) = lower(trim(p_accountant_email))
  ) then
    raise exception 'An Accountant with this email already exists';
  end if;

  insert into public.accountant (name, email, password_hash)
  values (
    trim(p_accountant_name),
    lower(trim(p_accountant_email)),
    extensions.crypt(p_accountant_password, extensions.gen_salt('bf'))
  )
  returning id into new_accountant_id;

  return new_accountant_id;
end;
$$;

create or replace function public.accountant_login(
  p_email text,
  p_password text
)
returns table (
  session_token uuid,
  accountant_id uuid,
  accountant_name text,
  accountant_email text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  accountant_account public.accountant%rowtype;
  new_session_token uuid;
begin
  select account.* into accountant_account
  from public.accountant as account
  where lower(account.email) = lower(trim(p_email))
    and account.password_hash = extensions.crypt(p_password, account.password_hash)
  limit 1;

  if not found then
    return;
  end if;

  insert into public.accountant_session as created_session (accountant_id)
  values (accountant_account.id)
  returning created_session.session_token into new_session_token;

  return query
  select new_session_token, accountant_account.id, accountant_account.name, accountant_account.email;
end;
$$;

create or replace function public.accountant_logout(p_session_token uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.accountant_session
  where session_token = p_session_token;
$$;

create or replace function public.accountant_list_inventory_information(
  p_session_token uuid
)
returns table (
  inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  supplier text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select inventory.id,
         inventory.stock_no,
         inventory.category,
         inventory.item_description,
         inventory.unit_of_measure,
         inventory.supplier,
         inventory.created_at
  from public.inventory_information as inventory
  order by inventory.stock_no, inventory.created_at desc;
end;
$$;

create or replace function public.accountant_create_inventory_information(
  p_session_token uuid,
  p_stock_no text,
  p_category text,
  p_item_description text,
  p_unit_of_measure text,
  p_supplier text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  accountant_id uuid;
  inventory_id uuid;
begin
  select accountant_session.accountant_id
  into accountant_id
  from public.accountant_session as accountant_session
  where accountant_session.session_token = p_session_token
    and accountant_session.expires_at > now();

  if not found then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(trim(p_stock_no), '') is null
    or nullif(trim(p_category), '') is null
    or nullif(trim(p_item_description), '') is null
    or nullif(trim(p_unit_of_measure), '') is null
    or nullif(trim(p_supplier), '') is null then
    raise exception 'Stock number, category, item description, unit of measure, and supplier are required';
  end if;

  insert into public.inventory_information (
    stock_no,
    category,
    item_description,
    unit_of_measure,
    supplier,
    created_by_accountant_id
  )
  values (
    trim(p_stock_no),
    trim(p_category),
    trim(p_item_description),
    trim(p_unit_of_measure),
    trim(p_supplier),
    accountant_id
  )
  returning id into inventory_id;

  return inventory_id;
end;
$$;

revoke all on function public.super_admin_list_accountants(text, text) from public;
revoke all on function public.super_admin_create_accountant(text, text, text, text, text) from public;
revoke all on function public.accountant_login(text, text) from public;
revoke all on function public.accountant_logout(uuid) from public;
revoke all on function public.accountant_list_inventory_information(uuid) from public;
revoke all on function public.accountant_create_inventory_information(uuid, text, text, text, text, text) from public;

grant execute on function public.super_admin_list_accountants(text, text) to anon, authenticated;
grant execute on function public.super_admin_create_accountant(text, text, text, text, text) to anon, authenticated;
grant execute on function public.accountant_login(text, text) to anon, authenticated;
grant execute on function public.accountant_logout(uuid) to anon, authenticated;
grant execute on function public.accountant_list_inventory_information(uuid) to anon, authenticated;
grant execute on function public.accountant_create_inventory_information(uuid, text, text, text, text, text) to anon, authenticated;
-- ===== SOURCE MIGRATION: attendance_period_controls.sql =====
-- Run after tafi_complete_schema.sql, branch_employee_contributions.sql, and
-- tafi_admin_management.sql.
begin;

create table if not exists public.employee_attendance_period_control (
  branch_id uuid not null references public.branch(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  is_locked boolean not null,
  updated_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (branch_id, period_start),
  check (period_start <= period_end)
);

alter table public.employee_attendance_period_control enable row level security;
revoke all on table public.employee_attendance_period_control from public, anon, authenticated;

create table if not exists public.employee_attendance_period_unlock_request (
  id bigint generated by default as identity primary key,
  branch_id uuid not null references public.branch(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  requested_by_branch_admin_id uuid not null
    references public.branch_admin(id) on delete cascade,
  requested_at timestamptz not null default now(),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'denied')),
  resolved_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  resolved_at timestamptz,
  check (period_start <= period_end)
);

create unique index if not exists employee_attendance_period_unlock_request_pending_idx
  on public.employee_attendance_period_unlock_request (branch_id, period_start)
  where status = 'pending';
create index if not exists employee_attendance_period_unlock_request_period_idx
  on public.employee_attendance_period_unlock_request (branch_id, period_start, requested_at desc);

alter table public.employee_attendance_period_unlock_request enable row level security;
revoke all on table public.employee_attendance_period_unlock_request from public, anon, authenticated;

create or replace function public.attendance_period_bounds(p_attendance_date date)
returns table (start_date date, end_date date)
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_month_start date;
  v_month_end date;
  v_first_day_of_week integer;
  v_first_period_end date;
  v_period_start date;
  v_period_end date;
begin
  if p_attendance_date is null then
    raise exception 'Attendance date is required';
  end if;

  v_month_start := date_trunc('month', p_attendance_date)::date;
  v_month_end := (v_month_start + interval '1 month - 1 day')::date;
  v_first_day_of_week := extract(dow from v_month_start)::integer;

  if v_first_day_of_week <> 0 then
    v_first_period_end := least(
      v_month_start + (6 - v_first_day_of_week),
      v_month_end
    );
    if p_attendance_date <= v_first_period_end then
      return query select v_month_start, v_first_period_end;
      return;
    end if;
    v_period_start := v_first_period_end + 1;
  else
    v_period_start := v_month_start;
  end if;

  loop
    v_period_end := v_period_start + 6;
    if v_period_end <= v_month_end then
      if p_attendance_date <= v_period_end then
        return query select v_period_start, v_period_end;
        return;
      end if;
      v_period_start := v_period_end + 1;
    else
      return query select v_period_start, v_month_end;
      return;
    end if;
  end loop;
end;
$$;

create or replace function public.attendance_period_lock_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_period_start date;
  v_period_end date;
  v_manual_lock boolean;
begin
  if new.submitted_by is null then
    return new;
  end if;

  select employee.branch_id
  into v_branch_id
  from public.employee as employee
  where employee.id = new.employee_id;

  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(new.attendance_date) as bounds;

  select control.is_locked
  into v_manual_lock
  from public.employee_attendance_period_control as control
  where control.branch_id = v_branch_id
    and control.period_start = v_period_start;

  if coalesce(v_manual_lock, v_period_end < timezone('Asia/Manila', now())::date) then
    raise exception 'This attendance period is locked. Request TAFI Admin to unlock it.'
      using errcode = '55000';
  end if;

  return new;
end;
$$;

drop trigger if exists employee_attendance_period_lock_guard
  on public.employee_attendance;
create trigger employee_attendance_period_lock_guard
before insert or update on public.employee_attendance
for each row execute function public.attendance_period_lock_guard();

create or replace function public.branch_admin_get_attendance_period_control(
  p_session_token uuid,
  p_attendance_date date
)
returns table (
  period_start date,
  period_end date,
  is_locked boolean,
  is_automatic boolean,
  pending_request_id bigint,
  requested_by text,
  requested_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_period_start date;
  v_period_end date;
begin
  select branch_admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(p_attendance_date) as bounds;

  return query
  select v_period_start,
    v_period_end,
    coalesce(control.is_locked, v_period_end < timezone('Asia/Manila', now())::date),
    control.branch_id is null,
    request.id,
    branch_admin.name,
    request.requested_at
  from (select 1) as anchor
  left join public.employee_attendance_period_control as control
    on control.branch_id = v_branch_id
    and control.period_start = v_period_start
  left join lateral (
    select unlock_request.id,
      unlock_request.requested_by_branch_admin_id,
      unlock_request.requested_at
    from public.employee_attendance_period_unlock_request as unlock_request
    where unlock_request.branch_id = v_branch_id
      and unlock_request.period_start = v_period_start
      and unlock_request.status = 'pending'
    order by unlock_request.requested_at desc
    limit 1
  ) as request on true
  left join public.branch_admin as branch_admin
    on branch_admin.id = request.requested_by_branch_admin_id;
end;
$$;

create or replace function public.branch_admin_request_attendance_period_unlock(
  p_session_token uuid,
  p_attendance_date date
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_admin_id uuid;
  v_branch_id uuid;
  v_period_start date;
  v_period_end date;
  v_request_id bigint;
begin
  select branch_admin.id, branch_admin.branch_id
  into v_branch_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(p_attendance_date) as bounds;

  if not coalesce((
    select control.is_locked
    from public.employee_attendance_period_control as control
    where control.branch_id = v_branch_id
      and control.period_start = v_period_start
  ), v_period_end < timezone('Asia/Manila', now())::date) then
    raise exception 'This attendance period is already unlocked';
  end if;

  insert into public.employee_attendance_period_unlock_request (
    branch_id, period_start, period_end, requested_by_branch_admin_id
  )
  values (v_branch_id, v_period_start, v_period_end, v_branch_admin_id)
  on conflict (branch_id, period_start) where status = 'pending'
  do update set
    requested_by_branch_admin_id = excluded.requested_by_branch_admin_id,
    requested_at = now()
  returning id into v_request_id;

  return v_request_id;
end;
$$;

create or replace function public.tafi_admin_list_attendance_period_controls(
  p_session_token uuid,
  p_branch_id uuid,
  p_period_starts jsonb
)
returns table (
  period_start date,
  period_end date,
  is_locked boolean,
  is_automatic boolean,
  pending_request_id bigint,
  requested_by text,
  requested_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_requested_start date;
  v_period_start date;
  v_period_end date;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id)
    or jsonb_typeof(p_period_starts) is distinct from 'array' then
    raise exception 'A valid branch and array of attendance period starts are required';
  end if;

  for v_requested_start in
    select period_start.value::date
    from jsonb_array_elements_text(p_period_starts) as period_start(value)
  loop
    select bounds.start_date, bounds.end_date
    into v_period_start, v_period_end
    from public.attendance_period_bounds(v_requested_start) as bounds;

    if v_period_start <> v_requested_start then
      raise exception 'Invalid attendance period start date';
    end if;

    return query
    select v_period_start,
      v_period_end,
      coalesce(control.is_locked, v_period_end < timezone('Asia/Manila', now())::date),
      control.branch_id is null,
      request.id,
      branch_admin.name,
      request.requested_at
    from (select 1) as anchor
    left join public.employee_attendance_period_control as control
      on control.branch_id = p_branch_id
      and control.period_start = v_period_start
    left join lateral (
      select unlock_request.id,
        unlock_request.requested_by_branch_admin_id,
        unlock_request.requested_at
      from public.employee_attendance_period_unlock_request as unlock_request
      where unlock_request.branch_id = p_branch_id
        and unlock_request.period_start = v_period_start
        and unlock_request.status = 'pending'
      order by unlock_request.requested_at desc
      limit 1
    ) as request on true
    left join public.branch_admin as branch_admin
      on branch_admin.id = request.requested_by_branch_admin_id;
  end loop;
end;
$$;

create or replace function public.tafi_admin_set_attendance_period_lock(
  p_session_token uuid,
  p_branch_id uuid,
  p_period_start date,
  p_period_end date,
  p_is_locked boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_expected_start date;
  v_expected_end date;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or p_period_start is null
    or p_period_end is null
    or p_is_locked is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'A valid branch, period, and lock status are required';
  end if;

  select bounds.start_date, bounds.end_date
  into v_expected_start, v_expected_end
  from public.attendance_period_bounds(p_period_start) as bounds;
  if v_expected_start <> p_period_start or v_expected_end <> p_period_end then
    raise exception 'Attendance period dates do not match a valid payroll period';
  end if;

  insert into public.employee_attendance_period_control (
    branch_id, period_start, period_end, is_locked, updated_by_tafi_admin_id, updated_at
  )
  values (p_branch_id, p_period_start, p_period_end, p_is_locked, v_admin_id, now())
  on conflict (branch_id, period_start) do update
  set period_end = excluded.period_end,
    is_locked = excluded.is_locked,
    updated_by_tafi_admin_id = excluded.updated_by_tafi_admin_id,
    updated_at = now();

  update public.employee_attendance_period_unlock_request as request
  set status = case when p_is_locked then 'denied' else 'approved' end,
    resolved_by_tafi_admin_id = v_admin_id,
    resolved_at = now()
  where request.branch_id = p_branch_id
    and request.period_start = p_period_start
    and request.status = 'pending';

  return true;
end;
$$;

revoke all on function public.attendance_period_bounds(date) from public;
revoke all on function public.attendance_period_lock_guard() from public;
revoke all on function public.branch_admin_get_attendance_period_control(uuid, date) from public;
revoke all on function public.branch_admin_request_attendance_period_unlock(uuid, date) from public;
revoke all on function public.tafi_admin_list_attendance_period_controls(uuid, uuid, jsonb) from public;
revoke all on function public.tafi_admin_set_attendance_period_lock(uuid, uuid, date, date, boolean) from public;
grant execute on function public.branch_admin_get_attendance_period_control(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_request_attendance_period_unlock(uuid, date) to anon, authenticated;
grant execute on function public.tafi_admin_list_attendance_period_controls(uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.tafi_admin_set_attendance_period_lock(uuid, uuid, date, date, boolean) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: attendance_sick_emergency_leave.sql =====
begin;

alter table public.employee_attendance
  drop constraint if exists employee_attendance_status_check;

alter table public.employee_attendance
  add constraint employee_attendance_status_check
  check (status in (
    'not_marked',
    'present',
    'present_late',
    'half_day',
    'absent',
    'maternity_leave',
    'paternity_leave',
    'authorized_leave',
    'birthday_leave',
    'sick_leave',
    'emergency_leave',
    'vl_with_pay',
    'vl_without_pay',
    'day_off'
  ));

do $$
declare
  v_function regprocedure;
  v_definition text;
begin
  foreach v_function in array array[
    'public.branch_admin_save_attendance(uuid,date,jsonb)'::regprocedure,
    'public.tafi_admin_save_attendance(uuid,uuid,date,jsonb)'::regprocedure
  ]
  loop
    v_definition := pg_get_functiondef(v_function);
    if position('sick_leave' in v_definition) = 0
      or position('emergency_leave' in v_definition) = 0 then
      v_definition := regexp_replace(
        v_definition,
        '''birthday_leave''[[:space:]]*,[[:space:]]*''vl_with_pay''',
        '''birthday_leave'', ''sick_leave'', ''emergency_leave'', ''vl_with_pay'''
      );
      if position('sick_leave' in v_definition) = 0
        or position('emergency_leave' in v_definition) = 0 then
        raise exception 'Could not add Sick Leave and Emergency Leave attendance statuses to %', v_function;
      end if;
      execute v_definition;
    end if;
  end loop;
end;
$$;

commit;
-- ===== SOURCE MIGRATION: branch_admin_missing_daily_inputs.sql =====
-- Run after branch_management.sql, tafi_complete_schema.sql,
-- branch_employee_contributions.sql, cash_receipts_journal.sql, deposit.sql,
-- branch_cdj.sql, and tafi_admin_management.sql.
begin;

create table if not exists public.branch_daily_no_operation (
  branch_id uuid not null references public.branch(id) on delete cascade,
  operation_date date not null,
  marked_by_branch_admin_id uuid references public.branch_admin(id) on delete set null,
  marked_at timestamptz not null default now(),
  primary key (branch_id, operation_date)
);

alter table public.branch_daily_no_operation enable row level security;
revoke all on table public.branch_daily_no_operation from public, anon, authenticated;

create or replace function public.branch_admin_list_missing_daily_inputs(
  p_session_token uuid,
  p_start_date date,
  p_end_date date
)
returns table (
  branch_id uuid,
  branch_name text,
  report_date date,
  missing_inputs text[]
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_branch_name text;
  v_yesterday date := (now() at time zone 'Asia/Manila')::date - 1;
begin
  select branch_admin.branch_id, branch.name
  into v_branch_id, v_branch_name
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  join public.branch as branch
    on branch.id = branch_admin.branch_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date
    or p_end_date > v_yesterday
    or p_end_date - p_start_date > 90 then
    raise exception 'A valid completed-day date range of at most 91 days is required';
  end if;

  return query
  select v_branch_id,
         v_branch_name,
         calendar_day.day::date,
         missing.missing_inputs
  from generate_series(
         p_start_date::timestamp,
         p_end_date::timestamp,
         interval '1 day'
       ) as calendar_day(day)
  cross join lateral (
    select array_remove(array[
      case when not exists (
        select 1
        from public.employee_attendance as attendance
        join public.employee as employee
          on employee.id = attendance.employee_id
        where employee.branch_id = v_branch_id
          and attendance.attendance_date = calendar_day.day::date
      ) then 'Attendance'::text end,
      case when not exists (
        select 1
        from public.cash_receipts_journal as entry
        where entry.branch_id = v_branch_id
          and entry."date" = calendar_day.day::date
      ) then 'Cash Receipts Journal'::text end,
      case when not exists (
        select 1
        from public.deposit as entry
        where entry.branch_id = v_branch_id
          and entry.date_deposit = calendar_day.day::date
      ) then 'Deposit'::text end,
      case when not exists (
        select 1
        from public.branch_cdj as entry
        where entry.branch_id = v_branch_id
          and entry."date" = calendar_day.day::date
      ) then 'Cash Disbursement Journal'::text end
    ], null) as missing_inputs
  ) as missing
  where cardinality(missing.missing_inputs) > 0
    and not exists (
      select 1
      from public.branch_daily_no_operation as no_operation
      where no_operation.branch_id = v_branch_id
        and no_operation.operation_date = calendar_day.day::date
    )
  order by calendar_day.day desc;
end;
$$;

create or replace function public.tafi_admin_list_missing_daily_inputs(
  p_session_token uuid,
  p_start_date date,
  p_end_date date
)
returns table (
  branch_id uuid,
  branch_name text,
  report_date date,
  missing_inputs text[]
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_yesterday date := (now() at time zone 'Asia/Manila')::date - 1;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date
    or p_end_date > v_yesterday
    or p_end_date - p_start_date > 90 then
    raise exception 'A valid completed-day date range of at most 91 days is required';
  end if;

  return query
  select branch.id,
         branch.name,
         calendar_day.day::date,
         missing.missing_inputs
  from public.branch as branch
  cross join generate_series(
         p_start_date::timestamp,
         p_end_date::timestamp,
         interval '1 day'
       ) as calendar_day(day)
  cross join lateral (
    select array_remove(array[
      case when not exists (
        select 1
        from public.employee_attendance as attendance
        join public.employee as employee
          on employee.id = attendance.employee_id
        where employee.branch_id = branch.id
          and attendance.attendance_date = calendar_day.day::date
      ) then 'Attendance'::text end,
      case when not exists (
        select 1
        from public.cash_receipts_journal as entry
        where entry.branch_id = branch.id
          and entry."date" = calendar_day.day::date
      ) then 'Cash Receipts Journal'::text end,
      case when not exists (
        select 1
        from public.deposit as entry
        where entry.branch_id = branch.id
          and entry.date_deposit = calendar_day.day::date
      ) then 'Deposit'::text end,
      case when not exists (
        select 1
        from public.branch_cdj as entry
        where entry.branch_id = branch.id
          and entry."date" = calendar_day.day::date
      ) then 'Cash Disbursement Journal'::text end
    ], null) as missing_inputs
  ) as missing
  where cardinality(missing.missing_inputs) > 0
    and not exists (
      select 1
      from public.branch_daily_no_operation as no_operation
      where no_operation.branch_id = branch.id
        and no_operation.operation_date = calendar_day.day::date
    )
  order by branch.name, calendar_day.day desc;
end;
$$;

create or replace function public.branch_admin_mark_date_no_operation(
  p_session_token uuid,
  p_operation_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_branch_admin_id uuid;
begin
  select branch_admin.branch_id, branch_admin.id
  into v_branch_id, v_branch_admin_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_operation_date is null
    or p_operation_date > (now() at time zone 'Asia/Manila')::date then
    raise exception 'A valid current or past operation date is required';
  end if;

  insert into public.branch_daily_no_operation (
    branch_id,
    operation_date,
    marked_by_branch_admin_id,
    marked_at
  )
  values (
    v_branch_id,
    p_operation_date,
    v_branch_admin_id,
    now()
  )
  on conflict (branch_id, operation_date)
  do update set
    marked_by_branch_admin_id = excluded.marked_by_branch_admin_id,
    marked_at = excluded.marked_at;
end;
$$;

revoke all on function public.branch_admin_list_missing_daily_inputs(uuid, date, date) from public;
revoke all on function public.tafi_admin_list_missing_daily_inputs(uuid, date, date) from public;
revoke all on function public.branch_admin_mark_date_no_operation(uuid, date) from public;

grant execute on function public.branch_admin_list_missing_daily_inputs(uuid, date, date) to anon, authenticated;
grant execute on function public.tafi_admin_list_missing_daily_inputs(uuid, date, date) to anon, authenticated;
grant execute on function public.branch_admin_mark_date_no_operation(uuid, date) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: branch_cdj_selectable_date.sql =====
-- Run after branch_cdj.sql and branch_daily_summary_cdj.sql.
begin;

do $$
begin
  if to_regclass('public.branch_cdj') is null
    or to_regclass('public.branch_daily_summary_cdj') is null
    or to_regprocedure(
      'public.branch_admin_create_cdj_entry(uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric)'
    ) is null
    or to_regprocedure('public.branch_cdj_sync_daily_summary()') is null then
    raise exception 'Install the Branch CDJ and daily summary migrations first.';
  end if;

  if not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.branch_cdj'::regclass
      and tgname = 'branch_cdj_sync_daily_summary'
      and not tgisinternal
  ) then
    raise exception 'The Branch CDJ daily summary trigger is missing.';
  end if;
end;
$$;

create or replace function public.branch_admin_create_cdj_entry_with_date(
  p_session_token uuid,
  p_date date,
  p_ref_no text,
  p_disbursement_voucher_no text,
  p_description text,
  p_account_titles text,
  p_payee_supplier text,
  p_tin text,
  p_cash numeric,
  p_bank_transfer numeric,
  p_gcash numeric,
  p_cwt numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry_id uuid;
begin
  if p_date is null then
    raise exception 'A Cash Disbursement Journal date is required.';
  end if;

  v_entry_id := public.branch_admin_create_cdj_entry(
    p_session_token,
    p_ref_no,
    p_disbursement_voucher_no,
    p_description,
    p_account_titles,
    p_payee_supplier,
    p_tin,
    p_cash,
    p_bank_transfer,
    p_gcash,
    p_cwt
  );

  update public.branch_cdj
  set "date" = p_date
  where id = v_entry_id;

  return v_entry_id;
end;
$$;

create or replace function public.branch_admin_update_cdj_entry_with_date(
  p_session_token uuid,
  p_entry_id uuid,
  p_date date,
  p_ref_no text,
  p_disbursement_voucher_no text,
  p_description text,
  p_account_titles text,
  p_payee_supplier text,
  p_tin text,
  p_cash numeric,
  p_bank_transfer numeric,
  p_gcash numeric,
  p_cwt numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
  v_entry_id uuid;
begin
  select branch_admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if not exists (
    select 1
    from public.branch_cdj as entry
    where entry.id = p_entry_id
      and entry.branch_id = v_branch_id
  ) then
    raise exception 'Cash Disbursement Journal entry not found or does not belong to this branch';
  end if;

  if p_date is null then
    raise exception 'A Cash Disbursement Journal date is required.';
  end if;

  if nullif(btrim(p_description), '') is null
    or nullif(btrim(p_payee_supplier), '') is null then
    raise exception 'Description and Payee / Supplier are required';
  end if;

  if p_account_titles is null or btrim(p_account_titles) not in (
    'Accounts Receivable',
    'Advances to Employees',
    'Accounts Payable',
    'Accrued Expenses',
    'Lease Liability',
    'Franchise Payable',
    'VAT/WHHT PAYABLE',
    'Inventory - Tuna',
    'Inventory - Produce',
    'Inventory - Dry Goods',
    'Inventory - Dairy and Chilled Items',
    'Inventory - Packaging Materials',
    'Inventory - Beverages',
    'Inventory - Kitchen Supplies',
    'Inventory - Dining Supplies',
    'Admin Supplies',
    'Counter Supplies',
    'Cleaning Supplies',
    'Kitchen Equipment',
    'Dining Equipment',
    'Office Equipment',
    'Kitchen Furnitures & Fixtures',
    'Office Furnitures & Fixtures',
    'Wages - Service Crews',
    'Franchise Royalty Fees',
    'Advertising Expense',
    'Salaries Expense',
    'Employee Benefit Expense',
    'Travel and Accommodation Expense',
    'Performance Bonus Expense',
    'Human Resource Expense',
    'Professional Fees',
    'SSS Expense',
    'PhilHealth Expense',
    'Pag-Ibig Expense',
    'Rent Expense',
    'Insurance Expense',
    'Utilities Expense',
    'Communication Expenses',
    'Parking Attendant Fee',
    'Garbage Fee',
    'Transportation Expense',
    'Repairs and Maintenance',
    'Bank Charges',
    'Miscellaneous Expenses',
    'Taxes and Licenses',
    'Interest Expense',
    'Income Tax Expense'
  ) then
    raise exception 'Select a valid account title';
  end if;

  if v_cash < 0 or v_bank_transfer < 0 or v_gcash < 0 or v_cwt < 0
    or v_cash::text in ('NaN', 'Infinity', '-Infinity')
    or v_bank_transfer::text in ('NaN', 'Infinity', '-Infinity')
    or v_gcash::text in ('NaN', 'Infinity', '-Infinity')
    or v_cwt::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'Amounts must be finite values of zero or greater';
  end if;

  if v_cash + v_bank_transfer + v_gcash + v_cwt <= 0 then
    raise exception 'Enter an amount greater than zero';
  end if;

  update public.branch_cdj as entry
  set "date" = p_date,
      ref_no = coalesce(btrim(p_ref_no), ''),
      disbursement_voucher_no = coalesce(btrim(p_disbursement_voucher_no), ''),
      description = btrim(p_description),
      account_titles = btrim(p_account_titles),
      payee_supplier = btrim(p_payee_supplier),
      tin = coalesce(btrim(p_tin), ''),
      cash = v_cash,
      bank_transfer = v_bank_transfer,
      gcash = v_gcash,
      cwt = v_cwt
  where entry.id = p_entry_id
    and entry.branch_id = v_branch_id
  returning entry.id into v_entry_id;

  if not found then
    raise exception 'Cash Disbursement Journal entry not found or does not belong to this branch';
  end if;

  return v_entry_id;
end;
$$;

create or replace function public.branch_admin_delete_cdj_entry(
  p_session_token uuid,
  p_entry_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_entry_id is null then
    raise exception 'Select a Cash Disbursement Journal entry to delete';
  end if;

  delete from public.branch_cdj as entry
  where entry.id = p_entry_id
    and entry.branch_id = v_branch_id;

  if not found then
    raise exception 'Cash Disbursement Journal entry not found or does not belong to this branch';
  end if;

  return true;
end;
$$;

revoke all on function public.branch_admin_create_cdj_entry_with_date(
  uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public, anon, authenticated;

grant execute on function public.branch_admin_create_cdj_entry_with_date(
  uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;

revoke all on function public.branch_admin_update_cdj_entry_with_date(
  uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public, anon, authenticated;

grant execute on function public.branch_admin_update_cdj_entry_with_date(
  uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;

revoke all on function public.branch_admin_delete_cdj_entry(uuid, uuid)
  from public, anon, authenticated;

grant execute on function public.branch_admin_delete_cdj_entry(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: daily_summary_crj.sql =====
-- Run after branch_management.sql, cash_receipts_journal.sql, and deposit.sql.
begin;

create table if not exists public.daily_summary_crj (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null,
  code text not null,
  total_gross_sales numeric(14, 2) not null default 0,
  contra_sales numeric(14, 2) not null default 0,
  total_noncash_sales numeric(14, 2) not null default 0,
  total_cash_sales numeric(14, 2) not null default 0,
  net_cash_available numeric(14, 2) not null default 0,
  cash_count numeric(14, 2) not null default 0,
  total_cash_deposited numeric(14, 2) not null default 0,
  difference numeric(14, 2) not null default 0,
  remarks text,
  created_at timestamptz not null default now()
);

drop index if exists public.daily_summary_crj_branch_date_idx;
create unique index if not exists daily_summary_crj_branch_date_uidx
  on public.daily_summary_crj (branch_id, "date");

alter table public.daily_summary_crj enable row level security;
revoke all on table public.daily_summary_crj from public, anon, authenticated;

create or replace function public.daily_summary_crj_refresh(
  p_branch_id uuid,
  p_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_branch_id is null or p_date is null then
    return;
  end if;

  perform pg_advisory_xact_lock(
    hashtext(p_branch_id::text),
    hashtext(p_date::text)
  );

  if not exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = p_branch_id
      and entry."date" = p_date
  ) then
    delete from public.daily_summary_crj as summary
    where summary.branch_id = p_branch_id
      and summary."date" = p_date;
    return;
  end if;

  insert into public.daily_summary_crj (
    branch_id,
    "date",
    code,
    total_gross_sales,
    contra_sales,
    total_noncash_sales,
    total_cash_sales,
    net_cash_available,
    cash_count,
    total_cash_deposited,
    difference,
    remarks
  )
  select
    p_branch_id,
    p_date,
    string_agg(entry.si_no, ', ' order by entry.created_at, entry.id),
    coalesce(sum(entry.gross_sales), 0),
    coalesce(sum(entry.discount + entry.returns), 0),
    coalesce(sum(entry.total_noncash_sales), 0),
    coalesce(sum(entry.net_cash_sales), 0),
    coalesce(sum(entry.net_cash_available), 0),
    coalesce(sum(entry.cash_count), 0),
    coalesce((
      select sum(saved_deposit.total_deposit)
      from public.deposit as saved_deposit
      where saved_deposit.branch_id = p_branch_id
        and saved_deposit.date_deposit = p_date
    ), 0),
    coalesce(sum(entry.difference), 0),
    null
  from public.cash_receipts_journal as entry
  where entry.branch_id = p_branch_id
    and entry."date" = p_date
  on conflict (branch_id, "date") do update set
    code = excluded.code,
    total_gross_sales = excluded.total_gross_sales,
    contra_sales = excluded.contra_sales,
    total_noncash_sales = excluded.total_noncash_sales,
    total_cash_sales = excluded.total_cash_sales,
    net_cash_available = excluded.net_cash_available,
    cash_count = excluded.cash_count,
    total_cash_deposited = excluded.total_cash_deposited,
    difference = excluded.difference,
    remarks = excluded.remarks;
end;
$$;

create or replace function public.daily_summary_crj_sync_cash_receipts()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.daily_summary_crj_refresh(old.branch_id, old."date");
    return old;
  end if;

  if tg_op = 'UPDATE'
    and (old.branch_id, old."date") is distinct from (new.branch_id, new."date") then
    perform public.daily_summary_crj_refresh(old.branch_id, old."date");
  end if;

  perform public.daily_summary_crj_refresh(new.branch_id, new."date");
  return new;
end;
$$;

drop trigger if exists daily_summary_crj_sync_cash_receipts
  on public.cash_receipts_journal;
create trigger daily_summary_crj_sync_cash_receipts
after insert or update or delete on public.cash_receipts_journal
for each row execute function public.daily_summary_crj_sync_cash_receipts();

create or replace function public.daily_summary_crj_sync_deposit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.daily_summary_crj_refresh(old.branch_id, old.date_deposit);
    return old;
  end if;

  if tg_op = 'UPDATE'
    and (old.branch_id, old.date_deposit) is distinct from (new.branch_id, new.date_deposit) then
    perform public.daily_summary_crj_refresh(old.branch_id, old.date_deposit);
  end if;

  perform public.daily_summary_crj_refresh(new.branch_id, new.date_deposit);
  return new;
end;
$$;

drop trigger if exists daily_summary_crj_sync_deposit on public.deposit;
create trigger daily_summary_crj_sync_deposit
after insert or update or delete on public.deposit
for each row execute function public.daily_summary_crj_sync_deposit();

revoke all on function public.daily_summary_crj_refresh(uuid, date)
  from public, anon, authenticated;
revoke all on function public.daily_summary_crj_sync_cash_receipts()
  from public, anon, authenticated;
revoke all on function public.daily_summary_crj_sync_deposit()
  from public, anon, authenticated;

do $$
declare
  v_branch_id uuid;
  v_date date;
begin
  for v_branch_id, v_date in
    select entry.branch_id, entry."date"
    from public.cash_receipts_journal as entry
    group by entry.branch_id, entry."date"
    union
    select summary.branch_id, summary."date"
    from public.daily_summary_crj as summary
  loop
    perform public.daily_summary_crj_refresh(v_branch_id, v_date);
  end loop;
end;
$$;

create or replace function public.branch_admin_list_daily_summary_crj(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.daily_summary_crj
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Receipts Journal summary page range';
  end if;

  return query
  select summary.*
  from public.daily_summary_crj as summary
  where summary.branch_id = v_branch_id
  order by summary."date" desc, summary.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.branch_admin_list_daily_summary_crj(uuid, integer, integer)
  from public, anon, authenticated;
grant execute on function public.branch_admin_list_daily_summary_crj(uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: tafi_admin_branch_cdj.sql =====
-- Run after branch_cdj.sql, branch_daily_summary_cdj.sql, and tafi_admin_management.sql.
begin;

create or replace function public.tafi_admin_list_branch_cdj_entries(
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
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Disbursement Journal page range';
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

create or replace function public.tafi_admin_list_branch_daily_summary_cdj(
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
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid daily summary page range';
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

revoke all on function public.tafi_admin_list_branch_cdj_entries(uuid, uuid, integer, integer)
  from public;
grant execute on function public.tafi_admin_list_branch_cdj_entries(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.tafi_admin_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  from public;
grant execute on function public.tafi_admin_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
