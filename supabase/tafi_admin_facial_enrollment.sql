-- Run after branch_automatic_facial_attendance.sql and tafi_admin_management.sql.
begin;

do $$
begin
  if to_regclass('public.branch_employee_face_template') is null
    or to_regclass('public.branch_facial_tablet_enrollment_request') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Run branch_automatic_facial_attendance.sql and tafi_admin_management.sql first.';
  end if;
end;
$$;

alter table public.branch_employee_face_template
  alter column consented_by_branch_admin_id drop not null,
  add column if not exists consented_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict;

alter table public.branch_facial_tablet_enrollment_request
  alter column consented_by_branch_admin_id drop not null,
  add column if not exists consented_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict;

create or replace function public.tafi_admin_list_face_enrollment_employees(
  p_session_token uuid,
  p_branch_id uuid
)
returns table (
  employee_id uuid,
  employee_code text,
  employee_name text,
  profile_count integer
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
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Choose a valid branch';
  end if;

  return query
  select employee.id,
         employee.employee_code,
         employee.name::text,
         count(template.profile_slot)::integer
  from public.employee as employee
  left join public.branch_employee_face_template as template
    on template.branch_id = employee.branch_id
    and template.employee_id = employee.id
  where employee.branch_id = p_branch_id
    and employee.employment_status = 'active'
  group by employee.id, employee.employee_code, employee.name
  order by employee.name, employee.employee_code;
end;
$$;

create or replace function public.tafi_admin_list_face_enrollments(
  p_session_token uuid,
  p_branch_id uuid
)
returns table (
  employee_code text,
  employee_name text,
  enrolled_at timestamptz,
  profile_count integer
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
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Choose a valid branch';
  end if;

  return query
  select employee.employee_code,
         employee.name::text,
         max(template.enrolled_at),
         count(*)::integer
  from public.branch_employee_face_template as template
  join public.employee
    on employee.id = template.employee_id
    and employee.branch_id = template.branch_id
  where template.branch_id = p_branch_id
    and employee.employment_status = 'active'
  group by employee.employee_code, employee.name
  order by employee.name, employee.employee_code;
end;
$$;

create or replace function public.tafi_admin_get_facial_attendance_progress(
  p_session_token uuid,
  p_branch_id uuid,
  p_attendance_date date
)
returns table (
  employee_code text,
  employee_name text,
  shift text,
  scans_completed integer,
  scans_required integer,
  next_action text,
  attendance_status text,
  is_invalid boolean,
  late_minutes integer,
  shift_1_in_at timestamptz,
  shift_1_out_at timestamptz,
  shift_2_in_at timestamptz,
  shift_2_out_at timestamptz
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
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Choose a valid branch';
  end if;
  if p_attendance_date is distinct from timezone('Asia/Manila', now())::date then
    raise exception 'Facial attendance progress is only available for today';
  end if;

  perform public.branch_expire_facial_attendance_scans(p_branch_id, p_attendance_date);

  return query
  select employee.employee_code,
         employee.name::text,
         scan_state.shift,
         coalesce(scan_state.scans_completed, 0)::integer,
         case
           when scan_state.shift = '1pm-9pm' then 2
           when scan_state.shift is not null then 4
           else 0
         end,
         case
           when scan_state.is_invalid then 'INVALID'
           when scan_state.next_punch_number = 1 then 'IN_SHIFT_1'
           when scan_state.next_punch_number = 2 then 'OUT_SHIFT_1'
           when scan_state.next_punch_number = 3 then 'IN_SHIFT_2'
           when scan_state.next_punch_number = 4 then 'OUT_SHIFT_2'
           when scan_state.next_punch_number = 5 then 'COMPLETE'
           else 'SELECT_SHIFT'
         end,
         coalesce(attendance.status, 'not_marked'),
         coalesce(scan_state.is_invalid, false),
         coalesce(scan_state.late_minutes, 0),
         punch_times.shift_1_in_at,
         punch_times.shift_1_out_at,
         punch_times.shift_2_in_at,
         punch_times.shift_2_out_at
  from public.employee
  left join public.branch_facial_attendance_scan_state as scan_state
    on scan_state.branch_id = employee.branch_id
    and scan_state.employee_id = employee.id
    and scan_state.attendance_date = p_attendance_date
  left join public.employee_attendance as attendance
    on attendance.employee_id = employee.id
    and attendance.attendance_date = p_attendance_date
  left join lateral (
    select
      max(punch.recorded_at) filter (where punch.punch_number = 1) as shift_1_in_at,
      max(punch.recorded_at) filter (where punch.punch_number = 2) as shift_1_out_at,
      max(punch.recorded_at) filter (where punch.punch_number = 3) as shift_2_in_at,
      max(punch.recorded_at) filter (where punch.punch_number = 4) as shift_2_out_at
    from public.branch_facial_attendance_punch as punch
    where punch.branch_id = employee.branch_id
      and punch.employee_id = employee.id
      and punch.attendance_date = p_attendance_date
  ) as punch_times on true
  where employee.branch_id = p_branch_id
    and employee.employment_status = 'active'
  order by employee.name, employee.employee_code;
end;
$$;

create or replace function public.tafi_admin_create_facial_enrollment_request(
  p_session_token uuid,
  p_branch_id uuid,
  p_employee_code text,
  p_consent boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_employee_id uuid;
  v_request_id uuid;
  v_profile_slot smallint;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Choose a valid branch';
  end if;
  if p_consent is distinct from true then
    raise exception 'Confirm that the employee has agreed to face enrollment';
  end if;
  if p_employee_code is null or length(trim(p_employee_code)) = 0 then
    raise exception 'Select an active employee before requesting tablet enrollment';
  end if;

  select employee.id
  into v_employee_id
  from public.employee
  where employee.branch_id = p_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active';
  if not found then
    raise exception 'Active employee was not found in this branch';
  end if;

  perform 1
  from public.branch
  where id = p_branch_id
  for update;

  select candidate.profile_slot
  into v_profile_slot
  from (values (1::smallint), (2::smallint)) as candidate(profile_slot)
  where not exists (
    select 1
    from public.branch_employee_face_template as template
    where template.branch_id = p_branch_id
      and template.employee_id = v_employee_id
      and template.profile_slot = candidate.profile_slot
  )
  order by candidate.profile_slot
  limit 1;
  if not found then
    v_profile_slot := 2;
  end if;

  if not exists (
    select 1
    from public.branch_facial_tablet_presence as presence
    where presence.branch_id = p_branch_id
      and presence.last_seen_at > now() - interval '20 seconds'
  ) then
    raise exception 'Tablet is not connected. Open the attendance tablet before requesting enrollment';
  end if;

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'expired',
    expired_at = now()
  where request.branch_id = p_branch_id
    and request.status in ('pending', 'claimed')
    and request.expires_at <= now();

  if exists (
    select 1
    from public.branch_facial_tablet_enrollment_request as request
    where request.branch_id = p_branch_id
      and request.status = 'claimed'
  ) then
    raise exception 'An employee enrollment is already open on the tablet';
  end if;

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'cancelled',
    cancelled_at = now()
  where request.branch_id = p_branch_id
    and request.status = 'pending';

  insert into public.branch_facial_tablet_enrollment_request (
    branch_id,
    employee_id,
    employee_code,
    profile_slot,
    consented_by_tafi_admin_id,
    consented_at
  )
  values (
    p_branch_id,
    v_employee_id,
    trim(p_employee_code),
    v_profile_slot,
    v_admin_id,
    now()
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

create or replace function public.tafi_admin_delete_face_template(
  p_session_token uuid,
  p_branch_id uuid,
  p_employee_code text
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
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id)
    or p_employee_code is null
    or length(trim(p_employee_code)) = 0 then
    raise exception 'Choose a valid branch and employee';
  end if;

  delete from public.branch_employee_face_template as template
  using public.employee
  where template.employee_id = employee.id
    and template.branch_id = p_branch_id
    and employee.branch_id = p_branch_id
    and employee.employee_code = trim(p_employee_code);
  return found;
end;
$$;

create or replace function public.branch_admin_save_face_template_for_request(
  p_session_token uuid,
  p_request_id uuid,
  p_embedding jsonb,
  p_consent boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_employee_id uuid;
  v_employee_code text;
  v_consented_by_branch_admin_id uuid;
  v_consented_by_tafi_admin_id uuid;
  v_consented_at timestamptz;
  v_profile_slot smallint;
begin
  select branch_admin.id, branch_admin.branch_id
  into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_consent is distinct from true then
    raise exception 'The employee must consent before face enrollment';
  end if;
  if jsonb_typeof(p_embedding) is distinct from 'array' then
    raise exception 'A valid face template is required';
  end if;
  if jsonb_array_length(p_embedding) < 16 or jsonb_array_length(p_embedding) > 2048
    or exists (
      select 1
      from jsonb_array_elements(p_embedding) as elements(element)
      where jsonb_typeof(elements.element) <> 'number'
    ) then
    raise exception 'A valid face template is required';
  end if;

  select request.employee_id,
         request.employee_code,
         request.consented_by_branch_admin_id,
         request.consented_by_tafi_admin_id,
         request.consented_at,
         request.profile_slot
  into v_employee_id,
       v_employee_code,
       v_consented_by_branch_admin_id,
       v_consented_by_tafi_admin_id,
       v_consented_at,
       v_profile_slot
  from public.branch_facial_tablet_enrollment_request as request
  where request.id = p_request_id
    and request.branch_id = v_branch_id
    and request.status = 'claimed'
    and request.claimed_by_branch_admin_id = v_admin_id
    and request.expires_at > now()
  for update;

  if not found then
    raise exception 'This tablet enrollment request is no longer active';
  end if;

  select employee.employee_code
  into v_employee_code
  from public.employee
  where employee.id = v_employee_id
    and employee.branch_id = v_branch_id
    and employee.employment_status = 'active';
  if not found then
    raise exception 'Active employee was not found in this branch';
  end if;

  insert into public.branch_employee_face_template (
    branch_id,
    employee_id,
    profile_slot,
    embedding,
    consented_at,
    consented_by_branch_admin_id,
    consented_by_tafi_admin_id,
    enrolled_at
  )
  values (
    v_branch_id,
    v_employee_id,
    v_profile_slot,
    p_embedding,
    v_consented_at,
    v_consented_by_branch_admin_id,
    v_consented_by_tafi_admin_id,
    now()
  )
  on conflict (branch_id, employee_id, profile_slot) do update
  set embedding = excluded.embedding,
    consented_at = excluded.consented_at,
    consented_by_branch_admin_id = excluded.consented_by_branch_admin_id,
    consented_by_tafi_admin_id = excluded.consented_by_tafi_admin_id,
    enrolled_at = now();

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'completed',
    completed_at = now()
  where request.id = p_request_id;

  return v_employee_code;
end;
$$;

revoke all on function public.tafi_admin_list_face_enrollment_employees(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_face_enrollments(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_get_facial_attendance_progress(uuid, uuid, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_facial_enrollment_request(uuid, uuid, text, boolean)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_face_template(uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.branch_admin_save_face_template(uuid, text, jsonb, boolean)
  from public, anon, authenticated;
revoke all on function public.branch_admin_create_facial_enrollment_request(uuid, text, boolean)
  from public, anon, authenticated;
revoke all on function public.branch_admin_delete_face_template(uuid, text)
  from public, anon, authenticated;
revoke all on function public.branch_admin_save_face_template_for_request(uuid, uuid, jsonb, boolean)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_face_enrollment_employees(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_face_enrollments(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_get_facial_attendance_progress(uuid, uuid, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_facial_enrollment_request(uuid, uuid, text, boolean)
  to anon, authenticated;
grant execute on function public.tafi_admin_delete_face_template(uuid, uuid, text)
  to anon, authenticated;
grant execute on function public.branch_admin_save_face_template_for_request(uuid, uuid, jsonb, boolean)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
