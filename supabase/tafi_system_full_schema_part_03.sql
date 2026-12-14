-- TAFI SYSTEM SUPABASE SCHEMA - PART 03 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_management.sql =====
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.branch (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  location text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.branch_admin (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null unique references public.branch(id) on delete cascade,
  name text not null,
  email text not null,
  password_hash text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.branch_admin_session (
  session_token uuid primary key,
  branch_admin_id uuid not null references public.branch_admin(id) on delete cascade,
  expires_at timestamptz not null default (now() + interval '12 hours'),
  created_at timestamptz not null default now()
);

create index if not exists branch_admin_session_expiry_idx
  on public.branch_admin_session (expires_at);

create unique index if not exists branch_admin_email_lower_idx
  on public.branch_admin (lower(email));

alter table public.branch enable row level security;
alter table public.branch_admin enable row level security;
alter table public.branch_admin_session enable row level security;
revoke all on table public.branch from public, anon, authenticated;
revoke all on table public.branch_admin from public, anon, authenticated;
revoke all on table public.branch_admin_session from public, anon, authenticated;

create or replace function public.super_admin_list_branches(
  p_super_admin_email text,
  p_super_admin_password text
)
returns table (
  branch_id uuid,
  branch_name text,
  branch_location text,
  created_at timestamptz,
  admin_name text,
  admin_email text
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
  select b.id, b.name, b.location, b.created_at, ba.name, ba.email
  from public.branch as b
  left join public.branch_admin as ba on ba.branch_id = b.id
  order by b.created_at desc;
end;
$$;

create or replace function public.super_admin_create_branch(
  p_super_admin_email text,
  p_super_admin_password text,
  p_branch_name text,
  p_branch_location text,
  p_admin_name text,
  p_admin_email text,
  p_admin_password text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  new_branch_id uuid;
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(p_super_admin_password, account.password_hash)
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if nullif(trim(p_branch_name), '') is null
    or nullif(trim(p_admin_name), '') is null
    or nullif(trim(p_admin_email), '') is null
    or nullif(p_admin_password, '') is null then
    raise exception 'Branch name, branch admin name, email, and password are required';
  end if;

  if length(p_admin_password) < 8 then
    raise exception 'Branch admin password must be at least 8 characters';
  end if;

  insert into public.branch (name, location)
  values (trim(p_branch_name), coalesce(trim(p_branch_location), ''))
  returning id into new_branch_id;

  insert into public.branch_admin (branch_id, name, email, password_hash)
  values (
    new_branch_id,
    trim(p_admin_name),
    lower(trim(p_admin_email)),
    extensions.crypt(p_admin_password, extensions.gen_salt('bf'))
  );

  return new_branch_id;
end;
$$;

drop function if exists public.branch_admin_login(text, text);

create function public.branch_admin_login(p_email text, p_password text)
returns table (
  admin_id uuid,
  admin_name text,
  branch_id uuid,
  branch_name text,
  branch_location text,
  admin_email text,
  session_token uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin record;
  v_session_token uuid;
begin
  select ba.id as admin_id, ba.name as admin_name, b.id as branch_id,
    b.name as branch_name, b.location as branch_location, ba.email as admin_email
  into v_admin
  from public.branch_admin as ba
  join public.branch as b on b.id = ba.branch_id
  where lower(ba.email) = lower(trim(p_email))
    and ba.password_hash = extensions.crypt(p_password, ba.password_hash)
  limit 1;

  if not found then
    return;
  end if;

  delete from public.branch_admin_session where expires_at <= now();

  v_session_token := gen_random_uuid();
  insert into public.branch_admin_session (session_token, branch_admin_id)
  values (v_session_token, v_admin.admin_id);

  return query
  select v_admin.admin_id, v_admin.admin_name, v_admin.branch_id,
    v_admin.branch_name, v_admin.branch_location, v_admin.admin_email,
    v_session_token;
end;
$$;

revoke all on function public.super_admin_list_branches(text, text) from public;
revoke all on function public.super_admin_create_branch(text, text, text, text, text, text, text) from public;
revoke all on function public.branch_admin_login(text, text) from public;
grant execute on function public.super_admin_list_branches(text, text) to anon, authenticated;
grant execute on function public.super_admin_create_branch(text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.branch_admin_login(text, text) to anon, authenticated;
-- ===== SOURCE MIGRATION: super_admin_employee_accounts.sql =====
begin;

-- Run after tafi_complete_schema.sql.
-- Employee names are read from public.employee to avoid duplicating profile data.
create table if not exists public.employee_account (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null unique
    references public.employee(id) on delete cascade,
  email text not null,
  password_hash text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  password_updated_at timestamptz not null default now()
);

create unique index if not exists employee_account_email_lower_idx
  on public.employee_account (lower(email));

alter table public.employee_account enable row level security;
revoke all on table public.employee_account from public, anon, authenticated;

create or replace function public.super_admin_list_employee_staff(
  p_super_admin_email text,
  p_super_admin_password text
)
returns table (
  employee_id uuid,
  employee_code text,
  employee_name text,
  branch_name text,
  employment_status text,
  account_id uuid,
  account_email text,
  account_created_at timestamptz,
  password_updated_at timestamptz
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
      and account.password_hash = extensions.crypt(
        p_super_admin_password,
        account.password_hash
      )
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  return query
  select employee.id,
    employee.employee_code,
    employee.name,
    branch.name,
    employee.employment_status,
    employee_account.id,
    employee_account.email,
    employee_account.created_at,
    employee_account.password_updated_at
  from public.employee as employee
  join public.branch as branch on branch.id = employee.branch_id
  left join public.employee_account as employee_account
    on employee_account.employee_id = employee.id
  order by branch.name, employee.name, employee.employee_code;
end;
$$;

create or replace function public.super_admin_save_employee_account(
  p_super_admin_email text,
  p_super_admin_password text,
  p_employee_id uuid,
  p_account_email text,
  p_new_password text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account_id uuid;
  v_email text := lower(trim(p_account_email));
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(
        p_super_admin_password,
        account.password_hash
      )
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if p_employee_id is null or not exists (
    select 1 from public.employee as employee where employee.id = p_employee_id
  ) then
    raise exception 'Employee was not found';
  end if;

  if nullif(v_email, '') is null
    or length(v_email) > 254
    or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Enter a valid employee account email';
  end if;

  select employee_account.id
  into v_account_id
  from public.employee_account as employee_account
  where employee_account.employee_id = p_employee_id
  for update;

  if v_account_id is null then
    if p_new_password is null or length(trim(p_new_password)) < 8 then
      raise exception 'A password of at least 8 characters is required to create the account';
    end if;

    insert into public.employee_account (
      employee_id,
      email,
      password_hash
    )
    values (
      p_employee_id,
      v_email,
      extensions.crypt(p_new_password, extensions.gen_salt('bf'))
    )
    returning id into v_account_id;
  else
    if p_new_password is not null and length(trim(p_new_password)) < 8 then
      raise exception 'A new password must be at least 8 characters';
    end if;

    update public.employee_account as employee_account
    set email = v_email,
      password_hash = case
        when p_new_password is null then employee_account.password_hash
        else extensions.crypt(p_new_password, extensions.gen_salt('bf'))
      end,
      password_updated_at = case
        when p_new_password is null then employee_account.password_updated_at
        else now()
      end,
      updated_at = now()
    where employee_account.id = v_account_id;
  end if;

  return v_account_id;
end;
$$;

revoke all on function public.super_admin_list_employee_staff(text, text) from public;
revoke all on function public.super_admin_save_employee_account(text, text, uuid, text, text) from public;
grant execute on function public.super_admin_list_employee_staff(text, text) to anon, authenticated;
grant execute on function public.super_admin_save_employee_account(text, text, uuid, text, text) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_employee_status_date.sql =====
begin;

alter table public.employee
  add column if not exists employment_status_date date;

drop function if exists public.tafi_admin_list_employees(uuid);

create function public.tafi_admin_list_employees(p_session_token uuid)
returns table (
  employee_id uuid,
  branch_id uuid,
  branch_name text,
  employee_code text,
  employee_name text,
  employee_position text,
  employment_status text,
  employment_status_date date,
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
    select 1 from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  return query
  select employee.id, employee.branch_id, branch.name, employee.employee_code,
    employee.name, employee.position, employee.employment_status,
    employee.employment_status_date, employee.email, employee.phone,
    employee.emergency_contact_name, employee.emergency_contact_number,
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

drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text, text
);
drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text, text, date
);

create function public.tafi_admin_update_employee_profile(
  p_session_token uuid,
  p_employee_id uuid,
  p_address text,
  p_gender text,
  p_civil_status text,
  p_birthday date,
  p_email text,
  p_phone text,
  p_hire_date date,
  p_probationary_start_date date,
  p_regular_start_date date,
  p_tin_number text,
  p_sss_number text,
  p_pagibig_number text,
  p_philhealth_number text,
  p_employment_classification text,
  p_emergency_contact_name text,
  p_emergency_contact_number text,
  p_emergency_contact_relationship text,
  p_place_of_birth text,
  p_employment_status text,
  p_employment_status_date date
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_employee_id is null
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
    raise exception 'Enter a valid employee profile and employment stage dates in chronological order';
  end if;

  if p_employment_status_date is not null
    and p_employment_status_date > current_date then
    raise exception 'Employee status date cannot be in the future';
  end if;

  if p_gender is not null and p_gender not in ('Male', 'Female', 'Other', 'Prefer not to say') then
    raise exception 'Select a valid gender option';
  end if;

  if p_civil_status is not null
    and p_civil_status not in ('Single', 'Married', 'Widowed', 'Separated') then
    raise exception 'Select a valid civil status';
  end if;

  if p_emergency_contact_relationship is not null
    and p_emergency_contact_relationship not in ('Parents', 'Guardian', 'Sibling', 'Child', 'Relatives', 'Spouse') then
    raise exception 'Select a valid emergency contact relationship';
  end if;

  if p_employment_status is null or p_employment_status not in (
    'active', 'resign', 'awol', 'terminated', 'suspended', 'inactive'
  ) then
    raise exception 'Select a valid employee status';
  end if;

  update public.employee
  set address = nullif(trim(p_address), ''),
    gender = p_gender,
    civil_status = p_civil_status,
    birthday = p_birthday,
    email = nullif(trim(p_email), ''),
    phone = nullif(trim(p_phone), ''),
    place_of_birth = nullif(trim(p_place_of_birth), ''),
    emergency_contact_name = nullif(trim(p_emergency_contact_name), ''),
    emergency_contact_number = nullif(trim(p_emergency_contact_number), ''),
    emergency_contact_relationship = nullif(trim(p_emergency_contact_relationship), ''),
    hire_date = p_hire_date,
    probationary_start_date = p_probationary_start_date,
    regular_start_date = p_regular_start_date,
    tin_number = nullif(trim(p_tin_number), ''),
    sss_number = nullif(trim(p_sss_number), ''),
    pagibig_number = nullif(trim(p_pagibig_number), ''),
    philhealth_number = nullif(trim(p_philhealth_number), ''),
    employment_classification = p_employment_classification,
    employment_status = p_employment_status,
    employment_status_date = p_employment_status_date,
    updated_at = now()
  where id = p_employee_id;

  if not found then
    raise exception 'Employee was not found';
  end if;

  return true;
end;
$$;

revoke all on function public.tafi_admin_list_employees(uuid) from public;
revoke all on function public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text, text, date
) from public;

grant execute on function public.tafi_admin_list_employees(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text, text, date
) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: branch_admin_edit_same_day_cash_advance.sql =====
-- Run after branch_employee_contributions.sql.
begin;

do $$
begin
  if to_regclass('public.branch_admin_session') is null
    or to_regclass('public.branch_admin') is null
    or to_regclass('public.branch_employee_cash_advance_loan') is null
    or to_regclass('public.branch_employee_cash_advance_payment') is null then
    raise exception 'Install Branch Admin sessions and cash advance tables first.';
  end if;
end;
$$;

create or replace function public.branch_admin_update_cash_advance_loan_amount(
  p_session_token uuid,
  p_advance_id uuid,
  p_advance_amount numeric
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_amount_paid numeric;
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

  if p_advance_amount is null
    or p_advance_amount <= 0
    or p_advance_amount > 9999999999.99
    or p_advance_amount <> round(p_advance_amount, 2) then
    raise exception 'Cash advance amount must be greater than zero and have no more than two decimal places.';
  end if;

  perform 1
  from public.branch_employee_cash_advance_loan as loan
  where loan.id = p_advance_id
    and loan.branch_id = v_branch_id
    and loan.advance_date <= (now() at time zone 'Asia/Manila')::date
    and loan.advance_date >= (now() at time zone 'Asia/Manila')::date - 3
  for update;

  if not found then
    raise exception 'Cash advance amounts can only be edited within three days of the cash advance date.';
  end if;

  select coalesce(sum(payment.amount), 0)
  into v_amount_paid
  from public.branch_employee_cash_advance_payment as payment
  where payment.advance_id = p_advance_id
    and payment.branch_id = v_branch_id;

  if p_advance_amount < v_amount_paid then
    raise exception 'Cash advance amount cannot be less than the repayments already entered.';
  end if;

  update public.branch_employee_cash_advance_loan as loan
  set advance_amount = p_advance_amount
  where loan.id = p_advance_id
    and loan.branch_id = v_branch_id;
end;
$$;

revoke all on function public.branch_admin_update_cash_advance_loan_amount(uuid, uuid, numeric)
  from public, anon, authenticated;
grant execute on function public.branch_admin_update_cash_advance_loan_amount(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_admin_refund_summary.sql =====
-- Run after branch_management.sql.
begin;

create table if not exists public.refund_summary (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null default ((now() at time zone 'Asia/Manila')::date),
  refund_replacement text not null,
  refund_replacement_slip_no text not null,
  qty integer not null check (qty > 0),
  replacement_item text not null,
  total_refund numeric(14, 2) not null check (total_refund >= 0),
  reason_for_refund_replacement text not null check (
    reason_for_refund_replacement in (
      'Spoiled / Expired',
      'Undercooked / Overcooked / Off-flavor',
      'Customer Change Mind',
      'Wrong Order'
    )
  ),
  remarks text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists refund_summary_branch_date_idx
  on public.refund_summary (branch_id, "date" desc, created_at desc);

alter table public.refund_summary enable row level security;
revoke all on table public.refund_summary from public, anon, authenticated;

create or replace function public.branch_admin_create_refund_summary(
  p_session_token uuid,
  p_date date,
  p_refund_replacement text,
  p_refund_replacement_slip_no text,
  p_qty integer,
  p_replacement_item text,
  p_total_refund numeric,
  p_reason_for_refund_replacement text,
  p_remarks text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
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

  if p_date is null then
    raise exception 'Select a date for the refund or replacement.';
  end if;
  if nullif(btrim(p_refund_replacement), '') is null
    or nullif(btrim(p_refund_replacement_slip_no), '') is null
    or nullif(btrim(p_replacement_item), '') is null then
    raise exception 'Refund / Replacement, Slip No., and Replacement Item are required.';
  end if;
  if p_qty is null or p_qty <= 0 then
    raise exception 'Quantity must be a whole number greater than zero.';
  end if;
  if p_total_refund is null or p_total_refund < 0
    or p_total_refund::text in ('NaN', 'Infinity', '-Infinity')
    or p_total_refund <> round(p_total_refund, 2) then
    raise exception 'Total Refund must be a valid amount with no more than two decimal places.';
  end if;
  if p_reason_for_refund_replacement is null
    or p_reason_for_refund_replacement not in (
      'Spoiled / Expired',
      'Undercooked / Overcooked / Off-flavor',
      'Customer Change Mind',
      'Wrong Order'
    ) then
    raise exception 'Select a valid refund or replacement reason.';
  end if;

  insert into public.refund_summary (
    branch_id,
    "date",
    refund_replacement,
    refund_replacement_slip_no,
    qty,
    replacement_item,
    total_refund,
    reason_for_refund_replacement,
    remarks
  )
  values (
    v_branch_id,
    p_date,
    btrim(p_refund_replacement),
    btrim(p_refund_replacement_slip_no),
    p_qty,
    btrim(p_replacement_item),
    p_total_refund,
    p_reason_for_refund_replacement,
    coalesce(btrim(p_remarks), '')
  )
  returning id into v_entry_id;

  return v_entry_id;
end;
$$;

create or replace function public.branch_admin_update_refund_summary(
  p_session_token uuid,
  p_entry_id uuid,
  p_date date,
  p_refund_replacement text,
  p_refund_replacement_slip_no text,
  p_qty integer,
  p_replacement_item text,
  p_total_refund numeric,
  p_reason_for_refund_replacement text,
  p_remarks text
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
  if p_entry_id is null or p_date is null then
    raise exception 'A valid refund / replacement entry and date are required.';
  end if;
  if nullif(btrim(p_refund_replacement), '') is null
    or nullif(btrim(p_refund_replacement_slip_no), '') is null
    or nullif(btrim(p_replacement_item), '') is null then
    raise exception 'Refund / Replacement, Slip No., and Replacement Item are required.';
  end if;
  if p_qty is null or p_qty <= 0 then
    raise exception 'Quantity must be a whole number greater than zero.';
  end if;
  if p_total_refund is null or p_total_refund < 0
    or p_total_refund::text in ('NaN', 'Infinity', '-Infinity')
    or p_total_refund <> round(p_total_refund, 2) then
    raise exception 'Total Refund must be a valid amount with no more than two decimal places.';
  end if;
  if p_reason_for_refund_replacement is null
    or p_reason_for_refund_replacement not in (
      'Spoiled / Expired',
      'Undercooked / Overcooked / Off-flavor',
      'Customer Change Mind',
      'Wrong Order'
    ) then
    raise exception 'Select a valid refund or replacement reason.';
  end if;

  update public.refund_summary as entry
  set "date" = p_date,
      refund_replacement = btrim(p_refund_replacement),
      refund_replacement_slip_no = btrim(p_refund_replacement_slip_no),
      qty = p_qty,
      replacement_item = btrim(p_replacement_item),
      total_refund = p_total_refund,
      reason_for_refund_replacement = p_reason_for_refund_replacement,
      remarks = coalesce(btrim(p_remarks), '')
  where entry.id = p_entry_id
    and entry.branch_id = v_branch_id;

  if not found then
    raise exception 'Refund / replacement entry was not found for this branch.';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_delete_refund_summary(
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
    raise exception 'A refund / replacement entry is required.';
  end if;

  delete from public.refund_summary as entry
  where entry.id = p_entry_id
    and entry.branch_id = v_branch_id;

  if not found then
    raise exception 'Refund / replacement entry was not found for this branch.';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_list_refund_summary(
  p_session_token uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
  "date" date,
  refund_replacement text,
  refund_replacement_slip_no text,
  qty integer,
  replacement_item text,
  total_refund numeric,
  reason_for_refund_replacement text,
  remarks text,
  created_at timestamptz
)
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
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid refund summary page range.';
  end if;

  return query
  select entry.id,
         entry."date",
         entry.refund_replacement,
         entry.refund_replacement_slip_no,
         entry.qty,
         entry.replacement_item,
         entry.total_refund,
         entry.reason_for_refund_replacement,
         entry.remarks,
         entry.created_at
  from public.refund_summary as entry
  where entry.branch_id = v_branch_id
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

revoke all on function public.branch_admin_create_refund_summary(
  uuid, date, text, text, integer, text, numeric, text, text
) from public;
revoke all on function public.branch_admin_update_refund_summary(
  uuid, uuid, date, text, text, integer, text, numeric, text, text
) from public;
revoke all on function public.branch_admin_delete_refund_summary(uuid, uuid) from public;
revoke all on function public.branch_admin_list_refund_summary(uuid, integer, integer) from public;

grant execute on function public.branch_admin_create_refund_summary(
  uuid, date, text, text, integer, text, numeric, text, text
) to anon, authenticated;
grant execute on function public.branch_admin_update_refund_summary(
  uuid, uuid, date, text, text, integer, text, numeric, text, text
) to anon, authenticated;
grant execute on function public.branch_admin_delete_refund_summary(uuid, uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_list_refund_summary(uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_cdj.sql =====
-- Run after branch_management.sql.
begin;

create table if not exists public.branch_cdj (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null default ((now() at time zone 'Asia/Manila')::date),
  ref_no text not null default '',
  disbursement_voucher_no text not null default '',
  description text not null,
  account_titles text not null,
  payee_supplier text not null,
  tin text not null default '',
  cash numeric(14, 2) not null default 0 check (cash >= 0),
  bank_transfer numeric(14, 2) not null default 0 check (bank_transfer >= 0),
  gcash numeric(14, 2) not null default 0 check (gcash >= 0),
  cwt numeric(14, 2) not null default 0 check (cwt >= 0),
  total numeric(14, 2) generated always as (cash + bank_transfer + gcash + cwt) stored,
  created_at timestamptz not null default now()
);

create index if not exists branch_cdj_branch_date_idx
  on public.branch_cdj (branch_id, "date" desc, created_at desc);

alter table public.branch_cdj enable row level security;
revoke all on table public.branch_cdj from public, anon, authenticated;

create or replace function public.branch_admin_create_cdj_entry(
  p_session_token uuid,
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
  v_entry_id uuid;
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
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

  insert into public.branch_cdj (
    branch_id,
    ref_no,
    disbursement_voucher_no,
    description,
    account_titles,
    payee_supplier,
    tin,
    cash,
    bank_transfer,
    gcash,
    cwt
  )
  values (
    v_branch_id,
    coalesce(btrim(p_ref_no), ''),
    coalesce(btrim(p_disbursement_voucher_no), ''),
    btrim(p_description),
    btrim(p_account_titles),
    btrim(p_payee_supplier),
    coalesce(btrim(p_tin), ''),
    v_cash,
    v_bank_transfer,
    v_gcash,
    v_cwt
  )
  returning id into v_entry_id;

  return v_entry_id;
end;
$$;

create or replace function public.branch_admin_list_cdj_entries(
  p_session_token uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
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

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid journal page range';
  end if;

  return query
  select entry.id,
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
  where entry.branch_id = v_branch_id
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

revoke all on function public.branch_admin_create_cdj_entry(
  uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public;
revoke all on function public.branch_admin_list_cdj_entries(uuid, integer, integer) from public;

grant execute on function public.branch_admin_create_cdj_entry(
  uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;
grant execute on function public.branch_admin_list_cdj_entries(uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: branch_crj_receipts_upload.sql =====
begin;

-- Run after branch_management.sql.
create table if not exists public.branch_crj_receipt_upload (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  receipt_date date not null,
  file_name text not null,
  content_type text not null,
  image_data bytea not null check (octet_length(image_data) between 1 and 20971520),
  uploaded_by_branch_admin_id uuid references public.branch_admin(id) on delete set null,
  uploaded_at timestamptz not null default now()
);

create index if not exists branch_crj_receipt_upload_branch_date_idx
  on public.branch_crj_receipt_upload (branch_id, receipt_date desc, uploaded_at desc);

alter table public.branch_crj_receipt_upload enable row level security;
revoke all on table public.branch_crj_receipt_upload from public, anon, authenticated;

create or replace function public.branch_admin_list_crj_receipt_uploads(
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
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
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

create or replace function public.branch_admin_upload_crj_receipt_image(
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
  v_branch_admin_id uuid;
  v_branch_id uuid;
  v_image_data bytea;
  v_receipt_id uuid;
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
  if p_receipt_date is null then
    raise exception 'Select the receipt date';
  end if;
  if nullif(trim(p_file_name), '') is null or length(trim(p_file_name)) > 255 then
    raise exception 'Image file name must be between 1 and 255 characters';
  end if;
  if p_content_type is null or p_content_type not in ('image/jpeg', 'image/png', 'image/webp') then
    raise exception 'Upload a JPEG, PNG, or WebP image';
  end if;
  if p_file_base64 is null or length(p_file_base64) = 0 or length(p_file_base64) > 27962028 then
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
    uploaded_by_branch_admin_id
  )
  values (
    v_branch_id,
    p_receipt_date,
    trim(p_file_name),
    p_content_type,
    v_image_data,
    v_branch_admin_id
  )
  returning id into v_receipt_id;

  return v_receipt_id;
end;
$$;

create or replace function public.branch_admin_get_crj_receipt_image(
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

revoke all on function public.branch_admin_list_crj_receipt_uploads(uuid, integer, integer) from public;
revoke all on function public.branch_admin_upload_crj_receipt_image(uuid, date, text, text, text) from public;
revoke all on function public.branch_admin_get_crj_receipt_image(uuid, uuid) from public;

grant execute on function public.branch_admin_list_crj_receipt_uploads(uuid, integer, integer) to anon, authenticated;
grant execute on function public.branch_admin_upload_crj_receipt_image(uuid, date, text, text, text) to anon, authenticated;
grant execute on function public.branch_admin_get_crj_receipt_image(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_employee_attendance_shifts.sql =====
begin;

-- Run after branch_employee_contributions.sql.
drop function if exists public.branch_admin_list_attendance_history(uuid, integer, integer);

create function public.branch_admin_list_attendance_history(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  employee_code text,
  employee_name text,
  employee_position text,
  attendance_date date,
  shift text,
  status text,
  late_minutes integer,
  daily_rate_snapshot numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'History page offset and limit are invalid';
  end if;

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

  return query
  select employee.employee_code,
         employee.name,
         employee.position,
         attendance.attendance_date,
         attendance.shift,
         attendance.status,
         attendance.late_minutes,
         attendance.daily_rate_snapshot
  from public.employee_attendance as attendance
  join public.employee as employee
    on employee.id = attendance.employee_id
  where employee.branch_id = v_branch_id
  order by attendance.attendance_date desc, employee.name, employee.employee_code
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.branch_admin_list_attendance_history(uuid, integer, integer) from public;
grant execute on function public.branch_admin_list_attendance_history(uuid, integer, integer) to anon, authenticated;

commit;
