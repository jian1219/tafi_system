begin;

-- Run after all employee account, photo, attendance, leave, cash advance,
-- payroll, report, overtime, holiday, and employee document migrations.
-- These functions are read-only and always derive employee identity from the
-- validated employee-app session.

do $$
declare
  v_missing_tables text[] := array[]::text[];
  v_table_name text;
  v_required_tables text[] := array[
    'public.employee_app_session',
    'public.employee_account',
    'public.employee',
    'public.branch',
    'public.employee_profile_photo',
    'public.employee_attendance',
    'public.branch_employee_contribution',
    'public.branch_employee_cash_advance_loan',
    'public.branch_employee_cash_advance_payment',
    'public.branch_employee_hdmf_loan',
    'public.branch_employee_hdmf_payment',
    'public.branch_employee_undertime_deduction',
    'public.branch_employee_payroll_addition',
    'public.branch_employee_other_deduction',
    'public.branch_employee_overtime_hours',
    'public.branch_employee_holiday_pay',
    'public.branch_employee_leave_request',
    'public.branch_employee_leave_credit_adjustment',
    'public.branch_employee_leave_request_attachment',
    'public.branch_weekly_payroll_snapshot',
    'public.branch_weekly_payroll_snapshot_item',
    'public.payroll_run',
    'public.payroll_item',
    'public.tafi_employee_document_record'
  ];
begin
  foreach v_table_name in array v_required_tables
  loop
    if to_regclass(v_table_name) is null then
      v_missing_tables := array_append(v_missing_tables, v_table_name);
    end if;
  end loop;

  if cardinality(v_missing_tables) > 0 then
    raise exception
      'Employee app data access migration is missing prerequisite tables: %',
      array_to_string(v_missing_tables, ', ');
  end if;
end;
$$;

create or replace function public.employee_app_current_employee_id(
  p_session_token uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  select employee.id
  into v_employee_id
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';

  if not found then
    raise exception 'Invalid or expired employee session'
      using errcode = '28000';
  end if;

  return v_employee_id;
end;
$$;

revoke all on function public.employee_app_current_employee_id(uuid)
  from public, anon, authenticated;

create or replace function public.employee_app_get_employee_info(
  p_session_token uuid
)
returns table (
  account_id uuid,
  employee_id uuid,
  account_email text,
  employee_code text,
  employee_name text,
  employee_position text,
  employee_email text,
  phone text,
  address text,
  place_of_birth text,
  gender text,
  civil_status text,
  birthday date,
  emergency_contact_name text,
  emergency_contact_number text,
  emergency_contact_relationship text,
  tin_number text,
  sss_number text,
  pagibig_number text,
  philhealth_number text,
  employment_classification text,
  daily_rate numeric,
  employment_status text,
  hire_date date,
  probationary_start_date date,
  regular_start_date date,
  branch_id uuid,
  branch_name text,
  branch_location text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  select account.id,
    employee.id,
    account.email,
    employee.employee_code,
    employee.name,
    employee.position,
    employee.email,
    employee.phone,
    employee.address,
    employee.place_of_birth,
    employee.gender,
    employee.civil_status,
    employee.birthday,
    employee.emergency_contact_name,
    employee.emergency_contact_number,
    employee.emergency_contact_relationship,
    employee.tin_number,
    employee.sss_number,
    employee.pagibig_number,
    employee.philhealth_number,
    employee.employment_classification,
    employee.daily_rate,
    employee.employment_status,
    employee.hire_date,
    employee.probationary_start_date,
    employee.regular_start_date,
    branch.id,
    branch.name,
    branch.location
  from public.employee as employee
  join public.employee_account as account
    on account.employee_id = employee.id
  join public.branch as branch
    on branch.id = employee.branch_id
  where employee.id = v_employee_id;
end;
$$;

create or replace function public.employee_app_get_profile_photo(
  p_session_token uuid
)
returns table (
  content_type text,
  photo_base64 text,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  select photo.content_type,
    replace(encode(photo.image_data, 'base64'), E'\n', ''),
    photo.updated_at
  from public.employee_profile_photo as photo
  where photo.employee_id = v_employee_id;
end;
$$;

create or replace function public.employee_app_list_attendance(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  attendance_date date,
  shift text,
  status text,
  late_minutes integer,
  daily_rate_snapshot numeric,
  late_deduction numeric,
  created_at timestamptz,
  updated_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Attendance page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Attendance date range is invalid';
  end if;

  return query
  select attendance.attendance_date,
    attendance.shift,
    attendance.status,
    attendance.late_minutes,
    attendance.daily_rate_snapshot,
    attendance.late_deduction,
    attendance.created_at,
    attendance.updated_at
  from public.employee_attendance as attendance
  where attendance.employee_id = v_employee_id
    and (p_start_date is null or attendance.attendance_date >= p_start_date)
    and (p_end_date is null or attendance.attendance_date <= p_end_date)
  order by attendance.attendance_date desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_get_leave_credit_summary(
  p_session_token uuid
)
returns table (
  employee_code text,
  employment_classification text,
  earned_credits numeric,
  manual_credits numeric,
  used_credits numeric,
  pending_credits numeric,
  balance numeric,
  available_balance numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  with selected_employee as (
    select employee.id,
      employee.branch_id,
      employee.employee_code,
      employee.employment_classification
    from public.employee as employee
    where employee.id = v_employee_id
  ),
  qualifying_months as (
    select date_trunc('month', attendance.attendance_date)::date as month_start
    from public.employee_attendance as attendance
    where attendance.employee_id = v_employee_id
      and attendance.status in ('present', 'present_late')
    group by date_trunc('month', attendance.attendance_date)::date
    having count(distinct attendance.attendance_date) >=
      case
        when extract(month from min(attendance.attendance_date)) = 2 then 24
        else 26
      end
  ),
  earned as (
    select count(*)::numeric * 1.25 as credit_days
    from qualifying_months
  ),
  manual as (
    select coalesce(sum(adjustment.credit_days), 0) as credit_days
    from public.branch_employee_leave_credit_adjustment as adjustment
    join selected_employee as employee
      on employee.branch_id = adjustment.branch_id
      and employee.employee_code = adjustment.employee_code
  ),
  requests as (
    select
      coalesce(sum(leave_request.credit_days)
        filter (where leave_request.status = 'approved'), 0) as used_days,
      coalesce(sum(leave_request.credit_days)
        filter (where leave_request.status = 'pending'), 0) as pending_days
    from public.branch_employee_leave_request as leave_request
    join selected_employee as employee
      on employee.branch_id = leave_request.branch_id
      and employee.employee_code = leave_request.employee_code
  )
  select employee.employee_code,
    employee.employment_classification,
    case when employee.employment_classification = 'Regular'
      then earned.credit_days else 0 end,
    case when employee.employment_classification = 'Regular'
      then manual.credit_days else 0 end,
    requests.used_days,
    requests.pending_days,
    greatest(
      case when employee.employment_classification = 'Regular'
        then earned.credit_days + manual.credit_days - requests.used_days
        else 0 end,
      0
    ),
    greatest(
      case when employee.employment_classification = 'Regular'
        then earned.credit_days + manual.credit_days
          - requests.used_days - requests.pending_days
        else 0 end,
      0
    )
  from selected_employee as employee
  cross join earned
  cross join manual
  cross join requests;
end;
$$;

create or replace function public.employee_app_list_documents(
  p_session_token uuid,
  p_document_type text default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  document_id uuid,
  document_type text,
  file_name text,
  content_type text,
  file_size_bytes integer,
  uploaded_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Document page offset or limit is invalid';
  end if;
  if p_document_type is not null and p_document_type not in (
    'incident_report',
    'investigation_report',
    'employee_contract',
    'employee_evaluation'
  ) then
    raise exception 'Document type is invalid';
  end if;

  return query
  select document.id,
    document.document_type,
    document.file_name,
    document.content_type,
    octet_length(document.file_data),
    document.uploaded_at
  from public.tafi_employee_document_record as document
  where document.employee_id = v_employee_id
    and (p_document_type is null or document.document_type = p_document_type)
  order by document.uploaded_at desc, document.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_get_document(
  p_session_token uuid,
  p_document_id uuid
)
returns table (
  file_name text,
  content_type text,
  file_base64 text,
  file_size_bytes integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  select document.file_name,
    document.content_type,
    replace(encode(document.file_data, 'base64'), E'\n', ''),
    octet_length(document.file_data)
  from public.tafi_employee_document_record as document
  where document.id = p_document_id
    and document.employee_id = v_employee_id;
end;
$$;

create or replace function public.employee_app_get_contributions(
  p_session_token uuid
)
returns table (
  employee_code text,
  sss numeric,
  philhealth numeric,
  pagibig numeric,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  select employee.employee_code,
    coalesce(contribution.sss, 0),
    coalesce(contribution.philhealth, 0),
    coalesce(contribution.pagibig, 0),
    contribution.updated_at
  from public.employee as employee
  left join public.branch_employee_contribution as contribution
    on contribution.branch_id = employee.branch_id
    and contribution.employee_code = employee.employee_code
  where employee.id = v_employee_id;
end;
$$;

create or replace function public.employee_app_list_cash_advance_loans(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  loan_id uuid,
  advance_date date,
  advance_amount numeric,
  amount_paid numeric,
  balance numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Cash advance page offset or limit is invalid';
  end if;

  return query
  select loan.id,
    loan.advance_date,
    loan.advance_amount,
    coalesce(payment_totals.amount_paid, 0),
    greatest(loan.advance_amount - coalesce(payment_totals.amount_paid, 0), 0),
    loan.created_at
  from public.branch_employee_cash_advance_loan as loan
  join public.employee as employee
    on employee.branch_id = loan.branch_id
    and employee.employee_code = loan.employee_code
  left join lateral (
    select sum(payment.amount) as amount_paid
    from public.branch_employee_cash_advance_payment as payment
    where payment.advance_id = loan.id
      and payment.branch_id = loan.branch_id
  ) as payment_totals on true
  where employee.id = v_employee_id
  order by loan.advance_date desc, loan.created_at desc, loan.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_cash_advance_payments(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  payment_id uuid,
  advance_id uuid,
  period_start date,
  period_end date,
  amount numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Cash advance payment page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Cash advance payment date range is invalid';
  end if;

  return query
  select payment.id,
    payment.advance_id,
    payment.period_start,
    payment.period_end,
    payment.amount,
    payment.created_at
  from public.branch_employee_cash_advance_payment as payment
  join public.employee as employee
    on employee.branch_id = payment.branch_id
    and employee.employee_code = payment.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or payment.period_end >= p_start_date)
    and (p_end_date is null or payment.period_start <= p_end_date)
  order by payment.period_start desc, payment.created_at desc, payment.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_hdmf_loans(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  loan_id uuid,
  loan_amount numeric,
  amount_paid numeric,
  balance numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'HDMF loan page offset or limit is invalid';
  end if;

  return query
  select loan.id,
    loan.loan_amount,
    coalesce(payment_totals.amount_paid, 0),
    greatest(loan.loan_amount - coalesce(payment_totals.amount_paid, 0), 0),
    loan.created_at
  from public.branch_employee_hdmf_loan as loan
  join public.employee as employee
    on employee.branch_id = loan.branch_id
    and employee.employee_code = loan.employee_code
  left join lateral (
    select sum(payment.amount) as amount_paid
    from public.branch_employee_hdmf_payment as payment
    where payment.loan_id = loan.id
      and payment.branch_id = loan.branch_id
  ) as payment_totals on true
  where employee.id = v_employee_id
  order by loan.created_at desc, loan.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_hdmf_payments(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  payment_id uuid,
  loan_id uuid,
  period_start date,
  period_end date,
  amount numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'HDMF payment page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'HDMF payment date range is invalid';
  end if;

  return query
  select payment.id,
    payment.loan_id,
    payment.period_start,
    payment.period_end,
    payment.amount,
    payment.created_at
  from public.branch_employee_hdmf_payment as payment
  join public.employee as employee
    on employee.branch_id = payment.branch_id
    and employee.employee_code = payment.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or payment.period_end >= p_start_date)
    and (p_end_date is null or payment.period_start <= p_end_date)
  order by payment.period_start desc, payment.created_at desc, payment.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_payroll_history(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  period_start date,
  period_end date,
  present_days numeric,
  late_days integer,
  absent_days integer,
  weekly_gross numeric,
  sss numeric,
  philhealth numeric,
  pagibig numeric,
  cash_advance_deduction numeric,
  hdmf_loan_deduction numeric,
  undertime_deduction numeric,
  other_deduction numeric,
  holiday_regular_pay numeric,
  overtime_pay numeric,
  special_nonworking_holiday_pay numeric,
  net_pay numeric,
  saved_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Payroll history page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Payroll date range is invalid';
  end if;

  return query
  select snapshot.period_start,
    snapshot.period_end,
    item.present_days,
    item.late_days,
    item.absent_days,
    item.weekly_gross,
    item.sss,
    item.philhealth,
    item.pagibig,
    item.cash_advance_deduction,
    item.hdmf_loan_deduction,
    item.undertime_deduction,
    item.other_deduction,
    item.holiday_regular_pay,
    item.overtime_pay,
    item.special_nonworking_holiday_pay,
    item.net_pay,
    snapshot.created_at
  from public.branch_weekly_payroll_snapshot_item as item
  join public.branch_weekly_payroll_snapshot as snapshot
    on snapshot.branch_id = item.branch_id
    and snapshot.period_start = item.period_start
  join public.employee as employee
    on employee.branch_id = item.branch_id
    and employee.employee_code = item.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or snapshot.period_end >= p_start_date)
    and (p_end_date is null or snapshot.period_start <= p_end_date)
  order by snapshot.period_start desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_payroll_items(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  payroll_run_id uuid,
  period_start date,
  period_end date,
  frequency text,
  payroll_status text,
  days_present numeric,
  days_absent numeric,
  late_minutes integer,
  regular_gross numeric,
  late_deduction numeric,
  other_earnings numeric,
  other_deductions numeric,
  net_pay numeric,
  created_at timestamptz,
  approved_at timestamptz,
  paid_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Payroll item page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Payroll date range is invalid';
  end if;

  return query
  select run.id,
    run.period_start,
    run.period_end,
    run.frequency,
    run.status,
    item.days_present,
    item.days_absent,
    item.late_minutes,
    item.regular_gross,
    item.late_deduction,
    item.other_earnings,
    item.other_deductions,
    item.net_pay,
    run.created_at,
    run.approved_at,
    run.paid_at
  from public.payroll_item as item
  join public.payroll_run as run
    on run.id = item.payroll_run_id
    and run.branch_id = item.branch_id
  where item.employee_id = v_employee_id
    and run.status in ('approved', 'paid')
    and (p_start_date is null or run.period_end >= p_start_date)
    and (p_end_date is null or run.period_start <= p_end_date)
  order by run.period_start desc, run.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_overtime_hours(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  overtime_date date,
  hours numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Overtime page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Overtime date range is invalid';
  end if;

  return query
  select overtime.overtime_date,
    overtime.hours,
    overtime.created_at
  from public.branch_employee_overtime_hours as overtime
  join public.employee as employee
    on employee.branch_id = overtime.branch_id
    and employee.employee_code = overtime.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or overtime.overtime_date >= p_start_date)
    and (p_end_date is null or overtime.overtime_date <= p_end_date)
  order by overtime.overtime_date desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_holiday_pay(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  holiday_date date,
  addition_type text,
  percentage numeric,
  daily_rate numeric,
  amount numeric,
  period_start date,
  period_end date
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Holiday pay page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Holiday pay date range is invalid';
  end if;

  return query
  select holiday.holiday_date,
    holiday.addition_type,
    holiday.percentage,
    holiday.daily_rate,
    holiday.amount,
    holiday.period_start,
    holiday.period_end
  from public.branch_employee_holiday_pay as holiday
  join public.employee as employee
    on employee.branch_id = holiday.branch_id
    and employee.employee_code = holiday.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or holiday.holiday_date >= p_start_date)
    and (p_end_date is null or holiday.holiday_date <= p_end_date)
  order by holiday.holiday_date desc, holiday.addition_type
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_payroll_additions(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  period_start date,
  period_end date,
  addition_type text,
  amount numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Payroll addition page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Payroll addition date range is invalid';
  end if;

  return query
  select addition.period_start,
    addition.period_end,
    addition.addition_type,
    addition.amount,
    addition.created_at
  from public.branch_employee_payroll_addition as addition
  join public.employee as employee
    on employee.branch_id = addition.branch_id
    and employee.employee_code = addition.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or addition.period_end >= p_start_date)
    and (p_end_date is null or addition.period_start <= p_end_date)
  order by addition.period_start desc, addition.addition_type
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_undertime_deductions(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  period_start date,
  period_end date,
  undertime_minutes integer,
  amount numeric,
  created_at timestamptz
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Undertime deduction page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Undertime deduction date range is invalid';
  end if;

  return query
  select deduction.period_start,
    deduction.period_end,
    deduction.undertime_minutes,
    deduction.amount,
    deduction.created_at
  from public.branch_employee_undertime_deduction as deduction
  join public.employee as employee
    on employee.branch_id = deduction.branch_id
    and employee.employee_code = deduction.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or deduction.period_end >= p_start_date)
    and (p_end_date is null or deduction.period_start <= p_end_date)
  order by deduction.period_start desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_other_deductions(
  p_session_token uuid,
  p_start_date date default null,
  p_end_date date default null,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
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
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Other deduction page offset or limit is invalid';
  end if;
  if p_start_date is not null and p_end_date is not null
    and p_end_date < p_start_date then
    raise exception 'Other deduction date range is invalid';
  end if;

  return query
  select deduction.period_start,
    deduction.period_end,
    deduction.description,
    deduction.amount,
    deduction.created_at
  from public.branch_employee_other_deduction as deduction
  join public.employee as employee
    on employee.branch_id = deduction.branch_id
    and employee.employee_code = deduction.employee_code
  where employee.id = v_employee_id
    and (p_start_date is null or deduction.period_end >= p_start_date)
    and (p_end_date is null or deduction.period_start <= p_end_date)
  order by deduction.period_start desc, deduction.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_list_leave_requests(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 100
)
returns table (
  request_id uuid,
  start_date date,
  end_date date,
  leave_type text,
  credit_days numeric,
  reason text,
  status text,
  created_at timestamptz,
  updated_at timestamptz,
  attachments jsonb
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
    or p_limit is null or p_limit < 1 or p_limit > 200 then
    raise exception 'Leave request page offset or limit is invalid';
  end if;

  return query
  select leave_request.id,
    leave_request.start_date,
    leave_request.end_date,
    leave_request.leave_type,
    leave_request.credit_days,
    leave_request.reason,
    leave_request.status,
    leave_request.created_at,
    leave_request.updated_at,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', attachment.id,
        'file_name', attachment.file_name,
        'content_type', attachment.content_type,
        'file_size_bytes', octet_length(attachment.file_data),
        'created_at', attachment.created_at
      ) order by attachment.created_at, attachment.id)
      from public.branch_employee_leave_request_attachment as attachment
      where attachment.leave_request_id = leave_request.id
    ), '[]'::jsonb)
  from public.branch_employee_leave_request as leave_request
  join public.employee as employee
    on employee.branch_id = leave_request.branch_id
    and employee.employee_code = leave_request.employee_code
  where employee.id = v_employee_id
  order by leave_request.created_at desc, leave_request.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.employee_app_get_leave_attachment(
  p_session_token uuid,
  p_attachment_id uuid
)
returns table (
  file_name text,
  content_type text,
  file_base64 text,
  file_size_bytes integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  select attachment.file_name,
    attachment.content_type,
    replace(encode(attachment.file_data, 'base64'), E'\n', ''),
    octet_length(attachment.file_data)
  from public.branch_employee_leave_request_attachment as attachment
  join public.branch_employee_leave_request as leave_request
    on leave_request.id = attachment.leave_request_id
  join public.employee as employee
    on employee.branch_id = leave_request.branch_id
    and employee.employee_code = leave_request.employee_code
  where attachment.id = p_attachment_id
    and employee.id = v_employee_id;
end;
$$;

-- Keep the existing private-table model and grant only these RPC entry points.
revoke all on table public.employee_account,
  public.employee_app_session,
  public.employee,
  public.branch,
  public.employee_profile_photo,
  public.employee_attendance,
  public.tafi_employee_document_record,
  public.branch_employee_contribution,
  public.branch_employee_cash_advance_loan,
  public.branch_employee_cash_advance_payment,
  public.branch_employee_hdmf_loan,
  public.branch_employee_hdmf_payment,
  public.branch_employee_undertime_deduction,
  public.branch_employee_payroll_addition,
  public.branch_employee_other_deduction,
  public.branch_employee_overtime_hours,
  public.branch_employee_holiday_pay,
  public.branch_employee_leave_request,
  public.branch_employee_leave_credit_adjustment,
  public.branch_employee_leave_request_attachment,
  public.branch_weekly_payroll_snapshot,
  public.branch_weekly_payroll_snapshot_item,
  public.payroll_run,
  public.payroll_item
from public, anon, authenticated;

revoke all on function public.employee_app_get_employee_info(uuid) from public, anon, authenticated;
revoke all on function public.employee_app_get_profile_photo(uuid) from public, anon, authenticated;
revoke all on function public.employee_app_list_attendance(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_get_leave_credit_summary(uuid) from public, anon, authenticated;
revoke all on function public.employee_app_list_leave_requests(uuid, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_get_leave_attachment(uuid, uuid) from public, anon, authenticated;
revoke all on function public.employee_app_list_documents(uuid, text, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_get_document(uuid, uuid) from public, anon, authenticated;
revoke all on function public.employee_app_get_contributions(uuid) from public, anon, authenticated;
revoke all on function public.employee_app_list_cash_advance_loans(uuid, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_cash_advance_payments(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_hdmf_loans(uuid, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_hdmf_payments(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_payroll_history(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_payroll_items(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_overtime_hours(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_holiday_pay(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_payroll_additions(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_undertime_deductions(uuid, date, date, integer, integer) from public, anon, authenticated;
revoke all on function public.employee_app_list_other_deductions(uuid, date, date, integer, integer) from public, anon, authenticated;

grant execute on function public.employee_app_get_employee_info(uuid) to anon, authenticated;
grant execute on function public.employee_app_get_profile_photo(uuid) to anon, authenticated;
grant execute on function public.employee_app_list_attendance(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_get_leave_credit_summary(uuid) to anon, authenticated;
grant execute on function public.employee_app_list_leave_requests(uuid, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_get_leave_attachment(uuid, uuid) to anon, authenticated;
grant execute on function public.employee_app_list_documents(uuid, text, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_get_document(uuid, uuid) to anon, authenticated;
grant execute on function public.employee_app_get_contributions(uuid) to anon, authenticated;
grant execute on function public.employee_app_list_cash_advance_loans(uuid, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_cash_advance_payments(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_hdmf_loans(uuid, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_hdmf_payments(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_payroll_history(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_payroll_items(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_overtime_hours(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_holiday_pay(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_payroll_additions(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_undertime_deductions(uuid, date, date, integer, integer) to anon, authenticated;
grant execute on function public.employee_app_list_other_deductions(uuid, date, date, integer, integer) to anon, authenticated;

commit;
