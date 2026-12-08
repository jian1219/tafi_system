-- TAFI EMPLOYEE APP: SCHEMA SQL EXTRACT
-- Reference extract only; this is not a standalone migration.
--
-- The definitions below are consolidated from existing repository migrations
-- and exclude seed data, credentials, application data, and unrelated RPCs.
-- Do not run this file as-is against an existing project. It references
-- role tables (such as branch_admin and tafi_admin) and reflects schema
-- changes that are applied by multiple migrations.
--
-- Full employee authentication/session RPC migration:
--   supabase/employee_app_authentication.sql
--
-- Source migrations are listed at the end of this file.

begin;

-- Core keys used by employee-app data tables.
-- The source schema includes additional employee profile columns.
create table if not exists public.branch (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  location text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.employee (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete restrict,
  employee_code text not null,
  name text not null,
  position text not null,
  email text,
  phone text,
  address text,
  place_of_birth text,
  gender text,
  civil_status text check (
    civil_status is null
    or civil_status in ('Single', 'Married', 'Widowed', 'Separated')
  ),
  birthday date,
  emergency_contact_name text,
  emergency_contact_number text,
  emergency_contact_relationship text check (
    emergency_contact_relationship is null
    or emergency_contact_relationship in (
      'Parents', 'Guardian', 'Sibling', 'Child', 'Relatives', 'Spouse'
    )
  ),
  tin_number text,
  sss_number text,
  pagibig_number text,
  philhealth_number text,
  employment_classification text check (
    employment_classification in ('Regular', 'Probationary', 'Trainee', 'OnCall')
  ),
  daily_rate numeric(12, 2) not null default 0 check (daily_rate >= 0),
  employment_status text not null default 'active' check (
    employment_status in ('active', 'resign', 'awol', 'terminated', 'suspended', 'inactive')
  ),
  hire_date date,
  probationary_start_date date,
  regular_start_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_branch_code_unique unique (branch_id, employee_code),
  constraint employee_id_branch_unique unique (id, branch_id)
);

alter table public.branch enable row level security;
alter table public.employee enable row level security;
revoke all on table public.branch from public, anon, authenticated;
revoke all on table public.employee from public, anon, authenticated;

-- Employee-linked and standalone account table in its final shape after
-- super_admin_employee_accounts.sql and
-- super_admin_standalone_employee_accounts.sql.
create table if not exists public.employee_account (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid references public.employee(id) on delete cascade,
  account_name text,
  email text not null,
  password_hash text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  password_updated_at timestamptz not null default now(),
  constraint employee_account_standalone_name_check check (
    employee_id is not null or nullif(trim(account_name), '') is not null
  )
);

create unique index if not exists employee_account_email_lower_idx
  on public.employee_account (lower(email));
create unique index if not exists employee_account_employee_id_unique_idx
  on public.employee_account (employee_id)
  where employee_id is not null;

alter table public.employee_account enable row level security;
revoke all on table public.employee_account from public, anon, authenticated;

-- Employee app session table from employee_app_authentication.sql.
create table if not exists public.employee_app_session (
  session_token uuid primary key default gen_random_uuid(),
  employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);

create index if not exists employee_app_session_expiry_idx
  on public.employee_app_session (expires_at);
create index if not exists employee_app_session_account_expiry_idx
  on public.employee_app_session (employee_account_id, expires_at);

alter table public.employee_app_session enable row level security;
revoke all on table public.employee_app_session from public, anon, authenticated;

-- Profile photo table. Image bytes are stored in the database; RPCs return
-- base64 to the client. Accepted types are JPEG, PNG, and WebP.
create table if not exists public.employee_profile_photo (
  employee_id uuid primary key references public.employee(id) on delete cascade,
  content_type text not null
    check (content_type in ('image/jpeg', 'image/png', 'image/webp')),
  image_data bytea not null,
  updated_at timestamptz not null default now()
);

alter table public.employee_profile_photo enable row level security;
revoke all on table public.employee_profile_photo from public, anon, authenticated;

-- Attendance table; shift and submitter columns are introduced/extended by
-- later migrations.
create table if not exists public.employee_attendance (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employee(id) on delete restrict,
  attendance_date date not null,
  shift text check (
    shift is null or shift in (
      '9am-2pm | 6pm-9pm',
      '11am-4pm | 6pm-9pm',
      '1pm-9pm'
    )
  ),
  status text not null check (status in (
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
  )),
  late_minutes integer not null default 0 check (late_minutes >= 0),
  daily_rate_snapshot numeric(12, 2) not null default 0
    check (daily_rate_snapshot >= 0),
  late_deduction numeric(12, 2) generated always as (
    round((daily_rate_snapshot / 8 / 60) * late_minutes, 2)
  ) stored,
  submitted_by uuid references public.branch_admin(id) on delete set null,
  submitted_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_attendance_one_per_day unique (employee_id, attendance_date),
  constraint attendance_late_minutes_match_status check (
    (status = 'present_late' and late_minutes > 0)
    or (status <> 'present_late' and late_minutes = 0)
  )
);

create index if not exists employee_attendance_date_idx
  on public.employee_attendance (attendance_date, employee_id);

alter table public.employee_attendance enable row level security;
revoke all on table public.employee_attendance from public, anon, authenticated;

-- Current statutory contribution values by branch and employee.
create table if not exists public.branch_employee_contribution (
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null check (nullif(trim(employee_code), '') is not null),
  sss numeric(12, 2) not null default 0 check (sss >= 0),
  philhealth numeric(12, 2) not null default 0 check (philhealth >= 0),
  pagibig numeric(12, 2) not null default 0 check (pagibig >= 0),
  updated_at timestamptz not null default now(),
  primary key (branch_id, employee_code),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict
);

alter table public.branch_employee_contribution enable row level security;
revoke all on table public.branch_employee_contribution from public, anon, authenticated;

-- Legacy period-based cash advances. Existing migration copies these rows to
-- the loan and payment tables below.
create table if not exists public.branch_employee_cash_advance (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  advance_amount numeric(12, 2) not null check (advance_amount > 0),
  weekly_deduction numeric(12, 2) not null
    check (weekly_deduction > 0 and weekly_deduction <= advance_amount),
  created_by_branch_admin_id uuid not null,
  created_at timestamptz not null default now(),
  constraint branch_employee_cash_advance_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  constraint branch_employee_cash_advance_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  constraint branch_employee_cash_advance_admin_fk
    foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create index if not exists branch_employee_cash_advance_period_idx
  on public.branch_employee_cash_advance (branch_id, period_start desc, employee_code);

alter table public.branch_employee_cash_advance enable row level security;
revoke all on table public.branch_employee_cash_advance from public, anon, authenticated;

create table if not exists public.branch_employee_cash_advance_loan (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  advance_date date not null,
  advance_amount numeric(12, 2) not null check (advance_amount > 0),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (id, branch_id, employee_code),
  constraint branch_employee_cash_advance_loan_one_creator check (
    (created_by_branch_admin_id is not null)
    <> (created_by_tafi_admin_id is not null)
  ),
  constraint branch_employee_cash_advance_loan_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  constraint branch_employee_cash_advance_loan_admin_fk
    foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.branch_employee_cash_advance_payment (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  advance_id uuid not null,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  amount numeric(12, 2) not null check (amount > 0),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (advance_id, period_start),
  constraint branch_employee_cash_advance_payment_one_creator check (
    (created_by_branch_admin_id is not null)
    <> (created_by_tafi_admin_id is not null)
  ),
  constraint branch_employee_cash_advance_payment_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  constraint branch_employee_cash_advance_payment_loan_fk
    foreign key (advance_id, branch_id, employee_code)
    references public.branch_employee_cash_advance_loan (id, branch_id, employee_code)
    on update cascade on delete cascade,
  constraint branch_employee_cash_advance_payment_admin_fk
    foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create index if not exists branch_employee_cash_advance_payment_period_idx
  on public.branch_employee_cash_advance_payment (branch_id, period_start desc, employee_code);

alter table public.branch_employee_cash_advance_loan enable row level security;
alter table public.branch_employee_cash_advance_payment enable row level security;
revoke all on table public.branch_employee_cash_advance_loan from public, anon, authenticated;
revoke all on table public.branch_employee_cash_advance_payment from public, anon, authenticated;

-- HDMF/ Pag-IBIG loan and repayment data.
create table if not exists public.branch_employee_hdmf_loan (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  loan_amount numeric(12, 2) not null check (loan_amount > 0),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (id, branch_id, employee_code),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.branch_employee_hdmf_payment (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  loan_id uuid not null,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  amount numeric(12, 2) not null check (amount > 0),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (loan_id, period_start),
  constraint branch_employee_hdmf_payment_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  foreign key (loan_id, branch_id, employee_code)
    references public.branch_employee_hdmf_loan (id, branch_id, employee_code)
    on update cascade on delete cascade,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create index if not exists branch_employee_hdmf_payment_period_idx
  on public.branch_employee_hdmf_payment (branch_id, period_start desc, employee_code);

alter table public.branch_employee_hdmf_loan enable row level security;
alter table public.branch_employee_hdmf_payment enable row level security;
revoke all on table public.branch_employee_hdmf_loan from public, anon, authenticated;
revoke all on table public.branch_employee_hdmf_payment from public, anon, authenticated;

-- Attendance/payroll deductions and additions.
create table if not exists public.branch_employee_undertime_deduction (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  amount numeric(12, 2) not null check (amount >= 0),
  undertime_minutes integer,
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, employee_code, period_start),
  constraint branch_employee_undertime_deduction_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.branch_employee_payroll_addition (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  addition_type text not null check (
    addition_type in ('holiday_regular_pay', 'overtime_pay', 'special_nonworking_holiday')
  ),
  amount numeric(12, 2) not null check (amount >= 0),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, employee_code, period_start, addition_type),
  constraint branch_employee_payroll_addition_one_creator check (
    (created_by_branch_admin_id is not null)
    <> (created_by_tafi_admin_id is not null)
  ),
  constraint branch_employee_payroll_addition_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

alter table public.branch_employee_undertime_deduction enable row level security;
alter table public.branch_employee_payroll_addition enable row level security;
revoke all on table public.branch_employee_undertime_deduction from public, anon, authenticated;
revoke all on table public.branch_employee_payroll_addition from public, anon, authenticated;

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
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint branch_employee_other_deduction_period check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

alter table public.branch_employee_other_deduction enable row level security;
revoke all on table public.branch_employee_other_deduction from public, anon, authenticated;

-- Overtime records.
create table if not exists public.branch_employee_overtime_hours (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  overtime_date date not null,
  hours numeric(5, 2) not null check (hours >= 0 and hours <= 24),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, employee_code, overtime_date),
  constraint branch_employee_overtime_hours_one_creator check (
    (created_by_branch_admin_id is not null)
    <> (created_by_tafi_admin_id is not null)
  ),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

alter table public.branch_employee_overtime_hours enable row level security;
revoke all on table public.branch_employee_overtime_hours from public, anon, authenticated;

-- Holiday pay records and configuration.
create table if not exists public.branch_employee_holiday_pay (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  holiday_date date not null,
  addition_type text not null
    check (addition_type in ('holiday_regular_pay', 'special_nonworking_holiday')),
  percentage numeric(7, 2) not null check (percentage >= 0 and percentage <= 1000),
  daily_rate numeric(12, 2) not null check (daily_rate >= 0),
  amount numeric(12, 2) not null check (amount >= 0),
  created_by_branch_admin_id uuid,
  created_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, employee_code, holiday_date, addition_type),
  constraint branch_employee_holiday_pay_one_creator check (
    (created_by_branch_admin_id is not null)
    <> (created_by_tafi_admin_id is not null)
  ),
  constraint branch_employee_holiday_pay_week check (
    period_end >= period_start and period_end <= period_start + 6
    and holiday_date between period_start and period_end
  ),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.branch_employee_holiday_pay_base (
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  addition_type text not null
    check (addition_type in ('holiday_regular_pay', 'special_nonworking_holiday')),
  amount numeric(12, 2) not null default 0 check (amount >= 0),
  primary key (branch_id, employee_code, period_start, addition_type),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict
);

create table if not exists public.branch_employee_holiday_pay_rule (
  branch_id uuid not null references public.branch(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  holiday_date date not null,
  addition_type text not null
    check (addition_type in ('holiday_regular_pay', 'special_nonworking_holiday')),
  percentage numeric(7, 2) not null check (percentage >= 0 and percentage <= 1000),
  eligible_classifications text[] not null check (
    cardinality(eligible_classifications) > 0
    and array_position(eligible_classifications, null) is null
    and eligible_classifications <@ array['Regular', 'Probationary', 'Trainee', 'OnCall']::text[]
  ),
  updated_by_branch_admin_id uuid,
  updated_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  updated_at timestamptz not null default now(),
  primary key (branch_id, holiday_date, addition_type),
  constraint branch_employee_holiday_pay_rule_one_updater check (
    (updated_by_branch_admin_id is not null)
    <> (updated_by_tafi_admin_id is not null)
  ),
  constraint branch_employee_holiday_pay_rule_week check (
    period_end >= period_start and period_end <= period_start + 6
    and holiday_date between period_start and period_end
  ),
  foreign key (updated_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

alter table public.branch_employee_holiday_pay enable row level security;
alter table public.branch_employee_holiday_pay_base enable row level security;
alter table public.branch_employee_holiday_pay_rule enable row level security;
revoke all on table public.branch_employee_holiday_pay from public, anon, authenticated;
revoke all on table public.branch_employee_holiday_pay_base from public, anon, authenticated;
revoke all on table public.branch_employee_holiday_pay_rule from public, anon, authenticated;

-- Leave credits and requests.
create table if not exists public.branch_employee_leave_request (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  start_date date not null,
  end_date date not null,
  credit_days numeric(8, 2) not null check (credit_days >= 0),
  leave_type text not null default 'vl_with_pay' check (
    leave_type in (
      'vl_with_pay', 'vl_without_pay', 'maternity_leave', 'paternity_leave',
      'birthday_leave', 'authorized_leave', 'sick_leave', 'emergency_leave'
    )
  ),
  reason text not null check (nullif(trim(reason), '') is not null),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected')),
  requested_by_branch_admin_id uuid,
  requested_by_tafi_admin_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint branch_employee_leave_request_date_order check (end_date >= start_date),
  constraint branch_employee_leave_request_requester_check check (
    (requested_by_branch_admin_id is not null)
    <> (requested_by_tafi_admin_id is not null)
  ),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict,
  foreign key (requested_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict,
  foreign key (requested_by_tafi_admin_id)
    references public.tafi_admin(id) on delete restrict
);

create table if not exists public.branch_employee_leave_credit_adjustment (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  credit_days numeric(8, 2) not null check (credit_days > 0),
  reason text not null check (nullif(trim(reason), '') is not null),
  created_by_tafi_admin_id uuid not null,
  created_at timestamptz not null default now(),
  foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code)
    on update cascade on delete restrict
);

create table if not exists public.branch_employee_leave_request_attachment (
  id uuid primary key default gen_random_uuid(),
  leave_request_id uuid not null
    references public.branch_employee_leave_request(id) on delete cascade,
  file_name text not null check (length(trim(file_name)) between 1 and 255),
  content_type text not null default 'application/pdf'
    check (content_type in ('application/pdf', 'image/jpeg', 'image/png', 'image/webp')),
  file_data bytea not null check (octet_length(file_data) between 1 and 20971520),
  uploaded_by_branch_admin_id uuid references public.branch_admin(id) on delete restrict,
  uploaded_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint branch_employee_leave_request_attachment_uploader_check check (
    (uploaded_by_branch_admin_id is not null)
    <> (uploaded_by_tafi_admin_id is not null)
  )
);

alter table public.branch_employee_leave_request enable row level security;
alter table public.branch_employee_leave_credit_adjustment enable row level security;
alter table public.branch_employee_leave_request_attachment enable row level security;
revoke all on table public.branch_employee_leave_request from public, anon, authenticated;
revoke all on table public.branch_employee_leave_credit_adjustment from public, anon, authenticated;
revoke all on table public.branch_employee_leave_request_attachment from public, anon, authenticated;

-- Weekly payroll report snapshots.
create table if not exists public.payroll_run (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete restrict,
  period_start date not null,
  period_end date not null,
  frequency text not null check (frequency in ('weekly', 'monthly')),
  status text not null default 'draft' check (status in ('draft', 'approved', 'paid')),
  generated_by_branch_admin_id uuid,
  created_at timestamptz not null default now(),
  approved_at timestamptz,
  paid_at timestamptz,
  constraint payroll_run_date_order check (period_end >= period_start),
  constraint payroll_run_period_unique unique (branch_id, period_start, period_end),
  constraint payroll_run_id_branch_unique unique (id, branch_id),
  constraint payroll_run_admin_branch_fk
    foreign key (generated_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.payroll_item (
  id uuid primary key default gen_random_uuid(),
  payroll_run_id uuid not null,
  branch_id uuid not null,
  employee_id uuid not null,
  days_present numeric(6, 2) not null default 0 check (days_present >= 0),
  days_absent numeric(6, 2) not null default 0 check (days_absent >= 0),
  late_minutes integer not null default 0 check (late_minutes >= 0),
  regular_gross numeric(12, 2) not null default 0 check (regular_gross >= 0),
  late_deduction numeric(12, 2) not null default 0 check (late_deduction >= 0),
  other_earnings numeric(12, 2) not null default 0 check (other_earnings >= 0),
  other_deductions numeric(12, 2) not null default 0 check (other_deductions >= 0),
  net_pay numeric(12, 2) generated always as (
    round(regular_gross - late_deduction + other_earnings - other_deductions, 2)
  ) stored,
  created_at timestamptz not null default now(),
  constraint payroll_item_employee_per_run unique (payroll_run_id, employee_id),
  constraint payroll_item_run_branch_fk
    foreign key (payroll_run_id, branch_id)
    references public.payroll_run (id, branch_id) on delete cascade,
  constraint payroll_item_employee_branch_fk
    foreign key (employee_id, branch_id)
    references public.employee (id, branch_id) on delete restrict
);

alter table public.payroll_run enable row level security;
alter table public.payroll_item enable row level security;
revoke all on table public.payroll_run from public, anon, authenticated;
revoke all on table public.payroll_item from public, anon, authenticated;

create table if not exists public.branch_weekly_payroll_snapshot (
  branch_id uuid not null references public.branch(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  created_by_branch_admin_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (branch_id, period_start),
  constraint branch_weekly_payroll_snapshot_dates check (
    period_end >= period_start and period_end <= period_start + 6
  ),
  foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create table if not exists public.branch_weekly_payroll_snapshot_item (
  branch_id uuid not null,
  period_start date not null,
  employee_code text not null,
  employee_name text not null,
  employee_position text not null,
  present_days numeric(6, 2) not null default 0 check (present_days >= 0),
  late_days integer not null default 0 check (late_days >= 0),
  absent_days integer not null default 0 check (absent_days >= 0),
  weekly_gross numeric(12, 2) not null default 0 check (weekly_gross >= 0),
  sss numeric(12, 2) not null default 0 check (sss >= 0),
  philhealth numeric(12, 2) not null default 0 check (philhealth >= 0),
  pagibig numeric(12, 2) not null default 0 check (pagibig >= 0),
  cash_advance_deduction numeric(12, 2) not null default 0 check (cash_advance_deduction >= 0),
  hdmf_loan_deduction numeric(12, 2) not null default 0 check (hdmf_loan_deduction >= 0),
  undertime_deduction numeric(12, 2) not null default 0 check (undertime_deduction >= 0),
  other_deduction numeric(12, 2) not null default 0 check (other_deduction >= 0),
  holiday_regular_pay numeric(12, 2) not null default 0 check (holiday_regular_pay >= 0),
  overtime_pay numeric(12, 2) not null default 0 check (overtime_pay >= 0),
  special_nonworking_holiday_pay numeric(12, 2) not null default 0
    check (special_nonworking_holiday_pay >= 0),
  net_pay numeric(12, 2) not null,
  primary key (branch_id, period_start, employee_code),
  foreign key (branch_id, period_start)
    references public.branch_weekly_payroll_snapshot (branch_id, period_start)
    on delete cascade
);

alter table public.branch_weekly_payroll_snapshot enable row level security;
alter table public.branch_weekly_payroll_snapshot_item enable row level security;
revoke all on table public.branch_weekly_payroll_snapshot from public, anon, authenticated;
revoke all on table public.branch_weekly_payroll_snapshot_item from public, anon, authenticated;

commit;

-- AUTHENTICATION RPC DEFINITIONS (full source; separate migration):
--   supabase/employee_app_authentication.sql
--
-- TABLE/FEATURE SOURCE MIGRATIONS:
--   supabase/tafi_complete_schema.sql
--   supabase/super_admin_employee_accounts.sql
--   supabase/super_admin_standalone_employee_accounts.sql
--   supabase/tafi_admin_other_addition_pay.sql
supabase/tafi_admin_other_deductions.sql
--   supabase/branch_employee_contributions.sql
--   supabase/branch_employee_leave_credits.sql
--   supabase/branch_employee_filed_leave_requests.sql
--   supabase/attendance_sick_emergency_leave.sql
--   supabase/branch_employee_overtime_hours.sql
--   supabase/branch_employee_holiday_pay.sql
--   supabase/branch_employee_other_deductions.sql
