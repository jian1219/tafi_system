-- TAFI SYSTEM SUPABASE SCHEMA - PART 04 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_employee_leave_credits.sql =====
begin;

-- Run after tafi_complete_schema.sql and branch_employee_contributions.sql.
-- Then apply tafi_admin_management.sql to enable TAFI Admin leave-credit tools.
alter table public.employee
  add column if not exists probationary_start_date date,
  add column if not exists regular_start_date date;

create table if not exists public.branch_employee_leave_request (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  start_date date not null,
  end_date date not null,
  credit_days numeric(8, 2) not null check (credit_days > 0),
  reason text not null check (nullif(trim(reason), '') is not null),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  requested_by_branch_admin_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint branch_employee_leave_request_date_order check (end_date >= start_date),
  constraint branch_employee_leave_request_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code) on update cascade on delete restrict,
  constraint branch_employee_leave_request_admin_fk
    foreign key (requested_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.branch_employee_leave_credit_adjustment (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  credit_days numeric(8, 2) not null check (credit_days > 0),
  reason text not null check (nullif(trim(reason), '') is not null),
  created_by_tafi_admin_id uuid not null,
  created_at timestamptz not null default now(),
  constraint branch_employee_leave_credit_adjustment_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code) on update cascade on delete restrict
);

create index if not exists branch_employee_leave_request_branch_status_idx
  on public.branch_employee_leave_request (branch_id, status, created_at desc);
create index if not exists branch_employee_leave_request_employee_idx
  on public.branch_employee_leave_request (branch_id, employee_code, status);
create index if not exists branch_employee_leave_credit_adjustment_employee_idx
  on public.branch_employee_leave_credit_adjustment (branch_id, employee_code, created_at desc);

alter table public.branch_employee_leave_request enable row level security;
alter table public.branch_employee_leave_credit_adjustment enable row level security;
revoke all on table public.branch_employee_leave_request from public, anon, authenticated;
revoke all on table public.branch_employee_leave_credit_adjustment from public, anon, authenticated;

drop function if exists public.branch_admin_list_employee_leave_credits(uuid);

create function public.branch_admin_list_employee_leave_credits(
  p_session_token uuid
)
returns table (
  employee_code text,
  name text,
  employee_position text,
  hire_date date,
  employment_status text,
  employment_classification text,
  earned_credits numeric,
  manual_credits numeric,
  used_credits numeric,
  pending_credits numeric,
  balance numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  with qualifying_months as (
    select attendance.employee_id,
      date_trunc('month', attendance.attendance_date)::date as attendance_month
    from public.employee_attendance as attendance
    join public.employee as employee on employee.id = attendance.employee_id
    where employee.branch_id = v_branch_id
      and attendance.status in ('present', 'present_late')
    group by attendance.employee_id, date_trunc('month', attendance.attendance_date)::date
    having count(distinct attendance.attendance_date) >=
      case when extract(month from min(attendance.attendance_date)) = 2
        then 24 else 26 end
  ),
  earned as (
    select qualifying_months.employee_id, count(*)::numeric * 1.25 as credits
    from qualifying_months
    group by qualifying_months.employee_id
  ),
  manual_totals as (
    select adjustment.employee_code,
      sum(adjustment.credit_days) as credits
    from public.branch_employee_leave_credit_adjustment as adjustment
    where adjustment.branch_id = v_branch_id
    group by adjustment.employee_code
  ),
  request_totals as (
    select leave_request.employee_code,
      coalesce(sum(leave_request.credit_days) filter (where leave_request.status = 'approved'), 0) as used,
      coalesce(sum(leave_request.credit_days) filter (where leave_request.status = 'pending'), 0) as pending
    from public.branch_employee_leave_request as leave_request
    where leave_request.branch_id = v_branch_id
    group by leave_request.employee_code
  )
  select employee.employee_code,
    employee.name,
    employee.position,
    employee.hire_date,
    employee.employment_status,
    employee.employment_classification,
    case when employee.employment_classification = 'Regular'
      then coalesce(earned.credits, 0) else 0 end,
    case when employee.employment_classification = 'Regular'
      then coalesce(manual_totals.credits, 0) else 0 end,
    coalesce(request_totals.used, 0),
    coalesce(request_totals.pending, 0),
    case when employee.employment_classification = 'Regular'
      then coalesce(earned.credits, 0) + coalesce(manual_totals.credits, 0)
        - coalesce(request_totals.used, 0)
      else 0 end
  from public.employee as employee
  left join earned on earned.employee_id = employee.id
  left join manual_totals on manual_totals.employee_code = employee.employee_code
  left join request_totals on request_totals.employee_code = employee.employee_code
  where employee.branch_id = v_branch_id
  order by employee.name, employee.employee_code;
end;
$$;

create or replace function public.branch_admin_list_employee_leave_requests(
  p_session_token uuid
)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
  employee_position text,
  start_date date,
  end_date date,
  credit_days numeric,
  reason text,
  status text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select leave_request.id,
    leave_request.employee_code,
    employee.name,
    employee.position,
    leave_request.start_date,
    leave_request.end_date,
    leave_request.credit_days,
    leave_request.reason,
    leave_request.status,
    leave_request.created_at
  from public.branch_employee_leave_request as leave_request
  join public.employee as employee
    on employee.branch_id = leave_request.branch_id
    and employee.employee_code = leave_request.employee_code
  where leave_request.branch_id = v_branch_id
  order by case when leave_request.status = 'pending' then 0 else 1 end,
    leave_request.created_at desc;
end;
$$;

create or replace function public.branch_admin_create_employee_leave_request(
  p_session_token uuid,
  p_employee_code text,
  p_start_date date,
  p_end_date date,
  p_credit_days numeric,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_employee_id uuid;
  v_earned numeric := 0;
  v_manual numeric := 0;
  v_used numeric := 0;
  v_pending numeric := 0;
  v_request_id uuid;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'A valid leave date range is required';
  end if;
  if p_credit_days is null or p_credit_days <= 0 then
    raise exception 'Requested leave credits must be greater than zero';
  end if;
  if p_credit_days <> trunc(p_credit_days)
    or p_end_date - p_start_date + 1 <> p_credit_days then
    raise exception 'Leave credits must be whole days with one leave date for each credit day';
  end if;
  if nullif(trim(p_reason), '') is null then
    raise exception 'A reason is required for the leave request';
  end if;

  select employee.id into v_employee_id
  from public.employee as employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active'
    and employee.employment_classification = 'Regular'
  for update;

  if not found then
    raise exception 'The employee is not an active Regular employee in this branch';
  end if;

  select count(*)::numeric * 1.25 into v_earned
  from (
    select date_trunc('month', attendance.attendance_date)::date as attendance_month
    from public.employee_attendance as attendance
    where attendance.employee_id = v_employee_id
      and attendance.status in ('present', 'present_late')
    group by date_trunc('month', attendance.attendance_date)::date
    having count(distinct attendance.attendance_date) >=
      case when extract(month from min(attendance.attendance_date)) = 2
        then 24 else 26 end
  ) as qualifying_months;

  select coalesce(sum(adjustment.credit_days), 0)
  into v_manual
  from public.branch_employee_leave_credit_adjustment as adjustment
  where adjustment.branch_id = v_branch_id
    and adjustment.employee_code = trim(p_employee_code);

  select
    coalesce(sum(leave_request.credit_days) filter (where leave_request.status = 'approved'), 0),
    coalesce(sum(leave_request.credit_days) filter (where leave_request.status = 'pending'), 0)
  into v_used, v_pending
  from public.branch_employee_leave_request as leave_request
  where leave_request.branch_id = v_branch_id
    and leave_request.employee_code = trim(p_employee_code);

  if p_credit_days > v_earned + v_manual - v_used - v_pending then
    raise exception 'Requested credits exceed the employee available balance of % days',
      greatest(v_earned + v_manual - v_used - v_pending, 0);
  end if;

  insert into public.branch_employee_leave_request (
    branch_id,
    employee_code,
    start_date,
    end_date,
    credit_days,
    reason,
    requested_by_branch_admin_id
  )
  values (
    v_branch_id,
    trim(p_employee_code),
    p_start_date,
    p_end_date,
    p_credit_days,
    trim(p_reason),
    v_admin_id
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

create or replace function public.branch_admin_update_employee_leave_request_status(
  p_session_token uuid,
  p_request_id uuid,
  p_status text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_employee_id uuid;
  v_employee_code text;
  v_start_date date;
  v_end_date date;
  v_credit_days numeric;
  v_daily_rate numeric;
  v_day_offset integer;
  v_saved_count bigint;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_status is null or p_status not in ('approved', 'rejected') then
    raise exception 'Request status must be approved or rejected';
  end if;

  select leave_request.employee_code, leave_request.start_date,
    leave_request.end_date, leave_request.credit_days
  into v_employee_code, v_start_date, v_end_date, v_credit_days
  from public.branch_employee_leave_request as leave_request
  where leave_request.id = p_request_id
    and leave_request.branch_id = v_branch_id
    and leave_request.status = 'pending'
  for update;

  if not found then
    raise exception 'Pending leave request was not found in this branch';
  end if;

  if p_status = 'approved' then
    if v_credit_days <> trunc(v_credit_days)
      or v_end_date - v_start_date + 1 <> v_credit_days then
      raise exception 'Leave credits must be whole days with one leave date for each credit day';
    end if;

    select employee.id, employee.daily_rate
    into v_employee_id, v_daily_rate
    from public.employee as employee
    where employee.branch_id = v_branch_id
      and employee.employee_code = v_employee_code
      and employee.employment_status = 'active'
      and employee.employment_classification = 'Regular'
    for update;

    if not found then
      raise exception 'The employee is not an active Regular employee in this branch';
    end if;

    if exists (
      select 1
      from public.branch_employee_leave_request as other_request
      where other_request.branch_id = v_branch_id
        and other_request.employee_code = v_employee_code
        and other_request.id <> p_request_id
        and other_request.status = 'approved'
        and other_request.start_date <= v_end_date
        and other_request.end_date >= v_start_date
    ) then
      raise exception 'These leave dates overlap another approved leave request';
    end if;

    if exists (
      select 1
      from public.employee_attendance as attendance
      where attendance.employee_id = v_employee_id
        and attendance.attendance_date between v_start_date and v_end_date
        and attendance.status not in ('absent', 'not_marked', 'vl_with_pay')
    ) then
      raise exception 'One or more leave dates already have a different attendance status';
    end if;

    for v_day_offset in 0..(v_end_date - v_start_date)
    loop
      insert into public.employee_attendance as current_attendance (
        employee_id,
        attendance_date,
        status,
        late_minutes,
        daily_rate_snapshot,
        submitted_by,
        updated_at
      )
      values (
        v_employee_id,
        v_start_date + v_day_offset,
        'vl_with_pay',
        0,
        v_daily_rate,
        v_admin_id,
        now()
      )
      on conflict (employee_id, attendance_date) do update
      set status = excluded.status,
        late_minutes = 0,
        daily_rate_snapshot = excluded.daily_rate_snapshot,
        submitted_by = excluded.submitted_by,
        updated_at = now()
      where current_attendance.status in ('absent', 'not_marked', 'vl_with_pay');

      get diagnostics v_saved_count = row_count;
      if v_saved_count <> 1 then
        raise exception 'Could not record Leave with Pay for %', v_start_date + v_day_offset;
      end if;
    end loop;
  end if;

  update public.branch_employee_leave_request as leave_request
  set status = p_status,
    updated_at = now()
  where leave_request.id = p_request_id
    and leave_request.branch_id = v_branch_id
    and leave_request.status = 'pending';

  return true;
end;
$$;

drop function if exists public.branch_admin_list_employees(uuid);

create function public.branch_admin_list_employees(p_session_token uuid)
returns table (
  employee_code text,
  name text,
  employee_position text,
  daily_rate numeric,
  today_status text,
  address text,
  gender text,
  birthday date,
  tin_number text,
  sss_number text,
  pagibig_number text,
  philhealth_number text,
  employment_classification text,
  hire_date date,
  probationary_start_date date,
  regular_start_date date
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select employee.employee_code, employee.name, employee.position, employee.daily_rate,
    coalesce(attendance.status, 'not_marked'), employee.address, employee.gender,
    employee.birthday, employee.tin_number, employee.sss_number, employee.pagibig_number,
    employee.philhealth_number, employee.employment_classification, employee.hire_date,
    employee.probationary_start_date, employee.regular_start_date
  from public.employee as employee
  left join public.employee_attendance as attendance
    on attendance.employee_id = employee.id
    and attendance.attendance_date = current_date
  where employee.branch_id = v_branch_id
    and employee.employment_status = 'active'
  order by employee.name;
end;
$$;

drop function if exists public.branch_admin_update_employee_profile(uuid, text, text, text, date, text, text, text, text);
drop function if exists public.branch_admin_update_employee_profile(uuid, text, text, text, date, date, text, text, text, text);
drop function if exists public.branch_admin_update_employee_profile(uuid, text, text, text, date, date, text, text, text, text, text);
drop function if exists public.branch_admin_update_employee_profile(uuid, text, text, text, date, date, date, date, text, text, text, text, text);

create function public.branch_admin_update_employee_profile(
  p_session_token uuid,
  p_employee_code text,
  p_address text,
  p_gender text,
  p_birthday date,
  p_hire_date date,
  p_probationary_start_date date,
  p_regular_start_date date,
  p_tin_number text,
  p_sss_number text,
  p_pagibig_number text,
  p_philhealth_number text,
  p_employment_classification text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if nullif(trim(p_employee_code), '') is null
    or p_employment_classification is null
    or p_employment_classification not in ('Regular', 'Probationary', 'Trainee', 'OnCall')
    or (p_birthday is not null and p_birthday > current_date)
    or (p_hire_date is not null and p_hire_date > current_date)
    or (p_probationary_start_date is not null and p_probationary_start_date > current_date)
    or (p_regular_start_date is not null and p_regular_start_date > current_date)
    or (p_hire_date is not null and p_probationary_start_date is not null
      and p_probationary_start_date < p_hire_date)
    or (coalesce(p_probationary_start_date, p_hire_date) is not null
      and p_regular_start_date is not null
      and p_regular_start_date < coalesce(p_probationary_start_date, p_hire_date)) then
    raise exception 'Enter valid employee profile and employment stage dates in chronological order';
  end if;
  if p_gender is not null and p_gender not in ('Male', 'Female', 'Other', 'Prefer not to say') then
    raise exception 'Select a valid gender option';
  end if;

  update public.employee
  set address = nullif(trim(p_address), ''),
    gender = p_gender,
    birthday = p_birthday,
    hire_date = p_hire_date,
    probationary_start_date = p_probationary_start_date,
    regular_start_date = p_regular_start_date,
    tin_number = nullif(trim(p_tin_number), ''),
    sss_number = nullif(trim(p_sss_number), ''),
    pagibig_number = nullif(trim(p_pagibig_number), ''),
    philhealth_number = nullif(trim(p_philhealth_number), ''),
    employment_classification = p_employment_classification,
    updated_at = now()
  where branch_id = v_branch_id
    and employee_code = trim(p_employee_code)
    and employment_status = 'active';

  if not found then
    raise exception 'Employee was not found in this branch';
  end if;

  return true;
end;
$$;

revoke all on function public.branch_admin_list_employee_leave_credits(uuid) from public;
revoke all on function public.branch_admin_list_employee_leave_requests(uuid) from public;
revoke all on function public.branch_admin_create_employee_leave_request(uuid, text, date, date, numeric, text) from public;
revoke all on function public.branch_admin_update_employee_leave_request_status(uuid, uuid, text) from public;
revoke all on function public.branch_admin_list_employees(uuid) from public;
revoke all on function public.branch_admin_update_employee_profile(uuid, text, text, text, date, date, date, date, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.branch_admin_list_employee_leave_credits(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_employee_leave_requests(uuid) to anon, authenticated;
grant execute on function public.branch_admin_create_employee_leave_request(uuid, text, date, date, numeric, text) to anon, authenticated;
grant execute on function public.branch_admin_update_employee_leave_request_status(uuid, uuid, text) to anon, authenticated;
grant execute on function public.branch_admin_list_employees(uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: branch_employee_other_deductions.sql =====
begin;

-- Run after tafi_complete_schema.sql and branch_employee_contributions.sql.
create table if not exists public.branch_employee_other_deduction (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  description text not null check (
    nullif(trim(description), '') is not null and length(trim(description)) <= 200
  ),
  amount numeric(12, 2) not null check (amount > 0),
  created_by_branch_admin_id uuid not null,
  created_at timestamptz not null default now(),
  constraint branch_employee_other_deduction_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  constraint branch_employee_other_deduction_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code) on update cascade on delete restrict,
  constraint branch_employee_other_deduction_admin_fk
    foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create index if not exists branch_employee_other_deduction_period_idx
  on public.branch_employee_other_deduction (branch_id, period_start, employee_code);

alter table public.branch_weekly_payroll_snapshot_item
  add column if not exists other_deduction numeric(12, 2) not null default 0
  check (other_deduction >= 0);

alter table public.branch_employee_other_deduction enable row level security;
revoke all on table public.branch_employee_other_deduction from public, anon, authenticated;

create or replace function public.branch_admin_list_other_deductions(
  p_session_token uuid,
  p_period_start date,
  p_period_end date,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
  period_start date,
  period_end date,
  description text,
  amount numeric,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Other deduction page offset and limit are invalid';
  end if;
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid period range is required';
  end if;

  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select deduction.id,
    deduction.employee_code,
    employee.name,
    deduction.period_start,
    deduction.period_end,
    deduction.description,
    deduction.amount,
    deduction.created_at
  from public.branch_employee_other_deduction as deduction
  join public.employee as employee
    on employee.branch_id = deduction.branch_id
    and employee.employee_code = deduction.employee_code
  where deduction.branch_id = v_branch_id
    and deduction.period_start between p_period_start and p_period_end
  order by deduction.period_start desc, employee.name, deduction.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.branch_admin_create_other_deduction(
  p_session_token uuid,
  p_employee_code text,
  p_period_start date,
  p_period_end date,
  p_description text,
  p_amount numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_deduction_id uuid;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(trim(p_employee_code), '') is null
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

  if not exists (
    select 1
    from public.employee as employee
    where employee.branch_id = v_branch_id
      and employee.employee_code = trim(p_employee_code)
      and employee.employment_status = 'active'
  ) then
    raise exception 'Employee was not found in this branch';
  end if;

  insert into public.branch_employee_other_deduction (
    branch_id,
    employee_code,
    period_start,
    period_end,
    description,
    amount,
    created_by_branch_admin_id
  )
  values (
    v_branch_id,
    trim(p_employee_code),
    p_period_start,
    p_period_end,
    trim(p_description),
    p_amount,
    v_admin_id
  )
  returning id into v_deduction_id;

  return v_deduction_id;
end;
$$;

create or replace function public.branch_admin_save_weekly_payroll_snapshot(
  p_session_token uuid,
  p_period_start date,
  p_period_end date
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_period_start is null or p_period_end is null
    or p_period_end < p_period_start
    or p_period_end > p_period_start + 6 then
    raise exception 'A valid payroll week of seven days or fewer is required';
  end if;
  if not exists (
    select 1
    from public.employee_attendance as attendance
    join public.employee as employee on employee.id = attendance.employee_id
    where employee.branch_id = v_branch_id
      and attendance.attendance_date between p_period_start and p_period_end
      and attendance.status <> 'not_marked'
  ) then
    raise exception 'Save at least one marked attendance record before saving weekly payroll';
  end if;

  insert into public.branch_weekly_payroll_snapshot (
    branch_id, period_start, period_end, created_by_branch_admin_id
  )
  values (v_branch_id, p_period_start, p_period_end, v_admin_id);

  insert into public.branch_weekly_payroll_snapshot_item (
    branch_id, period_start, employee_code, employee_name, employee_position,
    present_days, late_days, absent_days, weekly_gross, sss, philhealth,
    pagibig, cash_advance_deduction, hdmf_loan_deduction,
    undertime_deduction, other_deduction, holiday_regular_pay, overtime_pay,
    special_nonworking_holiday_pay, net_pay
  )
  select
    v_branch_id,
    p_period_start,
    employee.employee_code,
    employee.name,
    employee.position,
    sum(case
      when attendance.status in ('present', 'present_late') then 1
      when attendance.status = 'half_day' then 0.5
      else 0
    end),
    count(*) filter (where attendance.status = 'present_late')::integer,
    count(*) filter (where attendance.status = 'absent')::integer,
    round(sum(case
      when attendance.status in ('present', 'present_late') then attendance.daily_rate_snapshot
      when attendance.status = 'half_day' then attendance.daily_rate_snapshot / 2
      else 0
    end), 2),
    coalesce(contribution.sss, 0),
    coalesce(contribution.philhealth, 0),
    coalesce(contribution.pagibig, 0),
    coalesce(cash_advance.weekly_deduction, 0),
    coalesce(hdmf_payment.amount, 0),
    coalesce(undertime.amount, 0) + round(sum(case
      when attendance.status = 'present_late'
        then attendance.daily_rate_snapshot / 8 / 60 * attendance.late_minutes
      else 0
    end), 2),
    coalesce(other_deductions.amount, 0),
    coalesce(additions.holiday_regular_pay, 0),
    coalesce(additions.overtime_pay, 0),
    coalesce(additions.special_nonworking_holiday_pay, 0),
    round(
      sum(case
        when attendance.status in ('present', 'present_late') then attendance.daily_rate_snapshot
        when attendance.status = 'half_day' then attendance.daily_rate_snapshot / 2
        else 0
      end)
      + coalesce(additions.holiday_regular_pay, 0)
      + coalesce(additions.overtime_pay, 0)
      + coalesce(additions.special_nonworking_holiday_pay, 0)
      - coalesce(contribution.sss, 0)
      - coalesce(contribution.philhealth, 0)
      - coalesce(contribution.pagibig, 0)
      - coalesce(cash_advance.weekly_deduction, 0)
      - coalesce(hdmf_payment.amount, 0)
      - coalesce(undertime.amount, 0)
      - round(sum(case
        when attendance.status = 'present_late'
          then attendance.daily_rate_snapshot / 8 / 60 * attendance.late_minutes
        else 0
      end), 2)
      - coalesce(other_deductions.amount, 0),
      2
    )
  from public.employee_attendance as attendance
  join public.employee as employee on employee.id = attendance.employee_id
  left join public.branch_employee_contribution as contribution
    on contribution.branch_id = v_branch_id
    and contribution.employee_code = employee.employee_code
  left join lateral (
    select sum(payment.amount) as weekly_deduction
    from public.branch_employee_cash_advance_payment as payment
    where payment.branch_id = v_branch_id
      and payment.employee_code = employee.employee_code
      and payment.period_start = p_period_start
      and payment.period_end = p_period_end
  ) as cash_advance on true
  left join lateral (
    select sum(payment.amount) as amount
    from public.branch_employee_hdmf_payment as payment
    where payment.branch_id = v_branch_id
      and payment.employee_code = employee.employee_code
      and payment.period_start = p_period_start
      and payment.period_end = p_period_end
  ) as hdmf_payment on true
  left join lateral (
    select sum(deduction.amount) as amount
    from public.branch_employee_undertime_deduction as deduction
    where deduction.branch_id = v_branch_id
      and deduction.employee_code = employee.employee_code
      and deduction.period_start >= p_period_start
      and deduction.period_end <= p_period_end
  ) as undertime on true
  left join lateral (
    select sum(deduction.amount) as amount
    from public.branch_employee_other_deduction as deduction
    where deduction.branch_id = v_branch_id
      and deduction.employee_code = employee.employee_code
      and deduction.period_start = p_period_start
      and deduction.period_end = p_period_end
  ) as other_deductions on true
  left join lateral (
    select
      sum(addition.amount) filter (where addition.addition_type = 'holiday_regular_pay') as holiday_regular_pay,
      sum(addition.amount) filter (where addition.addition_type = 'overtime_pay') as overtime_pay,
      sum(addition.amount) filter (where addition.addition_type = 'special_nonworking_holiday') as special_nonworking_holiday_pay
    from public.branch_employee_payroll_addition as addition
    where addition.branch_id = v_branch_id
      and addition.employee_code = employee.employee_code
      and addition.period_start = p_period_start
      and addition.period_end = p_period_end
  ) as additions on true
  where employee.branch_id = v_branch_id
    and attendance.attendance_date between p_period_start and p_period_end
  group by employee.employee_code, employee.name, employee.position,
    contribution.sss, contribution.philhealth, contribution.pagibig,
    cash_advance.weekly_deduction, hdmf_payment.amount, undertime.amount,
    other_deductions.amount, additions.holiday_regular_pay, additions.overtime_pay,
    additions.special_nonworking_holiday_pay;

  return true;
end;
$$;

create or replace function public.branch_admin_list_weekly_payroll_snapshots(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  period_start date,
  period_end date,
  created_at timestamptz,
  employees jsonb,
  total_gross numeric,
  total_deductions numeric,
  net_total numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Payroll history page offset and limit are invalid';
  end if;

  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select
    snapshot.period_start,
    snapshot.period_end,
    snapshot.created_at,
    coalesce(jsonb_agg(jsonb_build_object(
      'employee_code', item.employee_code,
      'employee_name', item.employee_name,
      'employee_position', item.employee_position,
      'present_days', item.present_days,
      'late_days', item.late_days,
      'absent_days', item.absent_days,
      'weekly_gross', item.weekly_gross,
      'sss', item.sss,
      'philhealth', item.philhealth,
      'pagibig', item.pagibig,
      'cash_advance_deduction', item.cash_advance_deduction,
      'hdmf_loan_deduction', item.hdmf_loan_deduction,
      'undertime_deduction', item.undertime_deduction,
      'other_deduction', item.other_deduction,
      'holiday_regular_pay', item.holiday_regular_pay,
      'overtime_pay', item.overtime_pay,
      'special_nonworking_holiday_pay', item.special_nonworking_holiday_pay,
      'net_pay', item.net_pay
    ) order by item.employee_name), '[]'::jsonb),
    coalesce(sum(
      item.weekly_gross + item.holiday_regular_pay + item.overtime_pay
      + item.special_nonworking_holiday_pay
    ), 0),
    coalesce(sum(
      item.sss + item.philhealth + item.pagibig + item.cash_advance_deduction
      + item.hdmf_loan_deduction + item.undertime_deduction + item.other_deduction
    ), 0),
    coalesce(sum(item.net_pay), 0)
  from public.branch_weekly_payroll_snapshot as snapshot
  left join public.branch_weekly_payroll_snapshot_item as item
    on item.branch_id = snapshot.branch_id
    and item.period_start = snapshot.period_start
  where snapshot.branch_id = v_branch_id
  group by snapshot.branch_id, snapshot.period_start, snapshot.period_end, snapshot.created_at
  order by snapshot.period_start desc
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.branch_admin_list_other_deductions(uuid, date, date, integer, integer) from public;
revoke all on function public.branch_admin_create_other_deduction(uuid, text, date, date, text, numeric) from public;
revoke all on function public.branch_admin_save_weekly_payroll_snapshot(uuid, date, date) from public;
revoke all on function public.branch_admin_list_weekly_payroll_snapshots(uuid, integer, integer) from public;
grant execute on function public.branch_admin_list_other_deductions(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.branch_admin_create_other_deduction(uuid, text, date, date, text, numeric) to anon, authenticated;
grant execute on function public.branch_admin_save_weekly_payroll_snapshot(uuid, date, date) to anon, authenticated;
grant execute on function public.branch_admin_list_weekly_payroll_snapshots(uuid, integer, integer) to anon, authenticated;

comment on table public.branch_employee_other_deduction is
  'Branch-admin entered employee deductions assigned to a payroll week and included in payroll totals.';

commit;
-- ===== SOURCE MIGRATION: branch_employee_overtime_hours.sql =====
begin;

-- Run after tafi_complete_schema.sql and branch_employee_contributions.sql.
create table if not exists public.branch_employee_overtime_hours (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  overtime_date date not null,
  hours numeric(5, 2) not null check (hours >= 0 and hours <= 24),
  created_by_branch_admin_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, employee_code, overtime_date),
  constraint branch_employee_overtime_hours_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code) on update cascade on delete restrict,
  constraint branch_employee_overtime_hours_admin_fk
    foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create index if not exists branch_employee_overtime_hours_date_idx
  on public.branch_employee_overtime_hours (branch_id, overtime_date, employee_code);

alter table public.branch_employee_overtime_hours enable row level security;
revoke all on table public.branch_employee_overtime_hours from public, anon, authenticated;

create or replace function public.branch_admin_list_overtime_hours(
  p_session_token uuid,
  p_period_start date,
  p_period_end date
)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
  overtime_date date,
  hours numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid overtime date range is required';
  end if;

  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select overtime.id, overtime.employee_code, employee.name,
    overtime.overtime_date, overtime.hours
  from public.branch_employee_overtime_hours as overtime
  join public.employee as employee
    on employee.branch_id = overtime.branch_id
    and employee.employee_code = overtime.employee_code
  where overtime.branch_id = v_branch_id
    and overtime.overtime_date between p_period_start and p_period_end
  order by overtime.overtime_date desc, employee.name;
end;
$$;

create or replace function public.branch_admin_save_overtime_hours(
  p_session_token uuid,
  p_employee_code text,
  p_period_start date,
  p_period_end date,
  p_daily_hours jsonb
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_daily_rate numeric;
  v_overtime_pay numeric;
  v_day jsonb;
  v_date date;
  v_hours numeric;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if nullif(trim(p_employee_code), '') is null
    or p_period_start is null or p_period_end is null
    or p_period_end < p_period_start or p_period_end > p_period_start + 6
    or jsonb_typeof(p_daily_hours) is distinct from 'array'
    or jsonb_array_length(p_daily_hours) < 1
    or jsonb_array_length(p_daily_hours) > 7 then
    raise exception 'Choose an employee and valid payroll week, and provide daily overtime hours';
  end if;

  select employee.daily_rate into v_daily_rate
  from public.employee as employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active'
  for update;

  if not found then
    raise exception 'Active employee was not found in this branch';
  end if;

  for v_day in select value from jsonb_array_elements(p_daily_hours)
  loop
    if coalesce(v_day->>'date', '') !~ '^\d{4}-\d{2}-\d{2}$'
      or coalesce(v_day->>'hours', '') !~ '^\d+(\.\d{1,2})?$' then
      raise exception 'Each overtime day requires a valid date and non-negative hours';
    end if;
    v_date := (v_day->>'date')::date;
    v_hours := (v_day->>'hours')::numeric;
    if v_date < p_period_start or v_date > p_period_end or v_hours > 24 then
      raise exception 'Overtime dates must be in the selected week and hours cannot exceed 24 per day';
    end if;

    insert into public.branch_employee_overtime_hours (
      branch_id, employee_code, overtime_date, hours, created_by_branch_admin_id, updated_at
    )
    values (
      v_branch_id, trim(p_employee_code), v_date, v_hours, v_admin_id, now()
    )
    on conflict (branch_id, employee_code, overtime_date) do update
    set hours = excluded.hours,
      created_by_branch_admin_id = excluded.created_by_branch_admin_id,
      created_by_tafi_admin_id = null,
      updated_at = now();
  end loop;

  select round(v_daily_rate / 8 * coalesce(sum(overtime.hours), 0), 2)
  into v_overtime_pay
  from public.branch_employee_overtime_hours as overtime
  where overtime.branch_id = v_branch_id
    and overtime.employee_code = trim(p_employee_code)
    and overtime.overtime_date between p_period_start and p_period_end;

  insert into public.branch_employee_payroll_addition (
    branch_id, employee_code, period_start, period_end, addition_type,
    amount, created_by_branch_admin_id
  )
  values (
    v_branch_id, trim(p_employee_code), p_period_start, p_period_end,
    'overtime_pay', v_overtime_pay, v_admin_id
  )
  on conflict (branch_id, employee_code, period_start, addition_type) do update
  set period_end = excluded.period_end,
    amount = excluded.amount,
    created_by_branch_admin_id = excluded.created_by_branch_admin_id,
    created_by_tafi_admin_id = null,
    updated_at = now();

  return v_overtime_pay;
end;
$$;

create or replace function public.branch_admin_delete_overtime_hours(
  p_session_token uuid,
  p_employee_code text,
  p_period_start date,
  p_period_end date
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_daily_rate numeric;
  v_overtime_pay numeric;
  v_deleted_count integer;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if nullif(trim(p_employee_code), '') is null
    or p_period_start is null or p_period_end is null
    or p_period_end < p_period_start or p_period_end > p_period_start + 6 then
    raise exception 'Choose an employee and valid payroll week';
  end if;

  select employee.daily_rate into v_daily_rate
  from public.employee as employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
  for update;

  if not found then
    raise exception 'Employee was not found in this branch';
  end if;

  perform 1
  from public.branch_employee_payroll_addition as addition
  where addition.branch_id = v_branch_id
    and addition.employee_code = trim(p_employee_code)
    and addition.period_start = p_period_start
    and addition.addition_type = 'overtime_pay'
  for update;

  delete from public.branch_employee_overtime_hours as overtime
  where overtime.branch_id = v_branch_id
    and overtime.employee_code = trim(p_employee_code)
    and overtime.overtime_date between p_period_start and p_period_end;
  get diagnostics v_deleted_count = row_count;

  if v_deleted_count = 0 then
    raise exception 'No overtime hours were found for this employee and payroll week';
  end if;

  select round(v_daily_rate / 8 * coalesce(sum(overtime.hours), 0), 2)
  into v_overtime_pay
  from public.branch_employee_overtime_hours as overtime
  where overtime.branch_id = v_branch_id
    and overtime.employee_code = trim(p_employee_code)
    and overtime.overtime_date between p_period_start and p_period_end;

  insert into public.branch_employee_payroll_addition (
    branch_id, employee_code, period_start, period_end, addition_type,
    amount, created_by_branch_admin_id
  )
  values (
    v_branch_id, trim(p_employee_code), p_period_start, p_period_end,
    'overtime_pay', v_overtime_pay, v_admin_id
  )
  on conflict (branch_id, employee_code, period_start, addition_type) do update
  set period_end = excluded.period_end,
    amount = excluded.amount,
    created_by_branch_admin_id = excluded.created_by_branch_admin_id,
    created_by_tafi_admin_id = null,
    updated_at = now();

  return v_overtime_pay;
end;
$$;

revoke all on function public.branch_admin_list_overtime_hours(uuid, date, date) from public;
revoke all on function public.branch_admin_save_overtime_hours(uuid, text, date, date, jsonb) from public;
revoke all on function public.branch_admin_delete_overtime_hours(uuid, text, date, date) from public;
grant execute on function public.branch_admin_list_overtime_hours(uuid, date, date) to anon, authenticated;
grant execute on function public.branch_admin_save_overtime_hours(uuid, text, date, date, jsonb) to anon, authenticated;
grant execute on function public.branch_admin_delete_overtime_hours(uuid, text, date, date) to anon, authenticated;

comment on table public.branch_employee_overtime_hours is
  'Daily overtime hours by employee. Weekly overtime pay is daily rate divided by eight multiplied by total hours.';

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: branch_transactions.sql =====
-- Run after branch_management.sql.
begin;

create table if not exists public.gcash_transaction (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null,
  gcash_time text,
  reference_no text,
  sales_invoice text,
  amount numeric(14, 2) not null,
  reference text,
  created_at timestamptz not null default now()
);

create index if not exists gcash_transaction_branch_date_idx
  on public.gcash_transaction (branch_id, "date" desc, created_at desc);

alter table public.gcash_transaction enable row level security;
revoke all on table public.gcash_transaction from public, anon, authenticated;

create table if not exists public.food_panda_transaction (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null,
  food_panda text,
  reference_no text,
  sales_invoice_order_slip_no text,
  invoice text,
  amount numeric(14, 2) not null,
  reference text,
  created_at timestamptz not null default now()
);

create index if not exists food_panda_transaction_branch_date_idx
  on public.food_panda_transaction (branch_id, "date" desc, created_at desc);

alter table public.food_panda_transaction enable row level security;
revoke all on table public.food_panda_transaction from public, anon, authenticated;

create or replace function public.branch_admin_create_gcash_transaction(
  p_session_token uuid,
  p_date date,
  p_gcash_time text,
  p_reference_no text,
  p_sales_invoice text,
  p_amount numeric,
  p_reference text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_transaction_id uuid;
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
  if p_date is null or p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a transaction date and an amount of zero or greater with up to two decimal places';
  end if;

  insert into public.gcash_transaction (
    branch_id, "date", gcash_time, reference_no, sales_invoice, amount, reference
  )
  values (
    v_branch_id, p_date, p_gcash_time, p_reference_no, p_sales_invoice, p_amount, p_reference
  )
  returning id into v_transaction_id;
  return v_transaction_id;
end;
$$;

create or replace function public.branch_admin_list_gcash_transactions(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.gcash_transaction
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
    raise exception 'Invalid GCash transaction page range';
  end if;

  return query
  select transaction_entry.*
  from public.gcash_transaction as transaction_entry
  where transaction_entry.branch_id = v_branch_id
  order by transaction_entry."date" desc, transaction_entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.branch_admin_create_food_panda_transaction(
  p_session_token uuid,
  p_date date,
  p_food_panda text,
  p_reference_no text,
  p_sales_invoice_order_slip_no text,
  p_invoice text,
  p_amount numeric,
  p_reference text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_transaction_id uuid;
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
  if p_date is null or p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a transaction date and an amount of zero or greater with up to two decimal places';
  end if;

  insert into public.food_panda_transaction (
    branch_id, "date", food_panda, reference_no, sales_invoice_order_slip_no, invoice, amount, reference
  )
  values (
    v_branch_id,
    p_date,
    p_food_panda,
    p_reference_no,
    p_sales_invoice_order_slip_no,
    p_invoice,
    p_amount,
    p_reference
  )
  returning id into v_transaction_id;
  return v_transaction_id;
end;
$$;

create or replace function public.branch_admin_list_food_panda_transactions(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.food_panda_transaction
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
    raise exception 'Invalid Food Panda transaction page range';
  end if;

  return query
  select transaction_entry.*
  from public.food_panda_transaction as transaction_entry
  where transaction_entry.branch_id = v_branch_id
  order by transaction_entry."date" desc, transaction_entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.branch_admin_update_gcash_transaction(
  p_session_token uuid,
  p_transaction_id uuid,
  p_date date,
  p_gcash_time text,
  p_reference_no text,
  p_sales_invoice text,
  p_amount numeric,
  p_reference text
)
returns boolean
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
  if p_transaction_id is null or p_date is null then
    raise exception 'Select a GCash transaction and enter a transaction date';
  end if;
  if p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter an amount of zero or greater with up to two decimal places';
  end if;

  update public.gcash_transaction as transaction_entry
  set "date" = p_date,
      gcash_time = nullif(btrim(p_gcash_time), ''),
      reference_no = nullif(btrim(p_reference_no), ''),
      sales_invoice = nullif(btrim(p_sales_invoice), ''),
      amount = p_amount,
      reference = nullif(btrim(p_reference), '')
  where transaction_entry.id = p_transaction_id
    and transaction_entry.branch_id = v_branch_id;

  if not found then
    raise exception 'GCash transaction was not found in your branch';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_update_food_panda_transaction(
  p_session_token uuid,
  p_transaction_id uuid,
  p_date date,
  p_food_panda text,
  p_reference_no text,
  p_sales_invoice_order_slip_no text,
  p_invoice text,
  p_amount numeric,
  p_reference text
)
returns boolean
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
  if p_transaction_id is null or p_date is null then
    raise exception 'Select a Food Panda transaction and enter a transaction date';
  end if;
  if p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter an amount of zero or greater with up to two decimal places';
  end if;

  update public.food_panda_transaction as transaction_entry
  set "date" = p_date,
      food_panda = nullif(btrim(p_food_panda), ''),
      reference_no = nullif(btrim(p_reference_no), ''),
      sales_invoice_order_slip_no = nullif(btrim(p_sales_invoice_order_slip_no), ''),
      invoice = nullif(btrim(p_invoice), ''),
      amount = p_amount,
      reference = nullif(btrim(p_reference), '')
  where transaction_entry.id = p_transaction_id
    and transaction_entry.branch_id = v_branch_id;

  if not found then
    raise exception 'Food Panda transaction was not found in your branch';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_delete_gcash_transaction(
  p_session_token uuid,
  p_transaction_id uuid
)
returns boolean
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
  if p_transaction_id is null then
    raise exception 'Select a GCash transaction to delete';
  end if;

  delete from public.gcash_transaction as transaction_entry
  where transaction_entry.id = p_transaction_id
    and transaction_entry.branch_id = v_branch_id;

  if not found then
    raise exception 'GCash transaction was not found in your branch';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_delete_food_panda_transaction(
  p_session_token uuid,
  p_transaction_id uuid
)
returns boolean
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
  if p_transaction_id is null then
    raise exception 'Select a Food Panda transaction to delete';
  end if;

  delete from public.food_panda_transaction as transaction_entry
  where transaction_entry.id = p_transaction_id
    and transaction_entry.branch_id = v_branch_id;

  if not found then
    raise exception 'Food Panda transaction was not found in your branch';
  end if;

  return true;
end;
$$;

revoke all on function public.branch_admin_create_gcash_transaction(
  uuid, date, text, text, text, numeric, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_list_gcash_transactions(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.branch_admin_create_food_panda_transaction(
  uuid, date, text, text, text, text, numeric, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_list_food_panda_transactions(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.branch_admin_update_gcash_transaction(
  uuid, uuid, date, text, text, text, numeric, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_update_food_panda_transaction(
  uuid, uuid, date, text, text, text, text, numeric, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_delete_gcash_transaction(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.branch_admin_delete_food_panda_transaction(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.branch_admin_create_gcash_transaction(
  uuid, date, text, text, text, numeric, text
) to anon, authenticated;
grant execute on function public.branch_admin_list_gcash_transactions(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.branch_admin_create_food_panda_transaction(
  uuid, date, text, text, text, text, numeric, text
) to anon, authenticated;
grant execute on function public.branch_admin_list_food_panda_transactions(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.branch_admin_update_gcash_transaction(
  uuid, uuid, date, text, text, text, numeric, text
) to anon, authenticated;
grant execute on function public.branch_admin_update_food_panda_transaction(
  uuid, uuid, date, text, text, text, text, numeric, text
) to anon, authenticated;
grant execute on function public.branch_admin_delete_gcash_transaction(uuid, uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_delete_food_panda_transaction(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
