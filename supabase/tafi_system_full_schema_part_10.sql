-- TAFI SYSTEM SUPABASE SCHEMA - PART 10 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: tafi_employee_documents.sql =====
begin;

-- Run after tafi_admin_management.sql.
create table if not exists public.tafi_employee_document_record (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.employee(id) on delete cascade,
  document_type text not null check (document_type in (
    'incident_report',
    'employee_contract',
    'employee_evaluation'
  )),
  file_name text not null check (length(trim(file_name)) between 1 and 255),
  content_type text not null check (content_type in (
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'image/jpeg',
    'image/png',
    'image/webp'
  )),
  file_data bytea not null check (octet_length(file_data) between 1 and 20971520),
  uploaded_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  uploaded_at timestamptz not null default now()
);

alter table public.tafi_employee_document_record
  drop constraint if exists tafi_employee_document_record_document_type_check;

alter table public.tafi_employee_document_record
  add constraint tafi_employee_document_record_document_type_check
  check (document_type in (
    'incident_report',
    'investigation_report',
    'employee_contract',
    'employee_evaluation'
  ));

create index if not exists tafi_employee_document_record_employee_type_idx
  on public.tafi_employee_document_record (employee_id, document_type, uploaded_at desc);

alter table public.tafi_employee_document_record enable row level security;
revoke all on table public.tafi_employee_document_record from public, anon, authenticated;

create or replace function public.tafi_admin_list_employee_documents(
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
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_employee_id is null or not exists (
    select 1 from public.employee as employee where employee.id = p_employee_id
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

create or replace function public.tafi_admin_upload_employee_document(
  p_session_token uuid,
  p_employee_id uuid,
  p_document_type text,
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
  v_tafi_admin_id uuid;
  v_file_data bytea;
  v_document_id uuid;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_employee_id is null or not exists (
    select 1 from public.employee as employee where employee.id = p_employee_id
  ) then
    raise exception 'Employee was not found';
  end if;

  if p_document_type is null or p_document_type not in (
    'incident_report',
    'investigation_report',
    'employee_contract',
    'employee_evaluation'
  ) then
    raise exception 'Select a valid employee document category';
  end if;

  if nullif(trim(p_file_name), '') is null or length(trim(p_file_name)) > 255 then
    raise exception 'File name must be between 1 and 255 characters';
  end if;

  if p_content_type is null or p_content_type not in (
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'image/jpeg',
    'image/png',
    'image/webp'
  ) then
    raise exception 'Upload a PDF, Word document, JPEG, PNG, or WebP image';
  end if;

  if p_file_base64 is null
    or length(p_file_base64) = 0
    or length(p_file_base64) > 27962028 then
    raise exception 'Employee documents must be no larger than 20 MB';
  end if;

  v_file_data := decode(p_file_base64, 'base64');
  if octet_length(v_file_data) = 0 or octet_length(v_file_data) > 20971520 then
    raise exception 'Employee documents must be no larger than 20 MB';
  end if;

  insert into public.tafi_employee_document_record (
    employee_id,
    document_type,
    file_name,
    content_type,
    file_data,
    uploaded_by_tafi_admin_id
  )
  values (
    p_employee_id,
    p_document_type,
    trim(p_file_name),
    p_content_type,
    v_file_data,
    v_tafi_admin_id
  )
  returning id into v_document_id;

  return v_document_id;
end;
$$;

create or replace function public.tafi_admin_get_employee_document(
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
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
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

create or replace function public.tafi_admin_delete_employee_document(
  p_session_token uuid,
  p_document_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  delete from public.tafi_employee_document_record as record
  where record.id = p_document_id;

  if not found then
    raise exception 'Employee document was not found';
  end if;

  return true;
end;
$$;

revoke all on function public.tafi_admin_list_employee_documents(uuid, uuid) from public;
revoke all on function public.tafi_admin_upload_employee_document(uuid, uuid, text, text, text, text) from public;
revoke all on function public.tafi_admin_get_employee_document(uuid, uuid) from public;
revoke all on function public.tafi_admin_delete_employee_document(uuid, uuid) from public;

grant execute on function public.tafi_admin_list_employee_documents(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_upload_employee_document(uuid, uuid, text, text, text, text) to anon, authenticated;
grant execute on function public.tafi_admin_get_employee_document(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_delete_employee_document(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_employee_emergency_contacts.sql =====
begin;

-- Run after tafi_admin_management.sql.
alter table public.employee
  add column if not exists emergency_contact_name text,
  add column if not exists emergency_contact_number text,
  add column if not exists emergency_contact_relationship text,
  add column if not exists civil_status text,
  add column if not exists place_of_birth text;

alter table public.employee
  drop constraint if exists employee_emergency_contact_relationship_check;

alter table public.employee
  add constraint employee_emergency_contact_relationship_check
  check (
    emergency_contact_relationship is null
    or emergency_contact_relationship in ('Parents', 'Guardian', 'Sibling', 'Child', 'Relatives', 'Spouse')
  );

alter table public.employee
  drop constraint if exists employee_employment_status_check;

alter table public.employee
  add constraint employee_employment_status_check
  check (employment_status in ('active', 'resign', 'awol', 'terminated', 'suspended', 'inactive'));

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.employee'::regclass
      and conname = 'employee_civil_status_check'
  ) then
    alter table public.employee
      add constraint employee_civil_status_check
      check (
        civil_status is null
        or civil_status in ('Single', 'Married', 'Widowed', 'Separated')
      );
  end if;
end;
$$;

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
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  return query
  select employee.id, employee.branch_id, branch.name, employee.employee_code,
    employee.name, employee.position, employee.employment_status, employee.email,
    employee.phone, employee.emergency_contact_name, employee.emergency_contact_number,
    employee.emergency_contact_relationship,
    employee.address, employee.gender, employee.civil_status, employee.birthday,
    employee.place_of_birth,
    employee.tin_number,
    employee.sss_number, employee.pagibig_number, employee.philhealth_number,
    employee.employment_classification, employee.daily_rate, employee.hire_date,
    employee.probationary_start_date, employee.regular_start_date
  from public.employee as employee
  join public.branch as branch on branch.id = employee.branch_id
  order by branch.name, employee.name;
end;
$$;

drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, date, text, text, date, date, date,
  text, text, text, text, text
);
drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text
);
drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text
);
drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text
);
drop function if exists public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text, text
);

create or replace function public.tafi_admin_update_employee_profile(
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
  p_employment_status text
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
  text, text, text, text, text, text, text, text, text, text
) from public;

grant execute on function public.tafi_admin_list_employees(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_update_employee_profile(
  uuid, uuid, text, text, text, date, text, text, date, date, date,
  text, text, text, text, text, text, text, text, text, text
) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: accountant_ap_subsidiary_ledger.sql =====
-- Run after accountant_management.sql and tafi_admin_management.sql.
create table if not exists public.tafi_ap_subsidiary_ledger (
  id uuid primary key default gen_random_uuid(),
  delivery_date date,
  po_no text,
  dv_no text,
  coverage_period text,
  billing_invoice text,
  description text,
  payee_supplier_name text,
  terms text,
  amount numeric(14, 2) check (amount is null or amount >= 0),
  discount numeric(14, 2) check (discount is null or discount >= 0),
  wth numeric(14, 2) check (wth is null or wth >= 0),
  net_amount numeric(14, 2) check (net_amount is null or net_amount >= 0),
  payment_made numeric(14, 2) check (payment_made is null or payment_made >= 0),
  check_no text,
  check_date text,
  invoice_no_ref_no text,
  date_payment text,
  balance_due numeric(14, 2) check (balance_due is null or balance_due >= 0),
  status text not null default 'preparing_check'
    check (status in ('preparing_check', 'paid', 'check_for_pick_up')),
  remarks text,
  created_by_accountant_id uuid
    references public.accountant(id) on delete restrict,
  created_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict,
  constraint tafi_ap_subsidiary_ledger_one_creator
    check (num_nonnulls(created_by_accountant_id, created_by_tafi_admin_id) = 1),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.tafi_ap_subsidiary_ledger
  add column if not exists discount numeric(14, 2)
    check (discount is null or discount >= 0),
  add column if not exists wth numeric(14, 2)
    check (wth is null or wth >= 0);

alter table public.tafi_ap_subsidiary_ledger
  add column if not exists created_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict,
  alter column created_by_accountant_id drop not null;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'tafi_ap_subsidiary_ledger_one_creator'
      and conrelid = 'public.tafi_ap_subsidiary_ledger'::regclass
  ) then
    alter table public.tafi_ap_subsidiary_ledger
      add constraint tafi_ap_subsidiary_ledger_one_creator
      check (num_nonnulls(created_by_accountant_id, created_by_tafi_admin_id) = 1);
  end if;
end;
$$;

alter table public.tafi_ap_subsidiary_ledger enable row level security;
revoke all on table public.tafi_ap_subsidiary_ledger from public, anon, authenticated;

drop function if exists public.accountant_list_ap_subsidiary_ledger(uuid);

create or replace function public.accountant_list_ap_subsidiary_ledger(
  p_session_token uuid
)
returns table (
  ledger_id uuid,
  delivery_date date,
  po_no text,
  dv_no text,
  coverage_period text,
  billing_invoice text,
  description text,
  payee_supplier_name text,
  terms text,
  amount numeric,
  discount numeric,
  wth numeric,
  net_amount numeric,
  payment_made numeric,
  check_no text,
  check_date text,
  invoice_no_ref_no text,
  date_payment text,
  balance_due numeric,
  status text,
  remarks text,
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
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select ledger.id,
         ledger.delivery_date,
         ledger.po_no,
         ledger.dv_no,
         ledger.coverage_period,
         ledger.billing_invoice,
         ledger.description,
         ledger.payee_supplier_name,
         ledger.terms,
         ledger.amount,
         ledger.discount,
         ledger.wth,
         ledger.net_amount,
         ledger.payment_made,
         ledger.check_no,
         ledger.check_date,
         ledger.invoice_no_ref_no,
         ledger.date_payment,
         ledger.balance_due,
         ledger.status,
         ledger.remarks,
         ledger.created_at,
         ledger.updated_at
  from public.tafi_ap_subsidiary_ledger as ledger
  order by ledger.delivery_date desc nulls last, ledger.created_at desc;
end;
$$;

drop function if exists public.accountant_save_ap_subsidiary_ledger_entry(
  uuid, uuid, date, text, text, text, text, text, text, text, numeric, numeric,
  numeric, text, text, text, text, numeric, text, text
);

create or replace function public.accountant_save_ap_subsidiary_ledger_entry(
  p_session_token uuid,
  p_ledger_id uuid,
  p_delivery_date date,
  p_po_no text,
  p_dv_no text,
  p_coverage_period text,
  p_billing_invoice text,
  p_description text,
  p_payee_supplier_name text,
  p_terms text,
  p_amount numeric,
  p_discount numeric,
  p_wth numeric,
  p_net_amount numeric,
  p_payment_made numeric,
  p_check_no text,
  p_check_date text,
  p_invoice_no_ref_no text,
  p_date_payment text,
  p_balance_due numeric,
  p_status text,
  p_remarks text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  accountant_id uuid;
  saved_ledger_id uuid;
  v_status text;
begin
  select accountant_session.accountant_id
  into accountant_id
  from public.accountant_session as accountant_session
  where accountant_session.session_token = p_session_token
    and accountant_session.expires_at > now();

  if not found then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_status not in ('preparing_check', 'paid', 'check_for_pick_up') then
    raise exception 'Choose a valid AP payment status';
  end if;

  v_status := case
    when nullif(btrim(p_billing_invoice), '') is null
      or nullif(btrim(p_check_no), '') is null then 'preparing_check'
    when nullif(btrim(p_invoice_no_ref_no), '') is null then 'check_for_pick_up'
    else 'paid'
  end;

  if p_ledger_id is null then
    insert into public.tafi_ap_subsidiary_ledger (
      delivery_date,
      po_no,
      dv_no,
      coverage_period,
      billing_invoice,
      description,
      payee_supplier_name,
      terms,
      amount,
      discount,
      wth,
      net_amount,
      payment_made,
      check_no,
      check_date,
      invoice_no_ref_no,
      date_payment,
      balance_due,
      status,
      remarks,
      created_by_accountant_id
    )
    values (
      p_delivery_date,
      nullif(btrim(p_po_no), ''),
      nullif(btrim(p_dv_no), ''),
      nullif(btrim(p_coverage_period), ''),
      nullif(btrim(p_billing_invoice), ''),
      nullif(btrim(p_description), ''),
      nullif(btrim(p_payee_supplier_name), ''),
      nullif(btrim(p_terms), ''),
      p_amount,
      p_discount,
      p_wth,
      p_net_amount,
      p_payment_made,
      nullif(btrim(p_check_no), ''),
      nullif(btrim(p_check_date), ''),
      nullif(btrim(p_invoice_no_ref_no), ''),
      nullif(btrim(p_date_payment), ''),
      p_balance_due,
      v_status,
      nullif(btrim(p_remarks), ''),
      accountant_id
    )
    returning id into saved_ledger_id;
  else
    update public.tafi_ap_subsidiary_ledger as ledger
    set delivery_date = p_delivery_date,
        po_no = nullif(btrim(p_po_no), ''),
        dv_no = nullif(btrim(p_dv_no), ''),
        coverage_period = nullif(btrim(p_coverage_period), ''),
        billing_invoice = nullif(btrim(p_billing_invoice), ''),
        description = nullif(btrim(p_description), ''),
        payee_supplier_name = nullif(btrim(p_payee_supplier_name), ''),
        terms = nullif(btrim(p_terms), ''),
        amount = p_amount,
        discount = p_discount,
        wth = p_wth,
        net_amount = p_net_amount,
        payment_made = p_payment_made,
        check_no = nullif(btrim(p_check_no), ''),
        check_date = nullif(btrim(p_check_date), ''),
        invoice_no_ref_no = nullif(btrim(p_invoice_no_ref_no), ''),
        date_payment = nullif(btrim(p_date_payment), ''),
        balance_due = p_balance_due,
        status = v_status,
        remarks = nullif(btrim(p_remarks), ''),
        updated_at = now()
    where ledger.id = p_ledger_id
    returning ledger.id into saved_ledger_id;

    if not found then
      raise exception 'AP Subsidiary Ledger entry not found';
    end if;
  end if;

  return saved_ledger_id;
end;
$$;

revoke all on function public.accountant_list_ap_subsidiary_ledger(uuid) from public;
revoke all on function public.accountant_save_ap_subsidiary_ledger_entry(
  uuid, uuid, date, text, text, text, text, text, text, text, numeric, numeric,
  numeric, numeric, numeric, text, text, text, text, numeric, text, text
) from public;

grant execute on function public.accountant_list_ap_subsidiary_ledger(uuid) to anon, authenticated;
grant execute on function public.accountant_save_ap_subsidiary_ledger_entry(
  uuid, uuid, date, text, text, text, text, text, text, text, numeric, numeric,
  numeric, numeric, numeric, text, text, text, text, numeric, text, text
) to anon, authenticated;

drop function if exists public.tafi_admin_list_ap_subsidiary_ledger(uuid);

create or replace function public.tafi_admin_list_ap_subsidiary_ledger(
  p_session_token uuid
)
returns table (
  ledger_id uuid,
  delivery_date date,
  po_no text,
  dv_no text,
  coverage_period text,
  billing_invoice text,
  description text,
  payee_supplier_name text,
  terms text,
  amount numeric,
  discount numeric,
  wth numeric,
  net_amount numeric,
  payment_made numeric,
  check_no text,
  check_date text,
  invoice_no_ref_no text,
  date_payment text,
  balance_due numeric,
  status text,
  remarks text,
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
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select ledger.id,
         ledger.delivery_date,
         ledger.po_no,
         ledger.dv_no,
         ledger.coverage_period,
         ledger.billing_invoice,
         ledger.description,
         ledger.payee_supplier_name,
         ledger.terms,
         ledger.amount,
         ledger.discount,
         ledger.wth,
         ledger.net_amount,
         ledger.payment_made,
         ledger.check_no,
         ledger.check_date,
         ledger.invoice_no_ref_no,
         ledger.date_payment,
         ledger.balance_due,
         ledger.status,
         ledger.remarks,
         ledger.created_at,
         ledger.updated_at
  from public.tafi_ap_subsidiary_ledger as ledger
  order by ledger.delivery_date desc nulls last, ledger.created_at desc;
end;
$$;

drop function if exists public.tafi_admin_save_ap_subsidiary_ledger_entry(
  uuid, uuid, date, text, text, text, text, text, text, text, numeric, numeric,
  numeric, text, text, text, text, numeric, text, text
);

create or replace function public.tafi_admin_save_ap_subsidiary_ledger_entry(
  p_session_token uuid,
  p_ledger_id uuid,
  p_delivery_date date,
  p_po_no text,
  p_dv_no text,
  p_coverage_period text,
  p_billing_invoice text,
  p_description text,
  p_payee_supplier_name text,
  p_terms text,
  p_amount numeric,
  p_discount numeric,
  p_wth numeric,
  p_net_amount numeric,
  p_payment_made numeric,
  p_check_no text,
  p_check_date text,
  p_invoice_no_ref_no text,
  p_date_payment text,
  p_balance_due numeric,
  p_status text,
  p_remarks text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  tafi_admin_id uuid;
  saved_ledger_id uuid;
  v_status text;
begin
  select admin_session.tafi_admin_id
  into tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_status not in ('preparing_check', 'paid', 'check_for_pick_up') then
    raise exception 'Choose a valid AP payment status';
  end if;

  v_status := case
    when nullif(btrim(p_billing_invoice), '') is null
      or nullif(btrim(p_check_no), '') is null then 'preparing_check'
    when nullif(btrim(p_invoice_no_ref_no), '') is null then 'check_for_pick_up'
    else 'paid'
  end;

  if p_ledger_id is null then
    insert into public.tafi_ap_subsidiary_ledger (
      delivery_date,
      po_no,
      dv_no,
      coverage_period,
      billing_invoice,
      description,
      payee_supplier_name,
      terms,
      amount,
      discount,
      wth,
      net_amount,
      payment_made,
      check_no,
      check_date,
      invoice_no_ref_no,
      date_payment,
      balance_due,
      status,
      remarks,
      created_by_tafi_admin_id
    )
    values (
      p_delivery_date,
      nullif(btrim(p_po_no), ''),
      nullif(btrim(p_dv_no), ''),
      nullif(btrim(p_coverage_period), ''),
      nullif(btrim(p_billing_invoice), ''),
      nullif(btrim(p_description), ''),
      nullif(btrim(p_payee_supplier_name), ''),
      nullif(btrim(p_terms), ''),
      p_amount,
      p_discount,
      p_wth,
      p_net_amount,
      p_payment_made,
      nullif(btrim(p_check_no), ''),
      nullif(btrim(p_check_date), ''),
      nullif(btrim(p_invoice_no_ref_no), ''),
      nullif(btrim(p_date_payment), ''),
      p_balance_due,
      v_status,
      nullif(btrim(p_remarks), ''),
      tafi_admin_id
    )
    returning id into saved_ledger_id;
  else
    update public.tafi_ap_subsidiary_ledger as ledger
    set delivery_date = p_delivery_date,
        po_no = nullif(btrim(p_po_no), ''),
        dv_no = nullif(btrim(p_dv_no), ''),
        coverage_period = nullif(btrim(p_coverage_period), ''),
        billing_invoice = nullif(btrim(p_billing_invoice), ''),
        description = nullif(btrim(p_description), ''),
        payee_supplier_name = nullif(btrim(p_payee_supplier_name), ''),
        terms = nullif(btrim(p_terms), ''),
        amount = p_amount,
        discount = p_discount,
        wth = p_wth,
        net_amount = p_net_amount,
        payment_made = p_payment_made,
        check_no = nullif(btrim(p_check_no), ''),
        check_date = nullif(btrim(p_check_date), ''),
        invoice_no_ref_no = nullif(btrim(p_invoice_no_ref_no), ''),
        date_payment = nullif(btrim(p_date_payment), ''),
        balance_due = p_balance_due,
        status = v_status,
        remarks = nullif(btrim(p_remarks), ''),
        updated_at = now()
    where ledger.id = p_ledger_id
    returning ledger.id into saved_ledger_id;

    if not found then
      raise exception 'AP Subsidiary Ledger entry not found';
    end if;
  end if;

  return saved_ledger_id;
end;
$$;

revoke all on function public.tafi_admin_list_ap_subsidiary_ledger(uuid) from public;
revoke all on function public.tafi_admin_save_ap_subsidiary_ledger_entry(
  uuid, uuid, date, text, text, text, text, text, text, text, numeric, numeric,
  numeric, numeric, numeric, text, text, text, text, numeric, text, text
) from public;

grant execute on function public.tafi_admin_list_ap_subsidiary_ledger(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_save_ap_subsidiary_ledger_entry(
  uuid, uuid, date, text, text, text, text, text, text, text, numeric, numeric,
  numeric, numeric, numeric, text, text, text, text, numeric, text, text
) to anon, authenticated;

create or replace function public.tafi_admin_delete_ap_subsidiary_ledger_entry(
  p_session_token uuid,
  p_ledger_id uuid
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
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_ledger_id is null then
    raise exception 'An AP Subsidiary Ledger entry is required';
  end if;

  delete from public.tafi_ap_subsidiary_ledger as ledger
  where ledger.id = p_ledger_id;

  if not found then
    raise exception 'AP Subsidiary Ledger entry not found';
  end if;

  return true;
end;
$$;

revoke all on function public.tafi_admin_delete_ap_subsidiary_ledger_entry(uuid, uuid) from public;
grant execute on function public.tafi_admin_delete_ap_subsidiary_ledger_entry(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';
-- ===== SOURCE MIGRATION: accountant_branch_crj.sql =====
-- Run after cash_receipts_journal.sql, accountant_management.sql, and daily_summary_crj.sql.
begin;

create or replace function public.accountant_update_branch_cash_receipts_journal_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid,
  p_si_no text,
  p_date date,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_si_no text := nullif(btrim(coalesce(p_si_no, '')), '');
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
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
    hashtext(p_branch_id::text),
    hashtext('cash_receipts_journal_si_no')
  );
  if exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = p_branch_id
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
    and entry.branch_id = p_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in the selected branch';
  end if;

  return v_si_no;
end;
$$;

create or replace function public.accountant_delete_branch_cash_receipts_journal_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_si_no text;
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
  if p_entry_id is null then
    raise exception 'Select a Cash Receipts Journal entry to delete';
  end if;

  delete from public.cash_receipts_journal as entry
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in the selected branch';
  end if;

  return v_si_no;
end;
$$;

revoke all on function public.accountant_update_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid, text, date, numeric, numeric, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric
) from public, anon, authenticated;
grant execute on function public.accountant_update_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid, text, date, numeric, numeric, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.accountant_delete_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid
) from public, anon, authenticated;
grant execute on function public.accountant_delete_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: accountant_inventory_stock_card.sql =====
-- Independent TAFI Accountant stock card ledger; no foreign keys to other tables.
-- Run after accountant_management.sql.
begin;

do $$
begin
  if to_regclass('public.accountant_session') is null then
    raise exception 'Install Accountant sessions before the Inventory Stock Card migration.';
  end if;
end;
$$;

create table if not exists public.accountant_inventory_stock_card (
  id uuid primary key default gen_random_uuid(),
  stock_no text not null,
  item_description text not null,
  category text,
  unit_of_measure text not null,
  date date not null,
  reference text,
  description text,
  in_qty numeric(14, 3),
  in_unit_cost numeric(14, 2),
  in_total numeric(14, 2),
  out_qty numeric(14, 3),
  out_unit_cost numeric(14, 2),
  out_total numeric(14, 2),
  balance_qty numeric(14, 3),
  balance_unit_cost numeric(14, 2),
  running_balance numeric(14, 2),
  created_at timestamptz not null default now()
);

alter table public.accountant_inventory_stock_card enable row level security;
revoke all on table public.accountant_inventory_stock_card from public, anon, authenticated;

create index if not exists accountant_inventory_stock_card_stock_date_idx
  on public.accountant_inventory_stock_card (stock_no, date, created_at, id);

create or replace function public.accountant_list_inventory_stock_card_records(
  p_session_token uuid
)
returns table (
  id uuid,
  stock_no text,
  item_description text,
  category text,
  unit_of_measure text,
  date date,
  reference text,
  description text,
  in_qty numeric,
  in_unit_cost numeric,
  in_total numeric,
  out_qty numeric,
  out_unit_cost numeric,
  out_total numeric,
  balance_qty numeric,
  balance_unit_cost numeric,
  running_balance numeric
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
  select record.id,
         record.stock_no,
         record.item_description,
         record.category,
         record.unit_of_measure,
         record.date,
         record.reference,
         record.description,
         record.in_qty,
         record.in_unit_cost,
         record.in_total,
         record.out_qty,
         record.out_unit_cost,
         record.out_total,
         record.balance_qty,
         record.balance_unit_cost,
         record.running_balance
  from public.accountant_inventory_stock_card as record
  order by record.stock_no, record.date, record.created_at, record.id;
end;
$$;

revoke all on function public.accountant_list_inventory_stock_card_records(uuid)
  from public, anon, authenticated;
grant execute on function public.accountant_list_inventory_stock_card_records(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: accountant_refund_summary.sql =====
-- Run after branch_admin_refund_summary.sql and accountant_management.sql.
begin;

create or replace function public.accountant_list_branch_refund_summary(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
  branch_id uuid,
  branch_name text,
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
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1 from public.branch as branch where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found.';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid refund summary page range.';
  end if;

  return query
  select entry.id,
         entry.branch_id,
         branch.name,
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
  join public.branch as branch
    on branch.id = entry.branch_id
  where entry.branch_id = p_branch_id
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

revoke all on function public.accountant_list_branch_refund_summary(
  uuid, uuid, integer, integer
) from public;
grant execute on function public.accountant_list_branch_refund_summary(
  uuid, uuid, integer, integer
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: attendance_period_access_mode.sql =====
-- Run after attendance_period_controls.sql.
begin;

create table if not exists public.branch_attendance_period_access_mode (
  branch_id uuid primary key references public.branch(id) on delete cascade,
  access_mode text not null default 'weekly'
    check (access_mode in ('weekly', 'daily')),
  updated_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  updated_at timestamptz not null default now()
);

alter table public.branch_attendance_period_access_mode enable row level security;
revoke all on table public.branch_attendance_period_access_mode from public, anon, authenticated;

alter table public.employee_attendance_period_control
  add column if not exists access_mode text not null default 'weekly'
  check (access_mode in ('weekly', 'daily'));

alter table public.employee_attendance_period_control
  drop constraint if exists employee_attendance_period_control_pkey;
alter table public.employee_attendance_period_control
  add constraint employee_attendance_period_control_pkey
  primary key (branch_id, period_start, access_mode);

alter table public.employee_attendance_period_unlock_request
  add column if not exists access_mode text not null default 'weekly'
  check (access_mode in ('weekly', 'daily'));

drop index if exists public.employee_attendance_period_unlock_request_pending_idx;
create unique index employee_attendance_period_unlock_request_pending_idx
  on public.employee_attendance_period_unlock_request (branch_id, period_start, access_mode)
  where status = 'pending';

create or replace function public.attendance_period_access_mode_for_branch(p_branch_id uuid)
returns text
language sql
stable
set search_path = ''
as $$
  select coalesce(
    (
      select setting.access_mode
      from public.branch_attendance_period_access_mode as setting
      where setting.branch_id = p_branch_id
    ),
    'weekly'
  );
$$;

create or replace function public.attendance_period_bounds_for_branch(
  p_attendance_date date,
  p_branch_id uuid
)
returns table (start_date date, end_date date)
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_attendance_date is null or p_branch_id is null then
    raise exception 'Attendance date and branch are required';
  end if;

  if public.attendance_period_access_mode_for_branch(p_branch_id) = 'daily' then
    return query select p_attendance_date, p_attendance_date;
  else
    return query
    select bounds.start_date, bounds.end_date
    from public.attendance_period_bounds(p_attendance_date) as bounds;
  end if;
end;
$$;

create or replace function public.tafi_admin_get_attendance_period_access_mode(
  p_session_token uuid,
  p_branch_id uuid
)
returns text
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
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Choose a valid branch';
  end if;

  return public.attendance_period_access_mode_for_branch(p_branch_id);
end;
$$;

create or replace function public.tafi_admin_set_attendance_period_access_mode(
  p_session_token uuid,
  p_branch_id uuid,
  p_access_mode text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if v_admin_id is null then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id)
    or p_access_mode is null
    or p_access_mode not in ('weekly', 'daily') then
    raise exception 'Choose a valid branch and attendance access mode';
  end if;

  insert into public.branch_attendance_period_access_mode (
    branch_id, access_mode, updated_by_tafi_admin_id, updated_at
  )
  values (p_branch_id, p_access_mode, v_admin_id, now())
  on conflict (branch_id) do update
  set access_mode = excluded.access_mode,
    updated_by_tafi_admin_id = excluded.updated_by_tafi_admin_id,
    updated_at = now();

  return true;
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
  v_access_mode text;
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

  v_access_mode := public.attendance_period_access_mode_for_branch(v_branch_id);
  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds_for_branch(new.attendance_date, v_branch_id) as bounds;

  select control.is_locked
  into v_manual_lock
  from public.employee_attendance_period_control as control
  where control.branch_id = v_branch_id
    and control.period_start = v_period_start
    and control.access_mode = v_access_mode;

  if coalesce(v_manual_lock, v_period_end < timezone('Asia/Manila', now())::date) then
    raise exception 'This attendance period is locked. Request TAFI Admin to unlock it.'
      using errcode = '55000';
  end if;

  return new;
end;
$$;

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
  v_access_mode text;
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

  v_access_mode := public.attendance_period_access_mode_for_branch(v_branch_id);
  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds_for_branch(p_attendance_date, v_branch_id) as bounds;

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
    and control.access_mode = v_access_mode
  left join lateral (
    select unlock_request.id,
      unlock_request.requested_by_branch_admin_id,
      unlock_request.requested_at
    from public.employee_attendance_period_unlock_request as unlock_request
    where unlock_request.branch_id = v_branch_id
      and unlock_request.period_start = v_period_start
      and unlock_request.access_mode = v_access_mode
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
  v_access_mode text;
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

  v_access_mode := public.attendance_period_access_mode_for_branch(v_branch_id);
  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds_for_branch(p_attendance_date, v_branch_id) as bounds;

  if not coalesce((
    select control.is_locked
    from public.employee_attendance_period_control as control
    where control.branch_id = v_branch_id
      and control.period_start = v_period_start
      and control.access_mode = v_access_mode
  ), v_period_end < timezone('Asia/Manila', now())::date) then
    raise exception 'This attendance period is already unlocked';
  end if;

  insert into public.employee_attendance_period_unlock_request (
    branch_id, period_start, period_end, access_mode, requested_by_branch_admin_id
  )
  values (v_branch_id, v_period_start, v_period_end, v_access_mode, v_branch_admin_id)
  on conflict (branch_id, period_start, access_mode) where status = 'pending'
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
  v_requested_start date;
  v_period_start date;
  v_period_end date;
  v_access_mode text;
begin
  if not exists (
    select 1 from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id)
    or jsonb_typeof(p_period_starts) is distinct from 'array' then
    raise exception 'A valid branch and array of attendance period starts are required';
  end if;

  v_access_mode := public.attendance_period_access_mode_for_branch(p_branch_id);

  for v_requested_start in
    select period_start.value::date
    from jsonb_array_elements_text(p_period_starts) as period_start(value)
  loop
    select bounds.start_date, bounds.end_date
    into v_period_start, v_period_end
    from public.attendance_period_bounds_for_branch(v_requested_start, p_branch_id) as bounds;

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
      and control.access_mode = v_access_mode
    left join lateral (
      select unlock_request.id,
        unlock_request.requested_by_branch_admin_id,
        unlock_request.requested_at
      from public.employee_attendance_period_unlock_request as unlock_request
      where unlock_request.branch_id = p_branch_id
        and unlock_request.period_start = v_period_start
        and unlock_request.access_mode = v_access_mode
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
  v_access_mode text;
  v_expected_start date;
  v_expected_end date;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if v_admin_id is null then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or p_period_start is null
    or p_period_end is null
    or p_is_locked is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'A valid branch, period, and lock status are required';
  end if;

  v_access_mode := public.attendance_period_access_mode_for_branch(p_branch_id);
  select bounds.start_date, bounds.end_date
  into v_expected_start, v_expected_end
  from public.attendance_period_bounds_for_branch(p_period_start, p_branch_id) as bounds;
  if v_expected_start <> p_period_start or v_expected_end <> p_period_end then
    raise exception 'Attendance period dates do not match the selected access mode';
  end if;

  insert into public.employee_attendance_period_control (
    branch_id, period_start, period_end, access_mode, is_locked,
    updated_by_tafi_admin_id, updated_at
  )
  values (
    p_branch_id, p_period_start, p_period_end, v_access_mode, p_is_locked,
    v_admin_id, now()
  )
  on conflict (branch_id, period_start, access_mode) do update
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
    and request.access_mode = v_access_mode
    and request.status = 'pending';

  return true;
end;
$$;

revoke all on function public.attendance_period_access_mode_for_branch(uuid) from public;
revoke all on function public.attendance_period_bounds_for_branch(date, uuid) from public;
revoke all on function public.tafi_admin_get_attendance_period_access_mode(uuid, uuid) from public;
revoke all on function public.tafi_admin_set_attendance_period_access_mode(uuid, uuid, text) from public;
revoke all on function public.attendance_period_lock_guard() from public;
revoke all on function public.branch_admin_get_attendance_period_control(uuid, date) from public;
revoke all on function public.branch_admin_request_attendance_period_unlock(uuid, date) from public;
revoke all on function public.tafi_admin_list_attendance_period_controls(uuid, uuid, jsonb) from public;
revoke all on function public.tafi_admin_set_attendance_period_lock(uuid, uuid, date, date, boolean) from public;

grant execute on function public.tafi_admin_get_attendance_period_access_mode(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_set_attendance_period_access_mode(uuid, uuid, text) to anon, authenticated;
grant execute on function public.branch_admin_get_attendance_period_control(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_request_attendance_period_unlock(uuid, date) to anon, authenticated;
grant execute on function public.tafi_admin_list_attendance_period_controls(uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.tafi_admin_set_attendance_period_lock(uuid, uuid, date, date, boolean) to anon, authenticated;

commit;
