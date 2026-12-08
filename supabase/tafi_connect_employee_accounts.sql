begin;

-- Run after tafi_admin_management.sql,
-- super_admin_employee_accounts.sql, and
-- super_admin_standalone_employee_accounts.sql.

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null then
    raise exception
      'Apply TAFI Admin management and employee account migrations first';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'employee_account'
      and column_name = 'account_name'
  ) then
    raise exception
      'Apply super_admin_standalone_employee_accounts.sql before this migration';
  end if;
end;
$$;

create or replace function public.tafi_admin_list_connect_employee_accounts(
  p_session_token uuid
)
returns table (
  account_id uuid,
  account_type text,
  account_name text,
  employee_code text,
  employee_position text,
  branch_name text,
  employment_status text,
  account_email text,
  created_at timestamptz,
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
    raise exception 'Invalid or expired TAFI Admin session'
      using errcode = '28000';
  end if;

  return query
  select account.id,
    case when account.employee_id is null then 'standalone' else 'employee' end,
    coalesce(employee.name, account.account_name),
    employee.employee_code,
    employee.position,
    branch.name,
    employee.employment_status,
    account.email,
    account.created_at,
    account.updated_at
  from public.employee_account as account
  left join public.employee as employee
    on employee.id = account.employee_id
  left join public.branch as branch
    on branch.id = employee.branch_id
  order by
    case when account.employee_id is null then 1 else 0 end,
    lower(coalesce(employee.name, account.account_name, account.email)),
    lower(account.email);
end;
$$;

revoke all on function public.tafi_admin_list_connect_employee_accounts(uuid)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_list_connect_employee_accounts(uuid)
  to anon, authenticated;

commit;
