-- TAFI SYSTEM SUPABASE SCHEMA - PART 11 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_employee_documents.sql =====
begin;

-- Run after branch_management.sql and tafi_employee_documents.sql.
alter table public.tafi_employee_document_record
  add column if not exists uploaded_by_branch_admin_id uuid
  references public.branch_admin(id) on delete set null;

create or replace function public.branch_admin_list_employee_documents(
  p_session_token uuid,
  p_employee_code text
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

  if not exists (
    select 1
    from public.employee as employee
    where employee.branch_id = v_branch_id
      and employee.employee_code = trim(p_employee_code)
      and employee.employment_status = 'active'
  ) then
    raise exception 'Employee was not found in this branch';
  end if;

  return query
  select record.id,
    record.document_type,
    record.file_name,
    record.content_type,
    octet_length(record.file_data),
    record.uploaded_at
  from public.tafi_employee_document_record as record
  join public.employee as employee
    on employee.id = record.employee_id
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active'
  order by record.uploaded_at desc, record.id;
end;
$$;

create or replace function public.branch_admin_upload_employee_document(
  p_session_token uuid,
  p_employee_code text,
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
  v_branch_admin_id uuid;
  v_branch_id uuid;
  v_employee_id uuid;
  v_file_data bytea;
  v_document_id uuid;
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

  select employee.id
  into v_employee_id
  from public.employee as employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active';

  if not found then
    raise exception 'Employee was not found in this branch';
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
    raise exception 'Employee records must be no larger than 20 MB';
  end if;

  v_file_data := decode(p_file_base64, 'base64');
  if octet_length(v_file_data) = 0 or octet_length(v_file_data) > 20971520 then
    raise exception 'Employee records must be no larger than 20 MB';
  end if;

  insert into public.tafi_employee_document_record (
    employee_id,
    document_type,
    file_name,
    content_type,
    file_data,
    uploaded_by_branch_admin_id
  )
  values (
    v_employee_id,
    p_document_type,
    trim(p_file_name),
    p_content_type,
    v_file_data,
    v_branch_admin_id
  )
  returning id into v_document_id;

  return v_document_id;
end;
$$;

create or replace function public.branch_admin_get_employee_document(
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

  if p_document_id is null or not exists (
    select 1
    from public.tafi_employee_document_record as record
    join public.employee as employee
      on employee.id = record.employee_id
    where record.id = p_document_id
      and employee.branch_id = v_branch_id
      and employee.employment_status = 'active'
  ) then
    raise exception 'Employee record was not found in this branch';
  end if;

  return query
  select record.file_name,
    record.content_type,
    replace(encode(record.file_data, 'base64'), E'\n', '')
  from public.tafi_employee_document_record as record
  join public.employee as employee
    on employee.id = record.employee_id
  where record.id = p_document_id
    and employee.branch_id = v_branch_id
    and employee.employment_status = 'active';
end;
$$;

revoke all on function public.branch_admin_list_employee_documents(uuid, text) from public;
revoke all on function public.branch_admin_upload_employee_document(uuid, text, text, text, text, text) from public;
revoke all on function public.branch_admin_get_employee_document(uuid, uuid) from public;

grant execute on function public.branch_admin_list_employee_documents(uuid, text) to anon, authenticated;
grant execute on function public.branch_admin_upload_employee_document(uuid, text, text, text, text, text) to anon, authenticated;
grant execute on function public.branch_admin_get_employee_document(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: branch_employee_filed_leave_requests.sql =====
begin;

alter table public.employee_attendance
  drop constraint if exists employee_attendance_status_check;
alter table public.employee_attendance
  add constraint employee_attendance_status_check check (status in (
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
  ));

alter table public.branch_employee_leave_request
  add column if not exists leave_type text not null default 'vl_with_pay';
alter table public.branch_employee_leave_request
  add column if not exists requested_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict;
alter table public.branch_employee_leave_request
  alter column requested_by_branch_admin_id drop not null;
alter table public.branch_employee_leave_request
  drop constraint if exists branch_employee_leave_request_requester_check;
alter table public.branch_employee_leave_request
  add constraint branch_employee_leave_request_requester_check
  check (
    (requested_by_branch_admin_id is not null)
    <> (requested_by_tafi_admin_id is not null)
  );

alter table public.employee_attendance
  add column if not exists submitted_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete set null;

alter table public.branch_employee_leave_request
  drop constraint if exists branch_employee_leave_request_credit_days_check;
alter table public.branch_employee_leave_request
  add constraint branch_employee_leave_request_credit_days_check
  check (credit_days >= 0);

alter table public.branch_employee_leave_request
  drop constraint if exists branch_employee_leave_request_leave_type_check;
alter table public.branch_employee_leave_request
  add constraint branch_employee_leave_request_leave_type_check
  check (leave_type in (
    'vl_with_pay',
    'vl_without_pay',
    'maternity_leave',
    'paternity_leave',
    'birthday_leave',
    'authorized_leave',
    'sick_leave',
    'emergency_leave'
  ));

create table if not exists public.branch_employee_leave_request_attachment (
  id uuid primary key default gen_random_uuid(),
  leave_request_id uuid not null references public.branch_employee_leave_request(id) on delete cascade,
  file_name text not null check (length(trim(file_name)) between 1 and 255),
  content_type text not null default 'application/pdf'
    constraint branch_employee_leave_request_attachment_content_type_check
      check (content_type in ('application/pdf', 'image/jpeg', 'image/png', 'image/webp')),
  file_data bytea not null check (octet_length(file_data) between 1 and 20971520),
  uploaded_by_branch_admin_id uuid references public.branch_admin(id) on delete restrict,
  uploaded_by_tafi_admin_id uuid references public.tafi_admin(id) on delete restrict,
  constraint branch_employee_leave_request_attachment_uploader_check
    check (
      (uploaded_by_branch_admin_id is not null)
      <> (uploaded_by_tafi_admin_id is not null)
    ),
  created_at timestamptz not null default now()
);

alter table public.branch_employee_leave_request_attachment
  add column if not exists uploaded_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict;
alter table public.branch_employee_leave_request_attachment
  alter column uploaded_by_branch_admin_id drop not null;
alter table public.branch_employee_leave_request_attachment
  drop constraint if exists branch_employee_leave_request_attachment_content_type_check;
alter table public.branch_employee_leave_request_attachment
  add constraint branch_employee_leave_request_attachment_content_type_check
  check (content_type in ('application/pdf', 'image/jpeg', 'image/png', 'image/webp'));
alter table public.branch_employee_leave_request_attachment
  drop constraint if exists branch_employee_leave_request_attachment_uploader_check;
alter table public.branch_employee_leave_request_attachment
  add constraint branch_employee_leave_request_attachment_uploader_check
  check (
    (uploaded_by_branch_admin_id is not null)
    <> (uploaded_by_tafi_admin_id is not null)
  );

create index if not exists branch_employee_leave_request_attachment_request_idx
  on public.branch_employee_leave_request_attachment(leave_request_id, created_at, id);

alter table public.branch_employee_leave_request_attachment enable row level security;
revoke all on table public.branch_employee_leave_request_attachment from public, anon, authenticated;

drop function if exists public.branch_admin_list_employee_leave_requests(uuid);

create function public.branch_admin_list_employee_leave_requests(p_session_token uuid)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
  employee_position text,
  start_date date,
  end_date date,
  leave_type text,
  credit_days numeric,
  reason text,
  status text,
  created_at timestamptz,
  attachments jsonb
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

  return query
  select leave_request.id,
    leave_request.employee_code,
    employee.name,
    employee.position,
    leave_request.start_date,
    leave_request.end_date,
    leave_request.leave_type,
    leave_request.credit_days,
    leave_request.reason,
    leave_request.status,
    leave_request.created_at,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', attachment.id,
        'file_name', attachment.file_name
      ) order by attachment.created_at, attachment.id)
      from public.branch_employee_leave_request_attachment as attachment
      where attachment.leave_request_id = leave_request.id
    ), '[]'::jsonb)
  from public.branch_employee_leave_request as leave_request
  join public.employee as employee
    on employee.branch_id = leave_request.branch_id
    and employee.employee_code = leave_request.employee_code
  where leave_request.branch_id = v_branch_id
  order by leave_request.created_at desc, leave_request.id;
end;
$$;

drop function if exists public.tafi_admin_list_employee_leave_requests(uuid, uuid);

create function public.tafi_admin_list_employee_leave_requests(
  p_session_token uuid,
  p_branch_id uuid
)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
  employee_position text,
  start_date date,
  end_date date,
  leave_type text,
  credit_days numeric,
  reason text,
  status text,
  created_at timestamptz,
  attachments jsonb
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
  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  return query
  select leave_request.id,
    leave_request.employee_code,
    employee.name,
    employee.position,
    leave_request.start_date,
    leave_request.end_date,
    leave_request.leave_type,
    leave_request.credit_days,
    leave_request.reason,
    leave_request.status,
    leave_request.created_at,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', attachment.id,
        'file_name', attachment.file_name
      ) order by attachment.created_at, attachment.id)
      from public.branch_employee_leave_request_attachment as attachment
      where attachment.leave_request_id = leave_request.id
    ), '[]'::jsonb)
  from public.branch_employee_leave_request as leave_request
  join public.employee as employee
    on employee.branch_id = leave_request.branch_id
    and employee.employee_code = leave_request.employee_code
  where leave_request.branch_id = p_branch_id
  order by leave_request.created_at desc, leave_request.id;
end;
$$;

create or replace function public.file_employee_leave_request_internal(
  p_branch_id uuid,
  p_requested_by_branch_admin_id uuid,
  p_requested_by_tafi_admin_id uuid,
  p_employee_code text,
  p_start_date date,
  p_end_date date,
  p_leave_type text,
  p_reason text,
  p_attachments jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
declare
  v_branch_id uuid;
  v_employee_id uuid;
  v_employee_classification text;
  v_daily_rate numeric;
  v_day_count integer;
  v_credit_days numeric := 0;
  v_earned numeric := 0;
  v_manual numeric := 0;
  v_used numeric := 0;
  v_pending numeric := 0;
  v_balance numeric := 0;
  v_attachment jsonb;
  v_file_name text;
  v_file_content_type text;
  v_file_base64 text;
  v_file_data bytea;
  v_total_file_size integer := 0;
  v_request_id uuid;
  v_day_offset integer;
  v_saved_count bigint;
begin
  v_branch_id := p_branch_id;
  if (p_requested_by_branch_admin_id is not null)
    = (p_requested_by_tafi_admin_id is not null) then
    raise exception 'Exactly one authorized leave requester is required';
  end if;
  if v_branch_id is null
    or not exists (
      select 1
      from public.branch as branch
      where branch.id = v_branch_id
    ) then
    raise exception 'The selected branch was not found';
  end if;
  if p_requested_by_branch_admin_id is not null
    and not exists (
      select 1
      from public.branch_admin as branch_admin
      where branch_admin.id = p_requested_by_branch_admin_id
        and branch_admin.branch_id = v_branch_id
    ) then
    raise exception 'The Branch Admin does not belong to the selected branch';
  end if;
  if p_requested_by_tafi_admin_id is not null
    and not exists (
      select 1
      from public.tafi_admin as tafi_admin
      where tafi_admin.id = p_requested_by_tafi_admin_id
    ) then
    raise exception 'The TAFI Admin was not found';
  end if;

  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'A valid leave start and end date are required';
  end if;
  if p_leave_type is null or p_leave_type not in (
    'vl_with_pay',
    'vl_without_pay',
    'maternity_leave',
    'paternity_leave',
    'birthday_leave',
    'authorized_leave',
    'sick_leave',
    'emergency_leave'
  ) then
    raise exception 'Select a valid leave type';
  end if;
  if nullif(trim(p_reason), '') is null or length(trim(p_reason)) > 500 then
    raise exception 'A reason of 1 to 500 characters is required';
  end if;
  if jsonb_typeof(p_attachments) is distinct from 'array' then
    raise exception 'Attach at least one PDF or image leave form';
  end if;
  if jsonb_array_length(p_attachments) < 1 then
    raise exception 'Attach at least one PDF or image leave form';
  end if;

  for v_attachment in select value from jsonb_array_elements(p_attachments)
  loop
    v_file_name := nullif(trim(v_attachment->>'file_name'), '');
    v_file_content_type := nullif(trim(v_attachment->>'content_type'), '');
    v_file_base64 := v_attachment->>'file_base64';

    if v_file_name is null or length(v_file_name) > 255 then
      raise exception 'Every leave attachment must have a valid file name';
    end if;
    if v_file_content_type is null
      or v_file_content_type not in ('application/pdf', 'image/jpeg', 'image/png', 'image/webp') then
      raise exception 'Leave attachments must be PDF, JPG, PNG, or WEBP files';
    end if;
    if not (
      (v_file_content_type = 'application/pdf' and lower(v_file_name) like '%.pdf')
      or (v_file_content_type = 'image/jpeg' and lower(v_file_name) similar to '%.(jpg|jpeg)')
      or (v_file_content_type = 'image/png' and lower(v_file_name) like '%.png')
      or (v_file_content_type = 'image/webp' and lower(v_file_name) like '%.webp')
    ) then
      raise exception 'The leave attachment file name does not match its file type';
    end if;
    if v_file_base64 is null or length(v_file_base64) = 0
      or length(v_file_base64) > 27962028 then
      raise exception 'Each attached file must be no larger than 20 MB';
    end if;

    v_file_data := decode(v_file_base64, 'base64');
    if octet_length(v_file_data) = 0 or octet_length(v_file_data) > 20971520 then
      raise exception 'Each attachment must be no larger than 20 MB';
    end if;
    if not (
      (v_file_content_type = 'application/pdf'
        and substring(v_file_data from 1 for 5) = decode('255044462D', 'hex'))
      or (v_file_content_type = 'image/jpeg'
        and substring(v_file_data from 1 for 3) = decode('FFD8FF', 'hex'))
      or (v_file_content_type = 'image/png'
        and substring(v_file_data from 1 for 8) = decode('89504E470D0A1A0A', 'hex'))
      or (v_file_content_type = 'image/webp'
        and substring(v_file_data from 1 for 4) = convert_to('RIFF', 'UTF8')
        and substring(v_file_data from 9 for 4) = convert_to('WEBP', 'UTF8'))
    ) then
      raise exception 'Each attachment must contain valid data matching its PDF or image file type';
    end if;

    v_total_file_size := v_total_file_size + octet_length(v_file_data);
    if v_total_file_size > 20971520 then
      raise exception 'The combined size of attached files must not exceed 20 MB';
    end if;
  end loop;

  v_day_count := p_end_date - p_start_date + 1;
  if p_leave_type = 'vl_with_pay' then
    v_credit_days := v_day_count;
  end if;

  select employee.id, employee.employment_classification, employee.daily_rate
  into v_employee_id, v_employee_classification, v_daily_rate
  from public.employee as employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active'
  for update;

  if not found then
    raise exception 'The employee is not active in this branch';
  end if;

  if p_leave_type = 'vl_with_pay' then
    if v_employee_classification <> 'Regular' then
      raise exception 'Only Regular employees with leave credits can file Vacation Leave with Pay';
    end if;

    select count(*)::numeric * 1.25
    into v_earned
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

    v_balance := v_earned + v_manual - v_used - v_pending;
    if v_credit_days > v_balance then
      raise exception 'Insufficient leave credits: % days are available; file Vacation Leave without Pay or another leave type',
        greatest(v_balance, 0);
    end if;
  end if;

  if exists (
    select 1
    from public.branch_employee_leave_request as leave_request
    where leave_request.branch_id = v_branch_id
      and leave_request.employee_code = trim(p_employee_code)
      and leave_request.status in ('approved', 'pending')
      and leave_request.start_date <= p_end_date
      and leave_request.end_date >= p_start_date
  ) then
    raise exception 'These dates overlap another filed or pending leave request';
  end if;

  if exists (
    select 1
    from public.employee_attendance as attendance
    where attendance.employee_id = v_employee_id
      and attendance.attendance_date between p_start_date and p_end_date
      and attendance.status not in ('absent', 'not_marked')
  ) then
    raise exception 'One or more leave dates already have an attendance record';
  end if;

  insert into public.branch_employee_leave_request (
    branch_id,
    employee_code,
    start_date,
    end_date,
    leave_type,
    credit_days,
    reason,
    status,
    requested_by_branch_admin_id,
    requested_by_tafi_admin_id
  )
  values (
    v_branch_id,
    trim(p_employee_code),
    p_start_date,
    p_end_date,
    p_leave_type,
    v_credit_days,
    trim(p_reason),
    'approved',
    p_requested_by_branch_admin_id,
    p_requested_by_tafi_admin_id
  )
  returning id into v_request_id;

  for v_attachment in select value from jsonb_array_elements(p_attachments)
  loop
    insert into public.branch_employee_leave_request_attachment (
      leave_request_id,
      file_name,
      content_type,
      file_data,
      uploaded_by_branch_admin_id,
      uploaded_by_tafi_admin_id
    )
    values (
      v_request_id,
      trim(v_attachment->>'file_name'),
      trim(v_attachment->>'content_type'),
      decode(v_attachment->>'file_base64', 'base64'),
      p_requested_by_branch_admin_id,
      p_requested_by_tafi_admin_id
    );
  end loop;

  for v_day_offset in 0..(v_day_count - 1)
  loop
    insert into public.employee_attendance as current_attendance (
      employee_id,
      attendance_date,
      status,
      late_minutes,
      daily_rate_snapshot,
      submitted_by,
      submitted_by_tafi_admin_id,
      updated_at
    )
    values (
      v_employee_id,
      p_start_date + v_day_offset,
      p_leave_type,
      0,
      v_daily_rate,
      p_requested_by_branch_admin_id,
      p_requested_by_tafi_admin_id,
      now()
    )
    on conflict (employee_id, attendance_date) do update
    set status = excluded.status,
      late_minutes = 0,
      daily_rate_snapshot = excluded.daily_rate_snapshot,
      submitted_by = excluded.submitted_by,
      submitted_by_tafi_admin_id = excluded.submitted_by_tafi_admin_id,
      updated_at = now()
    where current_attendance.status in ('absent', 'not_marked');

    get diagnostics v_saved_count = row_count;
    if v_saved_count <> 1 then
      raise exception 'Could not record leave attendance for %', p_start_date + v_day_offset;
    end if;
  end loop;

  return v_request_id;
end;
$$;

create or replace function public.branch_admin_file_employee_leave_request(
  p_session_token uuid,
  p_employee_code text,
  p_start_date date,
  p_end_date date,
  p_leave_type text,
  p_reason text,
  p_attachments jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
begin
  select branch_admin.id, branch_admin.branch_id
  into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return public.file_employee_leave_request_internal(
    v_branch_id,
    v_admin_id,
    null,
    p_employee_code,
    p_start_date,
    p_end_date,
    p_leave_type,
    p_reason,
    p_attachments
  );
end;
$$;

create or replace function public.tafi_admin_file_employee_leave_request(
  p_session_token uuid,
  p_branch_id uuid,
  p_employee_code text,
  p_start_date date,
  p_end_date date,
  p_leave_type text,
  p_reason text,
  p_attachments jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
declare
  v_admin_id uuid;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  return public.file_employee_leave_request_internal(
    p_branch_id,
    null,
    v_admin_id,
    p_employee_code,
    p_start_date,
    p_end_date,
    p_leave_type,
    p_reason,
    p_attachments
  );
end;
$$;

create or replace function public.tafi_admin_update_employee_leave_request_type(
  p_session_token uuid,
  p_branch_id uuid,
  p_request_id uuid,
  p_leave_type text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_employee_id uuid;
  v_employee_code text;
  v_employee_classification text;
  v_employment_status text;
  v_start_date date;
  v_end_date date;
  v_current_leave_type text;
  v_day_count integer;
  v_credit_days numeric := 0;
  v_earned numeric := 0;
  v_manual numeric := 0;
  v_used numeric := 0;
  v_pending numeric := 0;
  v_attendance_count bigint;
  v_updated_count bigint;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null or not exists (
    select 1 from public.branch where id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
  if p_leave_type is null or p_leave_type not in (
    'vl_with_pay',
    'vl_without_pay',
    'maternity_leave',
    'paternity_leave',
    'birthday_leave',
    'authorized_leave',
    'sick_leave',
    'emergency_leave'
  ) then
    raise exception 'Select a valid leave type';
  end if;

  select leave_request.employee_code,
    leave_request.start_date,
    leave_request.end_date,
    leave_request.leave_type
  into v_employee_code, v_start_date, v_end_date, v_current_leave_type
  from public.branch_employee_leave_request as leave_request
  where leave_request.id = p_request_id
    and leave_request.branch_id = p_branch_id
    and leave_request.status = 'approved'
  for update;

  if not found then
    raise exception 'Filed leave was not found in the selected branch';
  end if;
  if v_current_leave_type = p_leave_type then
    return true;
  end if;

  select employee.id,
    employee.employment_classification,
    employee.employment_status
  into v_employee_id, v_employee_classification, v_employment_status
  from public.employee as employee
  where employee.branch_id = p_branch_id
    and employee.employee_code = v_employee_code
  for update;

  if not found then
    raise exception 'The employee was not found in the selected branch';
  end if;

  v_day_count := v_end_date - v_start_date + 1;
  if p_leave_type = 'vl_with_pay' then
    if v_employment_status <> 'active' or v_employee_classification <> 'Regular' then
      raise exception 'Vacation Leave with Pay is limited to active Regular employees';
    end if;
    v_credit_days := v_day_count;

    select count(*)::numeric * 1.25
    into v_earned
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
    where adjustment.branch_id = p_branch_id
      and adjustment.employee_code = v_employee_code;

    select
      coalesce(sum(leave_request.credit_days) filter (where leave_request.status = 'approved'), 0),
      coalesce(sum(leave_request.credit_days) filter (where leave_request.status = 'pending'), 0)
    into v_used, v_pending
    from public.branch_employee_leave_request as leave_request
    where leave_request.branch_id = p_branch_id
      and leave_request.employee_code = v_employee_code
      and leave_request.id <> p_request_id;

    if v_credit_days > v_earned + v_manual - v_used - v_pending then
      raise exception 'Insufficient leave credits: % days are available; choose another leave type',
        greatest(v_earned + v_manual - v_used - v_pending, 0);
    end if;
  end if;

  select count(*)
  into v_attendance_count
  from public.employee_attendance as attendance
  where attendance.employee_id = v_employee_id
    and attendance.attendance_date between v_start_date and v_end_date
    and attendance.status = v_current_leave_type;

  if v_attendance_count <> v_day_count then
    raise exception 'Attendance no longer matches this filed leave; the type was not changed';
  end if;

  update public.branch_employee_leave_request as leave_request
  set leave_type = p_leave_type,
    credit_days = v_credit_days,
    updated_at = now()
  where leave_request.id = p_request_id
    and leave_request.branch_id = p_branch_id
    and leave_request.status = 'approved';

  update public.employee_attendance as attendance
  set status = p_leave_type,
    updated_at = now()
  where attendance.employee_id = v_employee_id
    and attendance.attendance_date between v_start_date and v_end_date
    and attendance.status = v_current_leave_type;

  get diagnostics v_updated_count = row_count;
  if v_updated_count <> v_day_count then
    raise exception 'Could not update attendance for every date in this leave';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_get_employee_leave_request_attachment(
  p_session_token uuid,
  p_attachment_id uuid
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

  if p_attachment_id is null or not exists (
    select 1
    from public.branch_employee_leave_request_attachment as attachment
    join public.branch_employee_leave_request as leave_request
      on leave_request.id = attachment.leave_request_id
    where attachment.id = p_attachment_id
      and leave_request.branch_id = v_branch_id
  ) then
    raise exception 'The leave attachment was not found in this branch';
  end if;

  return query
  select attachment.file_name,
    attachment.content_type,
    replace(encode(attachment.file_data, 'base64'), E'\n', '')
  from public.branch_employee_leave_request_attachment as attachment
  join public.branch_employee_leave_request as leave_request
    on leave_request.id = attachment.leave_request_id
  where attachment.id = p_attachment_id
    and leave_request.branch_id = v_branch_id;
end;
$$;

create or replace function public.tafi_admin_get_employee_leave_request_attachment(
  p_session_token uuid,
  p_attachment_id uuid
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
  if p_attachment_id is null then
    raise exception 'The leave attachment was not found';
  end if;

  return query
  select attachment.file_name,
    attachment.content_type,
    replace(encode(attachment.file_data, 'base64'), E'\n', '')
  from public.branch_employee_leave_request_attachment as attachment
  where attachment.id = p_attachment_id;

  if not found then
    raise exception 'The leave attachment was not found';
  end if;
end;
$$;

do $$
declare
  v_definition text;
  v_old_statuses constant text :=
    '''birthday_leave'', ''vl_with_pay'', ''vl_without_pay'', ''day_off''';
  v_new_statuses constant text :=
    '''birthday_leave'', ''sick_leave'', ''emergency_leave'', ''vl_with_pay'', ''vl_without_pay'', ''day_off''';
  v_old_start constant text := 'if v_status <> ''vl_with_pay'' and exists (';
  v_new_start constant text := 'if exists (';
  v_old_range constant text :=
    'and p_attendance_date between leave_request.start_date and leave_request.end_date';
  v_new_range constant text :=
    E'and p_attendance_date between leave_request.start_date and leave_request.end_date\n        and leave_request.leave_type <> v_status';
begin
  v_definition := pg_get_functiondef(
    'public.branch_admin_save_attendance(uuid,date,jsonb)'::regprocedure
  );
  if position('''sick_leave''' in v_definition) = 0 then
    if position(v_old_statuses in v_definition) = 0 then
      raise exception 'Branch attendance status validation is not in the expected format';
    end if;
    v_definition := replace(v_definition, v_old_statuses, v_new_statuses);
  end if;
  if position('''emergency_leave''' in v_definition) = 0 then
    raise exception 'Branch attendance status validation is not in the expected format';
  end if;

  if position(v_old_start in v_definition) > 0
    and position(v_old_range in v_definition) > 0 then
    v_definition := replace(v_definition, v_old_start, v_new_start);
    v_definition := replace(v_definition, v_old_range, v_new_range);
    v_definition := replace(
      v_definition,
      'Attendance date is covered by an approved Leave with Pay request',
      'Attendance date is covered by a filed leave request'
    );
    execute v_definition;
  elsif position('and leave_request.leave_type <> v_status' in v_definition) = 0 then
    raise exception 'Branch attendance save validation is not in the expected format';
  else
    execute v_definition;
  end if;
end;
$$;

do $$
declare
  v_definition text;
  v_old_start constant text := 'if v_status <> ''vl_with_pay'' and exists (';
  v_new_start constant text := 'if exists (';
  v_old_range constant text :=
    'and p_attendance_date between leave_request.start_date and leave_request.end_date';
  v_new_range constant text :=
    E'and p_attendance_date between leave_request.start_date and leave_request.end_date\n        and leave_request.leave_type <> v_status';
begin
  v_definition := pg_get_functiondef(
    'public.tafi_admin_save_attendance(uuid,uuid,date,jsonb)'::regprocedure
  );
  if position(v_old_start in v_definition) > 0
    and position(v_old_range in v_definition) > 0 then
    v_definition := replace(v_definition, v_old_start, v_new_start);
    v_definition := replace(v_definition, v_old_range, v_new_range);
    v_definition := replace(
      v_definition,
      'Attendance date is covered by an approved Leave with Pay request',
      'Attendance date is covered by a filed leave request'
    );
    execute v_definition;
  elsif position('and leave_request.leave_type <> v_status' in v_definition) = 0 then
    raise exception 'TAFI Admin attendance save validation is not in the expected format';
  else
    execute v_definition;
  end if;
end;
$$;

revoke all on function public.branch_admin_list_employee_leave_requests(uuid) from public;
revoke all on function public.branch_admin_file_employee_leave_request(uuid, text, date, date, text, text, jsonb) from public;
revoke all on function public.branch_admin_get_employee_leave_request_attachment(uuid, uuid) from public;
revoke all on function public.tafi_admin_list_employee_leave_requests(uuid, uuid) from public;
revoke all on function public.tafi_admin_file_employee_leave_request(uuid, uuid, text, date, date, text, text, jsonb) from public;
revoke all on function public.tafi_admin_update_employee_leave_request_type(uuid, uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.tafi_admin_get_employee_leave_request_attachment(uuid, uuid) from public;
revoke all on function public.file_employee_leave_request_internal(uuid, uuid, uuid, text, date, date, text, text, jsonb) from public, anon, authenticated;

grant execute on function public.branch_admin_list_employee_leave_requests(uuid) to anon, authenticated;
grant execute on function public.branch_admin_file_employee_leave_request(uuid, text, date, date, text, text, jsonb) to anon, authenticated;
grant execute on function public.branch_admin_get_employee_leave_request_attachment(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_list_employee_leave_requests(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_file_employee_leave_request(uuid, uuid, text, date, date, text, text, jsonb) to anon, authenticated;
grant execute on function public.tafi_admin_update_employee_leave_request_type(uuid, uuid, uuid, text) to anon, authenticated;
grant execute on function public.tafi_admin_get_employee_leave_request_attachment(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: branch_employee_personal_information.sql =====
begin;

-- Run after branch_employee_leave_credits.sql and tafi_employee_emergency_contacts.sql.
alter table public.employee
  add column if not exists place_of_birth text,
  add column if not exists civil_status text,
  add column if not exists emergency_contact_name text,
  add column if not exists emergency_contact_number text,
  add column if not exists emergency_contact_relationship text;

drop function if exists public.branch_admin_list_employees(uuid);

create function public.branch_admin_list_employees(p_session_token uuid)
returns table (
  employee_code text,
  name text,
  employee_position text,
  daily_rate numeric,
  today_status text,
  address text,
  place_of_birth text,
  gender text,
  civil_status text,
  birthday date,
  email text,
  phone text,
  emergency_contact_name text,
  emergency_contact_number text,
  emergency_contact_relationship text,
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
         employee.daily_rate,
         coalesce(attendance.status, 'not_marked'),
         employee.address,
         employee.place_of_birth,
         employee.gender,
         employee.civil_status,
         employee.birthday,
         employee.email,
         employee.phone,
         employee.emergency_contact_name,
         employee.emergency_contact_number,
         employee.emergency_contact_relationship,
         employee.tin_number,
         employee.sss_number,
         employee.pagibig_number,
         employee.philhealth_number,
         employee.employment_classification,
         employee.hire_date,
         employee.probationary_start_date,
         employee.regular_start_date
  from public.employee as employee
  left join public.employee_attendance as attendance
    on attendance.employee_id = employee.id
    and attendance.attendance_date = current_date
  where employee.branch_id = v_branch_id
    and employee.employment_status = 'active'
  order by employee.name;
end;
$$;

revoke all on function public.branch_admin_list_employees(uuid) from public;
grant execute on function public.branch_admin_list_employees(uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: super_admin_guest_accounts.sql =====
begin;

-- Run after super_admin_login.sql, tafi_employee_emergency_contacts.sql, and tafi_employee_documents.sql.
create table if not exists public.guest_account (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  email text not null,
  password_hash text not null,
  created_at timestamptz not null default now()
);

create unique index if not exists guest_account_email_lower_idx
  on public.guest_account (lower(email));

alter table public.guest_account enable row level security;
revoke all on table public.guest_account from public, anon, authenticated;

create table if not exists public.guest_session (
  session_token uuid primary key default gen_random_uuid(),
  guest_account_id uuid not null references public.guest_account(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);

alter table public.guest_session enable row level security;
revoke all on table public.guest_session from public, anon, authenticated;

create or replace function public.super_admin_list_guest_accounts(
  p_super_admin_email text,
  p_super_admin_password text
)
returns table (
  guest_account_id uuid,
  guest_name text,
  guest_email text,
  created_at timestamptz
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
  select guest.id, guest.name, guest.email, guest.created_at
  from public.guest_account as guest
  order by guest.created_at desc;
end;
$$;

create or replace function public.super_admin_create_guest_account(
  p_super_admin_email text,
  p_super_admin_password text,
  p_guest_name text,
  p_guest_email text,
  p_guest_password text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  new_guest_account_id uuid;
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(p_super_admin_password, account.password_hash)
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if nullif(trim(p_guest_name), '') is null
    or nullif(trim(p_guest_email), '') is null
    or nullif(p_guest_password, '') is null then
    raise exception 'Guest name, email, and password are required';
  end if;

  if length(p_guest_password) < 8 then
    raise exception 'Guest password must be at least 8 characters';
  end if;

  if exists (
    select 1
    from public.guest_account
    where lower(email) = lower(trim(p_guest_email))
  ) then
    raise exception 'A Guest account with this email already exists';
  end if;

  insert into public.guest_account (name, email, password_hash)
  values (
    trim(p_guest_name),
    lower(trim(p_guest_email)),
    extensions.crypt(p_guest_password, extensions.gen_salt('bf'))
  )
  returning id into new_guest_account_id;

  return new_guest_account_id;
end;
$$;

create or replace function public.guest_login(
  p_email text,
  p_password text
)
returns table (
  session_token uuid,
  guest_account_id uuid,
  guest_name text,
  guest_email text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_guest_account_id uuid;
  v_guest_name text;
  v_guest_email text;
  v_session_token uuid;
begin
  select guest.id, guest.name, guest.email
  into v_guest_account_id, v_guest_name, v_guest_email
  from public.guest_account as guest
  where lower(guest.email) = lower(trim(p_email))
    and guest.password_hash = extensions.crypt(p_password, guest.password_hash)
  limit 1;

  if not found then
    raise exception 'Invalid Guest email or password' using errcode = '28000';
  end if;

  insert into public.guest_session as created_session (guest_account_id)
  values (v_guest_account_id)
  returning created_session.session_token into v_session_token;

  return query
  select v_session_token, v_guest_account_id, v_guest_name, v_guest_email;
end;
$$;

create or replace function public.guest_logout(p_session_token uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.guest_session
  where session_token = p_session_token;
$$;

create or replace function public.guest_list_employee_branches(p_session_token uuid)
returns table (
  branch_id uuid,
  branch_name text,
  branch_location text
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
  select branch.id, branch.name, branch.location
  from public.branch as branch
  order by branch.name;
end;
$$;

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

create or replace function public.guest_get_employee_photo(
  p_session_token uuid,
  p_employee_id uuid
)
returns table (content_type text, photo_base64 text)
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
  select photo.content_type, replace(encode(photo.image_data, 'base64'), E'\n', '')
  from public.employee_profile_photo as photo
  where photo.employee_id = p_employee_id;
end;
$$;

create or replace function public.guest_list_employee_attendance(
  p_session_token uuid,
  p_branch_id uuid,
  p_start_date date,
  p_end_date date
)
returns table (
  employee_code text,
  attendance_date date,
  shift text,
  status text,
  late_minutes integer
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

  if p_branch_id is null
    or p_start_date is null
    or p_end_date is null
    or p_end_date < p_start_date then
    raise exception 'A valid branch and attendance date range are required';
  end if;

  if not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  return query
  select employee.employee_code, attendance.attendance_date,
    attendance.shift, attendance.status, attendance.late_minutes
  from public.employee_attendance as attendance
  join public.employee as employee on employee.id = attendance.employee_id
  where employee.branch_id = p_branch_id
    and attendance.attendance_date between p_start_date and p_end_date
  order by employee.employee_code, attendance.attendance_date;
end;
$$;

create or replace function public.guest_list_overtime_hours(
  p_session_token uuid,
  p_branch_id uuid,
  p_period_start date,
  p_period_end date
)
returns table (
  employee_code text,
  overtime_date date,
  hours numeric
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

  if p_branch_id is null
    or p_period_start is null
    or p_period_end is null
    or p_period_end < p_period_start then
    raise exception 'A valid branch and overtime date range are required';
  end if;

  if not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  return query
  select overtime.employee_code, overtime.overtime_date, overtime.hours
  from public.branch_employee_overtime_hours as overtime
  where overtime.branch_id = p_branch_id
    and overtime.overtime_date between p_period_start and p_period_end
  order by overtime.overtime_date desc, overtime.employee_code;
end;
$$;

create or replace function public.guest_list_undertime_deductions(
  p_session_token uuid,
  p_branch_id uuid,
  p_period_start date,
  p_period_end date
)
returns table (
  employee_code text,
  undertime_minutes integer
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

  if p_branch_id is null
    or p_period_start is null
    or p_period_end is null
    or p_period_end < p_period_start then
    raise exception 'A valid branch and undertime date range are required';
  end if;

  if not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  return query
  select deduction.employee_code, deduction.undertime_minutes
  from public.branch_employee_undertime_deduction as deduction
  where deduction.branch_id = p_branch_id
    and deduction.period_start >= p_period_start
    and deduction.period_end <= p_period_end
  order by deduction.period_start, deduction.employee_code;
end;
$$;

create or replace function public.guest_list_employee_contributions(
  p_session_token uuid,
  p_branch_id uuid
)
returns table (
  employee_code text,
  sss numeric,
  philhealth numeric,
  pagibig numeric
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

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  return query
  select contribution.employee_code, contribution.sss,
    contribution.philhealth, contribution.pagibig
  from public.branch_employee_contribution as contribution
  where contribution.branch_id = p_branch_id
  order by contribution.employee_code;
end;
$$;

revoke all on function public.super_admin_list_guest_accounts(text, text) from public;
revoke all on function public.super_admin_create_guest_account(text, text, text, text, text) from public;
revoke all on function public.guest_login(text, text) from public;
revoke all on function public.guest_logout(uuid) from public;
revoke all on function public.guest_list_employee_branches(uuid) from public;
revoke all on function public.guest_list_employees(uuid) from public;
revoke all on function public.guest_list_employee_rankings(uuid, date, date) from public;
revoke all on function public.guest_list_employee_documents(uuid, uuid) from public;
revoke all on function public.guest_get_employee_document(uuid, uuid) from public;
revoke all on function public.guest_get_employee_photo(uuid, uuid) from public;
revoke all on function public.guest_list_employee_attendance(uuid, uuid, date, date) from public;
revoke all on function public.guest_list_overtime_hours(uuid, uuid, date, date) from public;
revoke all on function public.guest_list_undertime_deductions(uuid, uuid, date, date) from public;
revoke all on function public.guest_list_employee_contributions(uuid, uuid) from public;

grant execute on function public.super_admin_list_guest_accounts(text, text) to anon, authenticated;
grant execute on function public.super_admin_create_guest_account(text, text, text, text, text) to anon, authenticated;
grant execute on function public.guest_login(text, text) to anon, authenticated;
grant execute on function public.guest_logout(uuid) to anon, authenticated;
grant execute on function public.guest_list_employee_branches(uuid) to anon, authenticated;
grant execute on function public.guest_list_employees(uuid) to anon, authenticated;
grant execute on function public.guest_list_employee_rankings(uuid, date, date) to anon, authenticated;
grant execute on function public.guest_list_employee_documents(uuid, uuid) to anon, authenticated;
grant execute on function public.guest_get_employee_document(uuid, uuid) to anon, authenticated;
grant execute on function public.guest_get_employee_photo(uuid, uuid) to anon, authenticated;
grant execute on function public.guest_list_employee_attendance(uuid, uuid, date, date) to anon, authenticated;
grant execute on function public.guest_list_overtime_hours(uuid, uuid, date, date) to anon, authenticated;
grant execute on function public.guest_list_undertime_deductions(uuid, uuid, date, date) to anon, authenticated;
grant execute on function public.guest_list_employee_contributions(uuid, uuid) to anon, authenticated;

commit;
