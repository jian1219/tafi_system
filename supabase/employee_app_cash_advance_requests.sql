begin;

-- Run after TAFI Admin, employee-account, and employee-app data-access
-- migrations. This stores employee-submitted CA requests separately from
-- released cash-advance loans and payroll repayments.

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch_employee_cash_advance_loan') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply TAFI Admin, employee account, employee app data-access, and cash advance migrations first';
  end if;

  if to_regprocedure('public.tafi_admin_create_cash_advance_loan(uuid,uuid,text,date,numeric)') is null then
    raise exception 'Apply the TAFI Admin cash advance migration first';
  end if;
end;
$$;

create table if not exists public.employee_app_cash_advance_request (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null
    references public.employee(id) on delete restrict,
  payee text not null
    check (char_length(trim(payee)) between 1 and 150),
  advance_date date not null,
  release_date date,
  ca_no text not null
    check (char_length(trim(ca_no)) between 1 and 100),
  department text not null
    check (char_length(trim(department)) between 1 and 100),
  amount numeric(12, 2) not null
    check (amount > 0),
  purpose text not null
    check (char_length(trim(purpose)) between 1 and 2000),
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_app_cash_advance_request_release_date_check
    check (release_date is null or release_date >= advance_date)
);

alter table public.employee_app_cash_advance_request
  add column if not exists updated_at timestamptz not null default now();

alter table public.employee_app_cash_advance_request
  add column if not exists status text not null default 'pending';

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.employee_app_cash_advance_request'::regclass
      and conname = 'employee_app_cash_advance_request_status_check'
  ) then
    alter table public.employee_app_cash_advance_request
      add constraint employee_app_cash_advance_request_status_check
      check (status in ('pending', 'approved', 'cancelled'));
  end if;
end;
$$;

alter table public.employee_app_cash_advance_request
  add column if not exists approved_cash_advance_loan_id uuid
    references public.branch_employee_cash_advance_loan(id);

create unique index if not exists employee_app_cash_advance_request_approved_loan_uidx
  on public.employee_app_cash_advance_request (approved_cash_advance_loan_id)
  where approved_cash_advance_loan_id is not null;

create index if not exists employee_app_cash_advance_request_employee_date_idx
  on public.employee_app_cash_advance_request (employee_id, submitted_at desc);

alter table public.employee_app_cash_advance_request enable row level security;
revoke all on table public.employee_app_cash_advance_request
  from public, anon, authenticated;

create or replace function public.employee_app_submit_cash_advance_request(
  p_session_token uuid,
  p_payee text,
  p_advance_date date,
  p_ca_no text,
  p_department text,
  p_amount numeric,
  p_purpose text,
  p_release_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_request_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if nullif(trim(p_payee), '') is null
    or char_length(trim(p_payee)) > 150 then
    raise exception 'Payee must be between 1 and 150 characters';
  end if;

  if p_advance_date is null then
    raise exception 'Date of advance is required';
  end if;

  if nullif(trim(p_ca_no), '') is null
    or char_length(trim(p_ca_no)) > 100 then
    raise exception 'CA No must be between 1 and 100 characters';
  end if;

  if nullif(trim(p_department), '') is null
    or char_length(trim(p_department)) > 100 then
    raise exception 'Department must be between 1 and 100 characters';
  end if;

  if p_amount is null or p_amount <= 0 or p_amount > 9999999999.99 then
    raise exception 'Amount must be greater than zero and within the supported limit';
  end if;

  if nullif(trim(p_purpose), '') is null
    or char_length(trim(p_purpose)) > 2000 then
    raise exception 'Purpose must be between 1 and 2,000 characters';
  end if;

  if p_release_date is not null and p_release_date < p_advance_date then
    raise exception 'Release date cannot be before the date of advance';
  end if;

  insert into public.employee_app_cash_advance_request (
    employee_id,
    payee,
    advance_date,
    release_date,
    ca_no,
    department,
    amount,
    purpose
  )
  values (
    v_employee_id,
    trim(p_payee),
    p_advance_date,
    p_release_date,
    trim(p_ca_no),
    trim(p_department),
    p_amount,
    trim(p_purpose)
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

drop function if exists public.tafi_admin_list_employee_cash_advance_requests(uuid, uuid);

create function public.tafi_admin_list_employee_cash_advance_requests(
  p_session_token uuid,
  p_employee_account_id uuid
)
returns table (
  request_id uuid,
  employee_id uuid,
  payee text,
  advance_date date,
  release_date date,
  ca_no text,
  department text,
  amount numeric,
  purpose text,
  submitted_at timestamptz,
  status text,
  approved_cash_advance_loan_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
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

  if p_employee_account_id is null then
    raise exception 'Select an employee account';
  end if;

  select account.employee_id
  into v_employee_id
  from public.employee_account as account
  where account.id = p_employee_account_id
    and account.employee_id is not null;

  if not found then
    raise exception 'The selected account is not linked to an employee';
  end if;

  return query
  select request.id,
    request.employee_id,
    request.payee,
    request.advance_date,
    request.release_date,
    request.ca_no,
    request.department,
    request.amount,
    request.purpose,
    request.submitted_at,
    request.status,
    request.approved_cash_advance_loan_id
  from public.employee_app_cash_advance_request as request
  where request.employee_id = v_employee_id
  order by request.submitted_at desc, request.id desc;
end;
$$;

drop function if exists public.tafi_admin_update_employee_cash_advance_request(
  uuid, uuid, text, date, text, text, numeric, text, date
);

create or replace function public.tafi_admin_update_employee_cash_advance_request(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_request_id uuid,
  p_payee text,
  p_advance_date date,
  p_ca_no text,
  p_department text,
  p_amount numeric,
  p_purpose text,
  p_release_date date default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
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

  if p_request_id is null then
    raise exception 'Select a cash advance request to update';
  end if;

  select account.employee_id
  into v_employee_id
  from public.employee_account as account
  where account.id = p_employee_account_id
    and account.employee_id is not null;

  if not found then
    raise exception 'The selected account is not linked to an employee';
  end if;

  if nullif(trim(p_payee), '') is null
    or char_length(trim(p_payee)) > 150 then
    raise exception 'Payee must be between 1 and 150 characters';
  end if;

  if p_advance_date is null then
    raise exception 'Date of advance is required';
  end if;

  if nullif(trim(p_ca_no), '') is null
    or char_length(trim(p_ca_no)) > 100 then
    raise exception 'CA No must be between 1 and 100 characters';
  end if;

  if nullif(trim(p_department), '') is null
    or char_length(trim(p_department)) > 100 then
    raise exception 'Department must be between 1 and 100 characters';
  end if;

  if p_amount is null or p_amount <= 0 or p_amount > 9999999999.99 then
    raise exception 'Amount must be greater than zero and within the supported limit';
  end if;

  if nullif(trim(p_purpose), '') is null
    or char_length(trim(p_purpose)) > 2000 then
    raise exception 'Purpose must be between 1 and 2,000 characters';
  end if;

  if p_release_date is not null and p_release_date < p_advance_date then
    raise exception 'Release date cannot be before the date of advance';
  end if;

  update public.employee_app_cash_advance_request as request
  set payee = trim(p_payee),
    advance_date = p_advance_date,
    release_date = p_release_date,
    ca_no = trim(p_ca_no),
    department = trim(p_department),
    amount = p_amount,
    purpose = trim(p_purpose),
    updated_at = now()
  where request.id = p_request_id
    and request.employee_id = v_employee_id
    and request.status = 'pending';

  if not found then
    raise exception 'Cash advance request was not found or is no longer pending';
  end if;

  return true;
end;
$$;

create or replace function public.tafi_admin_resolve_employee_cash_advance_request(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_request_id uuid,
  p_action text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_branch_id uuid;
  v_employee_code text;
  v_advance_date date;
  v_amount numeric;
  v_status text;
  v_loan_id uuid;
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

  if p_action is null or p_action not in ('approve', 'cancel') then
    raise exception 'Action must be approve or cancel';
  end if;

  select account.employee_id
  into v_employee_id
  from public.employee_account as account
  where account.id = p_employee_account_id
    and account.employee_id is not null;

  if not found then
    raise exception 'The selected account is not linked to an employee';
  end if;

  select request.status,
    employee.branch_id,
    employee.employee_code,
    request.advance_date,
    request.amount
  into v_status,
    v_branch_id,
    v_employee_code,
    v_advance_date,
    v_amount
  from public.employee_app_cash_advance_request as request
  join public.employee as employee
    on employee.id = request.employee_id
  where request.id = p_request_id
    and request.employee_id = v_employee_id
  for update of request;

  if not found then
    raise exception 'Cash advance request was not found for the selected employee';
  end if;

  if v_status <> 'pending' then
    raise exception 'Only pending cash advance requests can be approved or canceled';
  end if;

  if p_action = 'approve' then
    v_loan_id := public.tafi_admin_create_cash_advance_loan(
      p_session_token,
      v_branch_id,
      v_employee_code,
      v_advance_date,
      v_amount
    );

    update public.employee_app_cash_advance_request as request
    set status = 'approved',
      approved_cash_advance_loan_id = v_loan_id,
      updated_at = now()
    where request.id = p_request_id
      and request.employee_id = v_employee_id
      and request.status = 'pending';

    if not found then
      raise exception 'Cash advance request is no longer pending';
    end if;

    return v_loan_id;
  end if;

  update public.employee_app_cash_advance_request as request
  set status = 'cancelled',
    updated_at = now()
  where request.id = p_request_id
    and request.employee_id = v_employee_id
    and request.status = 'pending';

  if not found then
    raise exception 'Cash advance request is no longer pending';
  end if;

  return null;
end;
$$;

revoke all on function public.employee_app_submit_cash_advance_request(
  uuid, text, date, text, text, numeric, text, date
) from public, anon, authenticated;
revoke all on function public.tafi_admin_list_employee_cash_advance_requests(
  uuid, uuid
) from public, anon, authenticated;
revoke all on function public.tafi_admin_update_employee_cash_advance_request(
  uuid, uuid, uuid, text, date, text, text, numeric, text, date
) from public, anon, authenticated;
revoke all on function public.tafi_admin_resolve_employee_cash_advance_request(
  uuid, uuid, uuid, text
) from public, anon, authenticated;

grant execute on function public.employee_app_submit_cash_advance_request(
  uuid, text, date, text, text, numeric, text, date
) to anon, authenticated;
grant execute on function public.tafi_admin_update_employee_cash_advance_request(
  uuid, uuid, uuid, text, date, text, text, numeric, text, date
) to anon, authenticated;
grant execute on function public.tafi_admin_resolve_employee_cash_advance_request(
  uuid, uuid, uuid, text
) to anon, authenticated;
grant execute on function public.tafi_admin_list_employee_cash_advance_requests(
  uuid, uuid
) to anon, authenticated;

commit;
