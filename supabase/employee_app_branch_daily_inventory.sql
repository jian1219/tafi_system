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
