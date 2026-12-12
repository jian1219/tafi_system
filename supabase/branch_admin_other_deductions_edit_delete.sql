begin;

create or replace function public.branch_admin_update_other_deduction(
  p_session_token uuid,
  p_deduction_id uuid,
  p_employee_code text,
  p_period_start date,
  p_period_end date,
  p_description text,
  p_amount numeric
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_existing_period_start date;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_deduction_id is null
    or nullif(trim(p_employee_code), '') is null
    or p_period_start is null
    or p_period_end is null
    or p_period_end < p_period_start
    or p_period_end > p_period_start + 6 then
    raise exception 'Choose a valid employee and payroll week';
  end if;
  if nullif(trim(p_description), '') is null or length(trim(p_description)) > 200 then
    raise exception 'Enter a description of up to 200 characters';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Deduction amount must be greater than zero';
  end if;

  select deduction.period_start into v_existing_period_start
  from public.branch_employee_other_deduction as deduction
  where deduction.id = p_deduction_id
    and deduction.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'Other deduction was not found in this branch';
  end if;

  if exists (
    select 1
    from public.branch_weekly_payroll_snapshot as snapshot
    where snapshot.branch_id = v_branch_id
      and snapshot.period_start in (v_existing_period_start, p_period_start)
  ) then
    raise exception 'This deduction belongs to a saved payroll snapshot and cannot be edited';
  end if;

  if not exists (
    select 1
    from public.employee as employee
    where employee.branch_id = v_branch_id
      and employee.employee_code = trim(p_employee_code)
  ) then
    raise exception 'Employee was not found in this branch';
  end if;

  update public.branch_employee_other_deduction
  set employee_code = trim(p_employee_code),
      period_start = p_period_start,
      period_end = p_period_end,
      description = trim(p_description),
      amount = p_amount
  where id = p_deduction_id
    and branch_id = v_branch_id;

  return true;
end;
$$;

create or replace function public.branch_admin_delete_other_deduction(
  p_session_token uuid,
  p_deduction_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_period_start date;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_deduction_id is null then
    raise exception 'Choose an other deduction to delete';
  end if;

  select deduction.period_start into v_period_start
  from public.branch_employee_other_deduction as deduction
  where deduction.id = p_deduction_id
    and deduction.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'Other deduction was not found in this branch';
  end if;

  if exists (
    select 1
    from public.branch_weekly_payroll_snapshot as snapshot
    where snapshot.branch_id = v_branch_id
      and snapshot.period_start = v_period_start
  ) then
    raise exception 'This deduction belongs to a saved payroll snapshot and cannot be deleted';
  end if;

  delete from public.branch_employee_other_deduction
  where id = p_deduction_id
    and branch_id = v_branch_id;

  return true;
end;
$$;

revoke all on function public.branch_admin_update_other_deduction(uuid, uuid, text, date, date, text, numeric) from public;
revoke all on function public.branch_admin_delete_other_deduction(uuid, uuid) from public;
grant execute on function public.branch_admin_update_other_deduction(uuid, uuid, text, date, date, text, numeric) to anon, authenticated;
grant execute on function public.branch_admin_delete_other_deduction(uuid, uuid) to anon, authenticated;

commit;
