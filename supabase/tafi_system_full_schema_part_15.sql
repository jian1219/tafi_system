-- TAFI SYSTEM SUPABASE SCHEMA - PART 15 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_cash_receipts_journal_editable_si_no.sql =====
-- Run after cash_receipts_journal.sql and tafi_admin_sales.sql.
begin;

drop function if exists public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text
);
drop function if exists public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text
);

create or replace function public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  p_session_token uuid,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric,
  p_date date,
  p_si_no text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_date date := p_date;
  v_year integer;
  v_next_si_no numeric;
  v_si_no text;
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
  if v_date is null then
    raise exception 'Select a Cash Receipts Journal date';
  end if;
  if p_total_sales is null or p_total_sales < 0 or p_total_sales <> round(p_total_sales, 2)
    or p_consigment_sales is null or p_consigment_sales < 0
      or p_consigment_sales <> round(p_consigment_sales, 2)
    or p_discount is null or p_discount < 0 or p_discount <> round(p_discount, 2)
    or p_returns is null or p_returns < 0 or p_returns <> round(p_returns, 2)
    or p_food_panda is null or p_food_panda < 0 or p_food_panda <> round(p_food_panda, 2)
    or p_gcash is null or p_gcash < 0 or p_gcash <> round(p_gcash, 2)
    or p_creditable_withholding_tax is null or p_creditable_withholding_tax < 0
      or p_creditable_withholding_tax <> round(p_creditable_withholding_tax, 2)
    or p_cash_float is null or p_cash_float < 0 or p_cash_float <> round(p_cash_float, 2)
    or p_expense is null or p_expense < 0 or p_expense <> round(p_expense, 2)
    or p_cash_count is null or p_cash_count < 0 or p_cash_count <> round(p_cash_count, 2) then
    raise exception 'Enter valid amounts of zero or greater with up to two decimal places';
  end if;

  perform pg_advisory_xact_lock(
    hashtext(v_branch_id::text),
    hashtext('cash_receipts_journal_si_no')
  );

  v_si_no := nullif(btrim(p_si_no), '');
  if v_si_no is null then
    v_year := extract(year from v_date)::integer;
    select greatest(
      2101,
      coalesce(max(substring(entry.si_no from '[0-9]+$')::numeric), 2100) + 1
    )
    into v_next_si_no
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry.si_no ~ ('^' || v_year::text || '-[0-9]+$');
    v_si_no := v_year::text || '-' || v_next_si_no::text;
  elsif length(v_si_no) > 64 then
    raise exception 'SI No. must be 64 characters or fewer';
  end if;

  if exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry.si_no = v_si_no
  ) then
    raise exception 'SI No. already exists in this branch';
  end if;

  insert into public.cash_receipts_journal (
    branch_id,
    si_no,
    "date",
    total_sales,
    consigment_sales,
    discount,
    returns,
    food_panda,
    gcash,
    creditable_withholding_tax,
    cash_float,
    expense,
    cash_count
  )
  values (
    v_branch_id,
    v_si_no,
    v_date,
    p_total_sales,
    p_consigment_sales,
    p_discount,
    p_returns,
    p_food_panda,
    p_gcash,
    p_creditable_withholding_tax,
    p_cash_float,
    p_expense,
    p_cash_count
  )
  returning si_no into v_si_no;

  return v_si_no;
end;
$$;

create or replace function public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  p_session_token uuid,
  p_entry_id uuid,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric,
  p_date date,
  p_si_no text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_si_no text := nullif(btrim(p_si_no), '');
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
  if p_entry_id is null then
    raise exception 'Select a Cash Receipts Journal entry to update';
  end if;
  if p_date is null then
    raise exception 'Select a Cash Receipts Journal date';
  end if;
  if v_si_no is null then
    raise exception 'Enter an SI No.';
  end if;
  if length(v_si_no) > 64 then
    raise exception 'SI No. must be 64 characters or fewer';
  end if;
  if p_total_sales is null or p_total_sales < 0 or p_total_sales <> round(p_total_sales, 2)
    or p_consigment_sales is null or p_consigment_sales < 0
      or p_consigment_sales <> round(p_consigment_sales, 2)
    or p_discount is null or p_discount < 0 or p_discount <> round(p_discount, 2)
    or p_returns is null or p_returns < 0 or p_returns <> round(p_returns, 2)
    or p_food_panda is null or p_food_panda < 0 or p_food_panda <> round(p_food_panda, 2)
    or p_gcash is null or p_gcash < 0 or p_gcash <> round(p_gcash, 2)
    or p_creditable_withholding_tax is null or p_creditable_withholding_tax < 0
      or p_creditable_withholding_tax <> round(p_creditable_withholding_tax, 2)
    or p_cash_float is null or p_cash_float < 0 or p_cash_float <> round(p_cash_float, 2)
    or p_expense is null or p_expense < 0 or p_expense <> round(p_expense, 2)
    or p_cash_count is null or p_cash_count < 0 or p_cash_count <> round(p_cash_count, 2) then
    raise exception 'Enter valid amounts of zero or greater with up to two decimal places';
  end if;

  perform pg_advisory_xact_lock(
    hashtext(v_branch_id::text),
    hashtext('cash_receipts_journal_si_no')
  );
  if exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry.si_no = v_si_no
      and entry.id <> p_entry_id
  ) then
    raise exception 'SI No. already exists in this branch';
  end if;

  update public.cash_receipts_journal as entry
  set si_no = v_si_no,
    "date" = p_date,
    total_sales = p_total_sales,
    consigment_sales = p_consigment_sales,
    discount = p_discount,
    returns = p_returns,
    food_panda = p_food_panda,
    gcash = p_gcash,
    creditable_withholding_tax = p_creditable_withholding_tax,
    cash_float = p_cash_float,
    expense = p_expense,
    cash_count = p_cash_count
  where entry.id = p_entry_id
    and entry.branch_id = v_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in your branch';
  end if;

  return v_si_no;
end;
$$;

revoke all on function public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) from public, anon, authenticated;
grant execute on function public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) to anon, authenticated;
grant execute on function public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: employee_app_data_access.sql =====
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
-- ===== SOURCE MIGRATION: tafi_connect_discovery_board_directors.sql =====
begin;

-- Run after tafi_admin_management.sql, employee_app_authentication.sql,
-- and employee_app_data_access.sql.
do $$
begin
  if to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Apply the TAFI Admin management migration before the board directors migration';
  end if;
  if to_regclass('public.employee_app_session') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply the employee app authentication and data-access migrations before the board directors migration';
  end if;
end;
$$;

create table if not exists public.tafi_connect_board_director (
  id uuid primary key default gen_random_uuid(),
  name text not null check (btrim(name) <> ''),
  "position" text not null check (btrim("position") <> ''),
  description text not null default '',
  profile_image_png bytea,
  display_order integer not null default 0,
  created_at timestamptz not null default now()
);

alter table public.tafi_connect_board_director
  add column if not exists profile_image_png bytea;

do $$
declare
  v_has_legacy_image_urls boolean;
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_connect_board_director'
      and column_name = 'profile_image_url'
  ) then
    execute
      'select exists (
        select 1
        from public.tafi_connect_board_director
        where profile_image_url is not null
      )'
      into v_has_legacy_image_urls;

    if v_has_legacy_image_urls then
      raise exception
        'Existing profile image URLs must be saved as PNG files and cleared before applying this migration';
    end if;
  end if;
end;
$$;

alter table public.tafi_connect_board_director
  drop column if exists profile_image_url;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.tafi_connect_board_director'::regclass
      and conname = 'tafi_connect_board_director_profile_image_png_size_check'
  ) then
    alter table public.tafi_connect_board_director
      add constraint tafi_connect_board_director_profile_image_png_size_check
      check (
        profile_image_png is null
        or octet_length(profile_image_png) between 8 and 1048576
      );
  end if;
end;
$$;

create index if not exists tafi_connect_board_director_display_order_idx
  on public.tafi_connect_board_director (display_order, created_at);

alter table public.tafi_connect_board_director enable row level security;
revoke all on table public.tafi_connect_board_director
  from public, anon, authenticated;

drop function if exists public.tafi_admin_list_board_directors(uuid);
drop function if exists public.tafi_admin_create_board_director(
  uuid, text, text, text, text, integer
);
drop function if exists public.tafi_admin_update_board_director(
  uuid, uuid, text, text, text, text, integer
);

create or replace function public.tafi_admin_list_board_directors(
  p_session_token uuid
)
returns table (
  director_id uuid,
  name text,
  "position" text,
  description text,
  profile_image_base64 text,
  display_order integer,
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
    raise exception 'Invalid or expired TAFI Admin session'
      using errcode = '28000';
  end if;

  return query
  select director.id,
    director.name,
    director."position",
    director.description,
    replace(encode(director.profile_image_png, 'base64'), E'\n', ''),
    director.display_order,
    director.created_at
  from public.tafi_connect_board_director as director
  order by director.display_order, director.created_at, director.id;
end;
$$;

create or replace function public.tafi_admin_create_board_director(
  p_session_token uuid,
  p_name text,
  p_position text,
  p_description text,
  p_profile_image_png_base64 text,
  p_display_order integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_director_id uuid;
  v_profile_image_base64 text;
  v_profile_image_png bytea;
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

  if nullif(btrim(p_name), '') is null
    or char_length(btrim(p_name)) > 150 then
    raise exception 'Director name must be between 1 and 150 characters';
  end if;

  if nullif(btrim(p_position), '') is null
    or char_length(btrim(p_position)) > 150 then
    raise exception 'Director position must be between 1 and 150 characters';
  end if;

  if char_length(coalesce(p_description, '')) > 5000 then
    raise exception 'Director description must be 5,000 characters or fewer';
  end if;

  v_profile_image_base64 := nullif(btrim(p_profile_image_png_base64), '');
  if v_profile_image_base64 is not null then
    if char_length(v_profile_image_base64) > 1398104 then
      raise exception 'PNG profile image must be 1 MB or smaller';
    end if;

    v_profile_image_png := decode(v_profile_image_base64, 'base64');
    if octet_length(v_profile_image_png) not between 8 and 1048576 then
      raise exception 'PNG profile image must be between 8 bytes and 1 MB';
    end if;

    if substring(v_profile_image_png from 1 for 8)
      <> decode('89504e470d0a1a0a', 'hex') then
      raise exception 'Profile image must be a valid PNG file';
    end if;
  end if;

  insert into public.tafi_connect_board_director (
    name,
    "position",
    description,
    profile_image_png,
    display_order
  )
  values (
    btrim(p_name),
    btrim(p_position),
    btrim(coalesce(p_description, '')),
    v_profile_image_png,
    coalesce(p_display_order, 0)
  )
  returning id into v_director_id;

  return v_director_id;
end;
$$;

create or replace function public.tafi_admin_update_board_director(
  p_session_token uuid,
  p_director_id uuid,
  p_name text,
  p_position text,
  p_description text,
  p_profile_image_png_base64 text,
  p_display_order integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile_image_base64 text;
  v_profile_image_png bytea;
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

  if p_director_id is null then
    raise exception 'Select a board director to update';
  end if;

  if nullif(btrim(p_name), '') is null
    or char_length(btrim(p_name)) > 150 then
    raise exception 'Director name must be between 1 and 150 characters';
  end if;

  if nullif(btrim(p_position), '') is null
    or char_length(btrim(p_position)) > 150 then
    raise exception 'Director position must be between 1 and 150 characters';
  end if;

  if char_length(coalesce(p_description, '')) > 5000 then
    raise exception 'Director description must be 5,000 characters or fewer';
  end if;

  v_profile_image_base64 := nullif(btrim(p_profile_image_png_base64), '');
  if v_profile_image_base64 is not null then
    if char_length(v_profile_image_base64) > 1398104 then
      raise exception 'PNG profile image must be 1 MB or smaller';
    end if;

    v_profile_image_png := decode(v_profile_image_base64, 'base64');
    if octet_length(v_profile_image_png) not between 8 and 1048576 then
      raise exception 'PNG profile image must be between 8 bytes and 1 MB';
    end if;

    if substring(v_profile_image_png from 1 for 8)
      <> decode('89504e470d0a1a0a', 'hex') then
      raise exception 'Profile image must be a valid PNG file';
    end if;
  end if;

  update public.tafi_connect_board_director as director
  set name = btrim(p_name),
    "position" = btrim(p_position),
    description = btrim(coalesce(p_description, '')),
    profile_image_png = coalesce(v_profile_image_png, director.profile_image_png),
    display_order = coalesce(p_display_order, 0)
  where director.id = p_director_id;

  if not found then
    raise exception 'Board director was not found';
  end if;

  return p_director_id;
end;
$$;

create or replace function public.tafi_admin_delete_board_director(
  p_session_token uuid,
  p_director_id uuid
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
    raise exception 'Invalid or expired TAFI Admin session'
      using errcode = '28000';
  end if;

  if p_director_id is null then
    raise exception 'Select a board director to delete';
  end if;

  delete from public.tafi_connect_board_director as director
  where director.id = p_director_id;

  if not found then
    raise exception 'Board director was not found';
  end if;

  return true;
end;
$$;

create or replace function public.employee_app_list_board_directors(
  p_session_token uuid
)
returns table (
  director_id uuid,
  name text,
  "position" text,
  description text,
  profile_image_base64 text,
  display_order integer,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  return query
  select director.id,
    director.name,
    director."position",
    director.description,
    replace(encode(director.profile_image_png, 'base64'), E'\n', ''),
    director.display_order,
    director.created_at
  from public.tafi_connect_board_director as director
  order by director.display_order, director.created_at, director.id;
end;
$$;

revoke all on function public.tafi_admin_list_board_directors(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_board_director(
  uuid, text, text, text, text, integer
) from public, anon, authenticated;
revoke all on function public.tafi_admin_update_board_director(
  uuid, uuid, text, text, text, text, integer
) from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_board_director(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_board_directors(uuid)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_board_directors(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_board_director(
  uuid, text, text, text, text, integer
) to anon, authenticated;
grant execute on function public.tafi_admin_update_board_director(
  uuid, uuid, text, text, text, text, integer
) to anon, authenticated;
grant execute on function public.tafi_admin_delete_board_director(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_board_directors(uuid)
  to anon, authenticated;

commit;

-- ===== SOURCE MIGRATION: guest_cash_advance.sql =====
begin;

create or replace function public.guest_list_cash_advance_loans(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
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
begin
  if not exists (
    select 1 from public.guest_session as guest_session
    where guest_session.session_token = p_session_token
      and guest_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired Guest session' using errcode = '28000';
  end if;
  if p_branch_id is null or not exists (
    select 1 from public.branch as branch where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Cash advance history page offset and limit are invalid';
  end if;

  return query
  select loan.id, loan.employee_code, employee.name, loan.advance_date,
    loan.advance_amount, coalesce(payment_totals.amount_paid, 0),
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
  where loan.branch_id = p_branch_id
  order by loan.advance_date desc, employee.name, loan.created_at desc, loan.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_cash_advance_payments(
  p_session_token uuid,
  p_branch_id uuid,
  p_period_start date default null,
  p_period_end date default null,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  id uuid,
  advance_id uuid,
  employee_code text,
  period_start date,
  period_end date,
  amount numeric
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.guest_session as guest_session
    where guest_session.session_token = p_session_token
      and guest_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired Guest session' using errcode = '28000';
  end if;
  if p_branch_id is null or not exists (
    select 1 from public.branch as branch where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Cash advance payment page offset and limit are invalid';
  end if;
  if (p_period_start is null) <> (p_period_end is null)
    or (p_period_start is not null and p_period_end < p_period_start) then
    raise exception 'Both cash advance period dates must be provided and valid';
  end if;

  return query
  select payment.id, payment.advance_id, payment.employee_code,
    payment.period_start, payment.period_end, payment.amount
  from public.branch_employee_cash_advance_payment as payment
  where payment.branch_id = p_branch_id
    and (p_period_start is null or payment.period_start >= p_period_start)
    and (p_period_end is null or payment.period_end <= p_period_end)
  order by payment.period_start, payment.employee_code, payment.advance_id
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.guest_list_cash_advance_loans(uuid, uuid, integer, integer) from public;
revoke all on function public.guest_list_cash_advance_payments(uuid, uuid, date, date, integer, integer) from public;

grant execute on function public.guest_list_cash_advance_loans(uuid, uuid, integer, integer) to anon, authenticated;
grant execute on function public.guest_list_cash_advance_payments(uuid, uuid, date, date, integer, integer) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: guest_employee_documents.sql =====
begin;

-- Run after super_admin_guest_accounts.sql and tafi_employee_documents.sql.
create or replace function public.guest_list_employee_documents(
  p_session_token uuid,
  p_employee_id uuid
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
begin
  if not exists (
    select 1
    from public.guest_session as guest_session
    where guest_session.session_token = p_session_token
      and guest_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired Guest session' using errcode = '28000';
  end if;

  if p_employee_id is null or not exists (
    select 1
    from public.employee as employee
    where employee.id = p_employee_id
  ) then
    raise exception 'Employee was not found';
  end if;

  return query
  select record.id, record.document_type, record.file_name, record.content_type,
    octet_length(record.file_data), record.uploaded_at
  from public.tafi_employee_document_record as record
  where record.employee_id = p_employee_id
  order by record.uploaded_at desc, record.id;
end;
$$;

create or replace function public.guest_get_employee_document(
  p_session_token uuid,
  p_document_id uuid
)
returns table (
  file_name text,
  content_type text,
  file_base64 text
)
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

  if p_document_id is null or not exists (
    select 1
    from public.tafi_employee_document_record as record
    where record.id = p_document_id
  ) then
    raise exception 'Employee document was not found';
  end if;

  return query
  select record.file_name, record.content_type,
    replace(encode(record.file_data, 'base64'), E'\n', '')
  from public.tafi_employee_document_record as record
  where record.id = p_document_id;
end;
$$;

revoke all on function public.guest_list_employee_documents(uuid, uuid) from public;
revoke all on function public.guest_get_employee_document(uuid, uuid) from public;

grant execute on function public.guest_list_employee_documents(uuid, uuid) to anon, authenticated;
grant execute on function public.guest_get_employee_document(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: guest_employee_place_of_birth.sql =====
-- Run after super_admin_guest_accounts.sql.
begin;

drop function if exists public.guest_list_employees(uuid);

create function public.guest_list_employees(p_session_token uuid)
returns table (
  employee_id uuid,
  branch_id uuid,
  branch_name text,
  employee_code text,
  employee_name text,
  employee_position text,
  employment_status text,
  email text,
  phone text,
  emergency_contact_name text,
  emergency_contact_number text,
  emergency_contact_relationship text,
  address text,
  gender text,
  civil_status text,
  birthday date,
  place_of_birth text,
  tin_number text,
  sss_number text,
  pagibig_number text,
  philhealth_number text,
  employment_classification text,
  daily_rate numeric,
  hire_date date,
  probationary_start_date date,
  regular_start_date date
)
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

  return query
  select employee.id, employee.branch_id, branch.name, employee.employee_code,
    employee.name, employee.position, employee.employment_status, employee.email,
    employee.phone, employee.emergency_contact_name, employee.emergency_contact_number,
    employee.emergency_contact_relationship, employee.address, employee.gender,
    employee.civil_status, employee.birthday, employee.place_of_birth,
    employee.tin_number, employee.sss_number, employee.pagibig_number,
    employee.philhealth_number, employee.employment_classification,
    employee.daily_rate, employee.hire_date, employee.probationary_start_date,
    employee.regular_start_date
  from public.employee as employee
  join public.branch as branch on branch.id = employee.branch_id
  order by branch.name, employee.name;
end;
$$;

revoke all on function public.guest_list_employees(uuid) from public;
grant execute on function public.guest_list_employees(uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: guest_employee_rankings.sql =====
begin;

-- Run after super_admin_guest_accounts.sql and tafi_employee_documents.sql.
create or replace function public.guest_list_employee_rankings(
  p_session_token uuid,
  p_start_date date,
  p_end_date date
)
returns table (
  employee_id uuid,
  employee_name text,
  branch_name text,
  late_count integer,
  absent_count integer,
  incident_report_count integer
)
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

  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'A valid ranking date range is required';
  end if;

  return query
  with attendance_totals as (
    select attendance.employee_id,
      count(*) filter (where attendance.status = 'present_late')::integer as late_count,
      count(*) filter (where attendance.status = 'absent')::integer as absent_count
    from public.employee_attendance as attendance
    where attendance.attendance_date between p_start_date and p_end_date
    group by attendance.employee_id
  ),
  incident_totals as (
    select record.employee_id, count(*)::integer as incident_report_count
    from public.tafi_employee_document_record as record
    where record.document_type = 'incident_report'
      and record.uploaded_at >= (p_start_date::timestamp at time zone 'Asia/Manila')
      and record.uploaded_at < ((p_end_date + 1)::timestamp at time zone 'Asia/Manila')
    group by record.employee_id
  )
  select employee.id,
    employee.name,
    branch.name,
    coalesce(attendance.late_count, 0),
    coalesce(attendance.absent_count, 0),
    coalesce(incident.incident_report_count, 0)
  from public.employee as employee
  join public.branch as branch on branch.id = employee.branch_id
  left join attendance_totals as attendance on attendance.employee_id = employee.id
  left join incident_totals as incident on incident.employee_id = employee.id
  order by employee.name, employee.id;
end;
$$;

revoke all on function public.guest_list_employee_rankings(uuid, date, date) from public;
grant execute on function public.guest_list_employee_rankings(uuid, date, date) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: guest_payroll.sql =====
begin;

create or replace function public.guest_get_weekly_payroll_data(
  p_session_token uuid,
  p_branch_id uuid,
  p_period_start date,
  p_period_end date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  payroll_data jsonb;
  v_mandatory_contributions_enabled boolean;
begin
  if not exists (
    select 1 from public.guest_session as guest_session
    where guest_session.session_token = p_session_token
      and guest_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired Guest session' using errcode = '28000';
  end if;

  if p_branch_id is null
    or p_period_start is null
    or p_period_end is null
    or p_period_end < p_period_start
    or p_period_end > p_period_start + 6 then
    raise exception 'A valid branch and payroll week are required';
  end if;

  if not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Selected branch was not found';
  end if;

  select not exists (
    select 1
    from public.tafi_admin_contribution_month_schedule as schedule
    where schedule.month_start = date_trunc('month', p_period_start)::date
  ) or exists (
    select 1
    from public.tafi_admin_contribution_month_schedule as schedule
    where schedule.month_start = date_trunc('month', p_period_start)::date
      and p_period_start = any(schedule.enabled_period_starts)
  )
  into v_mandatory_contributions_enabled;

  select jsonb_build_object(
    'employees', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', employee.employee_code,
        'employee_name', employee.name,
        'position', employee.position,
        'daily_rate', employee.daily_rate,
        'employment_classification', employee.employment_classification
      ) order by employee.name, employee.employee_code)
      from public.employee as employee
      where employee.branch_id = p_branch_id
        and employee.employment_status = 'active'
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', employee.employee_code,
        'attendance_date', attendance.attendance_date,
        'status', attendance.status,
        'late_minutes', attendance.late_minutes
      ) order by employee.employee_code, attendance.attendance_date)
      from public.employee_attendance as attendance
      join public.employee as employee on employee.id = attendance.employee_id
      where employee.branch_id = p_branch_id
        and attendance.attendance_date between p_period_start and p_period_end
    ), '[]'::jsonb),
    'contributions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', employee.employee_code,
        'sss', case when v_mandatory_contributions_enabled then contribution.sss else 0 end,
        'philhealth', case when v_mandatory_contributions_enabled then contribution.philhealth else 0 end,
        'pagibig', case when v_mandatory_contributions_enabled then contribution.pagibig else 0 end
      ) order by employee.employee_code)
      from public.employee as employee
      left join public.branch_employee_contribution as contribution
        on contribution.branch_id = employee.branch_id
        and contribution.employee_code = employee.employee_code
      where employee.branch_id = p_branch_id
        and employee.employment_status = 'active'
        and (
          not v_mandatory_contributions_enabled
          or contribution.employee_code is not null
        )
    ), '[]'::jsonb),
    'cash_advance_payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', payment.employee_code,
        'amount', payment.amount
      ))
      from public.branch_employee_cash_advance_payment as payment
      where payment.branch_id = p_branch_id
        and payment.period_start >= p_period_start
        and payment.period_end <= p_period_end
    ), '[]'::jsonb),
    'hdmf_payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', payment.employee_code,
        'amount', payment.amount
      ))
      from public.branch_employee_hdmf_payment as payment
      where payment.branch_id = p_branch_id
        and payment.period_start >= p_period_start
        and payment.period_end <= p_period_end
    ), '[]'::jsonb),
    'undertime_deductions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', deduction.employee_code,
        'amount', deduction.amount
      ))
      from public.branch_employee_undertime_deduction as deduction
      where deduction.branch_id = p_branch_id
        and deduction.period_start >= p_period_start
        and deduction.period_end <= p_period_end
    ), '[]'::jsonb),
    'other_deductions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', deduction.employee_code,
        'amount', deduction.amount
      ))
      from public.branch_employee_other_deduction as deduction
      where deduction.branch_id = p_branch_id
        and deduction.period_start between p_period_start and p_period_end
    ), '[]'::jsonb),
    'payroll_additions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'employee_code', addition.employee_code,
        'addition_type', addition.addition_type,
        'amount', addition.amount
      ))
      from public.branch_employee_payroll_addition as addition
      where addition.branch_id = p_branch_id
        and addition.period_start >= p_period_start
        and addition.period_end <= p_period_end
    ), '[]'::jsonb)
  )
  into payroll_data;

  return payroll_data;
end;
$$;

revoke all on function public.guest_get_weekly_payroll_data(uuid, uuid, date, date) from public;
grant execute on function public.guest_get_weekly_payroll_data(uuid, uuid, date, date) to anon, authenticated;

commit;
