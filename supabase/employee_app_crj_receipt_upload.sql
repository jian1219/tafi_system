-- Apply after branch_crj_receipts_upload.sql and employee_app_branch_daily_inventory.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.tafi_admin') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.employee_branch_daily_inventory_access') is null
    or to_regclass('public.branch_crj_receipt_upload') is null then
    raise exception
      'Apply the TAFI Admin, employee app authentication, branch inventory access, and branch CRJ receipt upload migrations first.';
  end if;
end;
$$;

alter table public.employee_branch_daily_inventory_access
  add column if not exists can_upload_crj_receipts boolean not null default false;

alter table public.branch_crj_receipt_upload
  add column if not exists uploaded_by_employee_account_id uuid
    references public.employee_account(id) on delete set null;

create or replace function public.tafi_admin_list_employee_operations_access(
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
  can_upload_crj_receipts boolean,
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
         coalesce(access.can_upload_crj_receipts, false),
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

create or replace function public.tafi_admin_set_branch_crj_receipt_upload_access(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_can_upload_crj_receipts boolean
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
  if p_employee_account_id is null or p_can_upload_crj_receipts is null then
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
  if p_can_upload_crj_receipts and v_employment_status <> 'active' then
    raise exception 'Only active employees can be granted CRJ upload access.';
  end if;
  if p_can_upload_crj_receipts and v_branch_name = 'TAFI - HO' then
    raise exception 'CRJ receipt upload access is only available to branch employees.';
  end if;

  insert into public.employee_branch_daily_inventory_access as access (
    employee_account_id,
    can_upload_crj_receipts,
    updated_by_tafi_admin_id,
    created_at,
    updated_at
  )
  values (
    p_employee_account_id,
    p_can_upload_crj_receipts,
    v_tafi_admin_id,
    now(),
    now()
  )
  on conflict (employee_account_id) do update
  set can_upload_crj_receipts = excluded.can_upload_crj_receipts,
      updated_by_tafi_admin_id = excluded.updated_by_tafi_admin_id,
      updated_at = now();

  return p_can_upload_crj_receipts;
end;
$$;

create or replace function public.employee_app_get_operations_access(
  p_session_token uuid
)
returns table (
  can_use_daily_inventory_log boolean,
  can_upload_crj_receipts boolean,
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
         case
           when branch.name <> 'TAFI - HO'
             then coalesce(access.can_upload_crj_receipts, false)
           else false
         end,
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

create or replace function public.employee_app_require_crj_receipt_upload_access(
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
        and access.can_upload_crj_receipts
    ) then
    raise exception 'This employee account is not allowed to upload CRJ receipts.'
      using errcode = '42501';
  end if;

  return query
  select v_employee_account_id, v_employee_id, v_branch_id, v_branch_name;
end;
$$;

create or replace function public.employee_app_list_crj_receipt_uploads(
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
  select access.branch_id
  into v_branch_id
  from public.employee_app_require_crj_receipt_upload_access(p_session_token)
    as access;

  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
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

create or replace function public.employee_app_upload_crj_receipt_image(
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
  v_employee_account_id uuid;
  v_branch_id uuid;
  v_image_data bytea;
  v_receipt_id uuid;
begin
  select access.employee_account_id, access.branch_id
  into v_employee_account_id, v_branch_id
  from public.employee_app_require_crj_receipt_upload_access(p_session_token)
    as access;

  if p_receipt_date is null then
    raise exception 'Select the receipt date';
  end if;
  if nullif(trim(p_file_name), '') is null or length(trim(p_file_name)) > 255 then
    raise exception 'Image file name must be between 1 and 255 characters';
  end if;
  if p_content_type is null
    or p_content_type not in ('image/jpeg', 'image/png', 'image/webp') then
    raise exception 'Upload a JPEG, PNG, or WebP image';
  end if;
  if p_file_base64 is null
    or length(p_file_base64) = 0 or length(p_file_base64) > 27962028 then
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
    uploaded_by_employee_account_id
  )
  values (
    v_branch_id,
    p_receipt_date,
    trim(p_file_name),
    p_content_type,
    v_image_data,
    v_employee_account_id
  )
  returning id into v_receipt_id;

  return v_receipt_id;
end;
$$;

create or replace function public.employee_app_get_crj_receipt_image(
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
  select access.branch_id
  into v_branch_id
  from public.employee_app_require_crj_receipt_upload_access(p_session_token)
    as access;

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

revoke all on function public.tafi_admin_list_employee_operations_access(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_set_branch_crj_receipt_upload_access(uuid, uuid, boolean)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_operations_access(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_require_crj_receipt_upload_access(uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_crj_receipt_uploads(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_upload_crj_receipt_image(uuid, date, text, text, text)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_crj_receipt_image(uuid, uuid)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_employee_operations_access(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_branch_crj_receipt_upload_access(uuid, uuid, boolean)
  to anon, authenticated;
grant execute on function public.employee_app_get_operations_access(uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_crj_receipt_uploads(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_upload_crj_receipt_image(uuid, date, text, text, text)
  to anon, authenticated;
grant execute on function public.employee_app_get_crj_receipt_image(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
