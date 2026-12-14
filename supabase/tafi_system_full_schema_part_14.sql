-- TAFI SYSTEM SUPABASE SCHEMA - PART 14 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_automatic_facial_attendance.sql =====
begin;

-- Run after branch_employee_contributions.sql, attendance_period_controls.sql,
-- branch_employee_filed_leave_requests.sql, and
-- attendance_sick_emergency_leave.sql.
-- Face processing stays in the browser; this database stores templates only,
-- never camera images.
create table if not exists public.branch_attendance_input_mode (
  branch_id uuid not null references public.branch(id) on delete cascade,
  attendance_date date not null,
  mode text not null check (mode in ('manual', 'facial')),
  updated_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  updated_at timestamptz not null default now(),
  primary key (branch_id, attendance_date)
);

create table if not exists public.branch_manual_attendance_access (
  branch_id uuid primary key references public.branch(id) on delete cascade,
  manual_enabled boolean not null default true,
  updated_by_tafi_admin_id uuid references public.tafi_admin(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.branch_employee_face_template (
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_id uuid not null references public.employee(id) on delete cascade,
  profile_slot smallint not null default 1 check (profile_slot in (1, 2)),
  embedding jsonb not null check (jsonb_typeof(embedding) = 'array'),
  consented_at timestamptz not null,
  consented_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  enrolled_at timestamptz not null default now(),
  primary key (branch_id, employee_id, profile_slot)
);

alter table public.branch_employee_face_template
  add column if not exists profile_slot smallint not null default 1;

do $$
declare
  v_primary_key_name text;
  v_primary_key_columns text[];
begin
  select constraint_row.conname,
    array_agg(attribute.attname::text order by key_column.ordinality)
  into v_primary_key_name, v_primary_key_columns
  from pg_constraint as constraint_row
  cross join lateral unnest(constraint_row.conkey) with ordinality
    as key_column(attnum, ordinality)
  join pg_attribute as attribute
    on attribute.attrelid = constraint_row.conrelid
    and attribute.attnum = key_column.attnum
  where constraint_row.conrelid = 'public.branch_employee_face_template'::regclass
    and constraint_row.contype = 'p'
  group by constraint_row.conname;

  if v_primary_key_columns is distinct from array['branch_id', 'employee_id', 'profile_slot']::text[] then
    if v_primary_key_name is not null then
      execute format(
        'alter table public.branch_employee_face_template drop constraint %I',
        v_primary_key_name
      );
    end if;
    alter table public.branch_employee_face_template
      add constraint branch_employee_face_template_pkey
      primary key (branch_id, employee_id, profile_slot);
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.branch_employee_face_template'::regclass
      and conname = 'branch_employee_face_template_profile_slot_check'
  ) then
    alter table public.branch_employee_face_template
      add constraint branch_employee_face_template_profile_slot_check
      check (profile_slot in (1, 2));
  end if;
end;
$$;

create table if not exists public.branch_facial_tablet_presence (
  branch_id uuid primary key references public.branch(id) on delete cascade,
  branch_admin_id uuid not null references public.branch_admin(id) on delete cascade,
  last_seen_at timestamptz not null default now()
);

create table if not exists public.branch_facial_tablet_enrollment_request (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_id uuid not null references public.employee(id) on delete cascade,
  employee_code text not null,
  profile_slot smallint not null default 1 check (profile_slot in (1, 2)),
  consented_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  consented_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending', 'claimed', 'completed', 'cancelled', 'expired')),
  claimed_by_branch_admin_id uuid references public.branch_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '10 minutes'),
  claimed_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  expired_at timestamptz
);

alter table public.branch_facial_tablet_enrollment_request
  add column if not exists profile_slot smallint not null default 1;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.branch_facial_tablet_enrollment_request'::regclass
      and conname = 'branch_facial_tablet_enrollment_request_profile_slot_check'
  ) then
    alter table public.branch_facial_tablet_enrollment_request
      add constraint branch_facial_tablet_enrollment_request_profile_slot_check
      check (profile_slot in (1, 2));
  end if;
end;
$$;

create unique index if not exists branch_facial_tablet_active_enrollment_request_idx
  on public.branch_facial_tablet_enrollment_request (branch_id)
  where status in ('pending', 'claimed');

create table if not exists public.branch_facial_attendance_log (
  id bigint generated by default as identity primary key,
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  attendance_date date not null,
  recorded_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  recorded_at timestamptz not null default now(),
  unique (branch_id, employee_code, attendance_date)
);

create table if not exists public.branch_facial_attendance_scan_state (
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_id uuid not null references public.employee(id) on delete cascade,
  employee_code text not null,
  attendance_date date not null,
  shift text not null check (shift in (
    '9am-2pm | 6pm-9pm',
    '11am-4pm | 6pm-9pm',
    '1pm-9pm'
  )),
  next_punch_number smallint not null default 1 check (next_punch_number between 1 and 5),
  scans_completed smallint not null default 0 check (scans_completed between 0 and 4),
  completed_pairs smallint not null default 0 check (completed_pairs between 0 and 2),
  late_minutes integer not null default 0 check (late_minutes >= 0),
  is_invalid boolean not null default false,
  invalidated_at timestamptz,
  created_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  updated_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (branch_id, employee_id, attendance_date)
);

create table if not exists public.branch_facial_attendance_punch (
  id bigint generated by default as identity primary key,
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_id uuid not null references public.employee(id) on delete cascade,
  attendance_date date not null,
  punch_number smallint not null check (punch_number in (1, 2, 3, 4)),
  shift_block smallint not null check (shift_block in (1, 2)),
  punch_type text not null check (punch_type in ('in', 'out')),
  recorded_by_branch_admin_id uuid not null references public.branch_admin(id) on delete restrict,
  recorded_at timestamptz not null default now(),
  constraint branch_facial_attendance_punch_sequence_check check (
    (punch_number in (1, 3) and punch_type = 'in')
    or (punch_number in (2, 4) and punch_type = 'out')
  ),
  unique (branch_id, employee_id, attendance_date, punch_number)
);

create or replace function public.branch_employee_face_template_cleanup()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.employment_status is distinct from 'active' then
    delete from public.branch_employee_face_template
    where employee_id = new.id;
  end if;
  return new;
end;
$$;

drop trigger if exists branch_employee_face_template_cleanup
  on public.employee;
create trigger branch_employee_face_template_cleanup
after update of employment_status on public.employee
for each row execute function public.branch_employee_face_template_cleanup();

alter table public.branch_attendance_input_mode enable row level security;
alter table public.branch_manual_attendance_access enable row level security;
alter table public.branch_employee_face_template enable row level security;
alter table public.branch_facial_tablet_presence enable row level security;
alter table public.branch_facial_tablet_enrollment_request enable row level security;
alter table public.branch_facial_attendance_log enable row level security;
alter table public.branch_facial_attendance_scan_state enable row level security;
alter table public.branch_facial_attendance_punch enable row level security;
revoke all on table public.branch_attendance_input_mode from public, anon, authenticated;
revoke all on table public.branch_manual_attendance_access from public, anon, authenticated;
revoke all on table public.branch_employee_face_template from public, anon, authenticated;
revoke all on table public.branch_facial_tablet_presence from public, anon, authenticated;
revoke all on table public.branch_facial_tablet_enrollment_request from public, anon, authenticated;
revoke all on table public.branch_facial_attendance_log from public, anon, authenticated;
revoke all on table public.branch_facial_attendance_scan_state from public, anon, authenticated;
revoke all on table public.branch_facial_attendance_punch from public, anon, authenticated;

insert into public.branch_facial_attendance_scan_state (
  branch_id, employee_id, employee_code, attendance_date, shift,
  next_punch_number, scans_completed, completed_pairs, late_minutes,
  created_by_branch_admin_id, updated_by_branch_admin_id, created_at, updated_at
)
select facial_log.branch_id,
  employee.id,
  employee.employee_code,
  facial_log.attendance_date,
  attendance.shift,
  5,
  case when attendance.shift = '1pm-9pm' then 2 else 4 end,
  case when attendance.shift = '1pm-9pm' then 1 else 2 end,
  attendance.late_minutes,
  facial_log.recorded_by_branch_admin_id,
  facial_log.recorded_by_branch_admin_id,
  facial_log.recorded_at,
  facial_log.recorded_at
from public.branch_facial_attendance_log as facial_log
join public.employee
  on employee.branch_id = facial_log.branch_id
  and employee.employee_code = facial_log.employee_code
join public.employee_attendance as attendance
  on attendance.employee_id = employee.id
  and attendance.attendance_date = facial_log.attendance_date
where attendance.status in ('present', 'present_late')
  and attendance.shift in (
    '9am-2pm | 6pm-9pm',
    '11am-4pm | 6pm-9pm',
    '1pm-9pm'
  )
on conflict (branch_id, employee_id, attendance_date) do nothing;

create or replace function public.branch_facial_shift_windows(
  p_shift text,
  p_attendance_date date
)
returns table (
  first_start timestamp without time zone,
  first_end timestamp without time zone,
  second_start timestamp without time zone,
  second_end timestamp without time zone,
  required_scans smallint
)
language sql
immutable
set search_path = ''
as $$
  select
    p_attendance_date + case p_shift
      when '9am-2pm | 6pm-9pm' then time '09:00'
      when '11am-4pm | 6pm-9pm' then time '11:00'
      when '1pm-9pm' then time '13:00'
    end,
    p_attendance_date + case p_shift
      when '9am-2pm | 6pm-9pm' then time '14:00'
      when '11am-4pm | 6pm-9pm' then time '16:00'
      when '1pm-9pm' then time '21:00'
    end,
    case when p_shift in ('9am-2pm | 6pm-9pm', '11am-4pm | 6pm-9pm')
      then p_attendance_date + time '18:00' end,
    case when p_shift in ('9am-2pm | 6pm-9pm', '11am-4pm | 6pm-9pm')
      then p_attendance_date + time '21:00' end,
    case when p_shift = '1pm-9pm' then 2::smallint else 4::smallint end;
$$;

create or replace function public.branch_facial_attendance_shift_for_time(
  p_now_local timestamp without time zone
)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_now_local::time >= time '08:45'
      and p_now_local::time < time '10:45' then '9am-2pm | 6pm-9pm'
    when p_now_local::time >= time '10:45'
      and p_now_local::time < time '12:45' then '11am-4pm | 6pm-9pm'
    when p_now_local::time >= time '12:45'
      and p_now_local::time < time '17:45' then '1pm-9pm'
    when p_now_local::time >= time '17:45'
      and p_now_local::time <= time '21:00' then '9am-2pm | 6pm-9pm'
    else null
  end;
$$;

create or replace function public.branch_expire_facial_attendance_scans(
  p_branch_id uuid,
  p_attendance_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_period_start date;
  v_period_end date;
  v_is_locked boolean;
  v_now_local timestamp without time zone := timezone('Asia/Manila', now());
begin
  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(p_attendance_date) as bounds;

  select coalesce(
    control.is_locked,
    v_period_end < timezone('Asia/Manila', now())::date
  )
  into v_is_locked
  from (select 1) as anchor
  left join public.employee_attendance_period_control as control
    on control.branch_id = p_branch_id
    and control.period_start = v_period_start;

  if coalesce(v_is_locked, true) then
    return;
  end if;

  with scan_state_windows as (
    select scan_state.branch_id, scan_state.employee_id, scan_state.attendance_date,
      scan_state.shift, scan_state.next_punch_number, windows.first_end, windows.second_end
    from public.branch_facial_attendance_scan_state as scan_state
    cross join lateral public.branch_facial_shift_windows(
      scan_state.shift, scan_state.attendance_date
    ) as windows
    where scan_state.branch_id = p_branch_id
      and scan_state.attendance_date = p_attendance_date
      and scan_state.is_invalid = false
  ), expired as (
    update public.branch_facial_attendance_scan_state as scan_state
    set is_invalid = true,
      invalidated_at = now(),
      updated_at = now()
    from scan_state_windows as windows
    where scan_state.branch_id = windows.branch_id
      and scan_state.employee_id = windows.employee_id
      and scan_state.attendance_date = windows.attendance_date
      and (
        (windows.next_punch_number = 2
          and v_now_local > case
            when windows.shift = '1pm-9pm'
              then windows.attendance_date + time '23:30'
            else windows.first_end + interval '15 minutes'
          end)
        or (windows.next_punch_number = 4
          and v_now_local > case
            when windows.shift in (
              '9am-2pm | 6pm-9pm',
              '11am-4pm | 6pm-9pm'
            ) then windows.attendance_date + time '23:30'
            else windows.second_end + interval '15 minutes'
          end)
      )
    returning scan_state.employee_id, scan_state.attendance_date
  )
  update public.employee_attendance as attendance
  set status = 'not_marked',
    shift = null,
    late_minutes = 0,
    updated_at = now()
  from expired
  where attendance.employee_id = expired.employee_id
    and attendance.attendance_date = expired.attendance_date
    and attendance.status = 'half_day';

  with missed_first_shift as (
    select scan_state.branch_id, scan_state.employee_id, scan_state.attendance_date
    from public.branch_facial_attendance_scan_state as scan_state
    cross join lateral public.branch_facial_shift_windows(
      scan_state.shift, scan_state.attendance_date
    ) as windows
    where scan_state.branch_id = p_branch_id
      and scan_state.attendance_date = p_attendance_date
      and scan_state.is_invalid = false
      and scan_state.next_punch_number = 1
      and scan_state.scans_completed = 0
      and windows.second_start is not null
      and v_now_local >= windows.first_end + interval '15 minutes'
  )
  update public.branch_facial_attendance_scan_state as scan_state
  set next_punch_number = 3,
    updated_at = now()
  from missed_first_shift
  where scan_state.branch_id = p_branch_id
    and scan_state.employee_id = missed_first_shift.employee_id
    and scan_state.attendance_date = missed_first_shift.attendance_date;
end;
$$;

create or replace function public.tafi_admin_get_manual_attendance_enabled(
  p_session_token uuid,
  p_branch_id uuid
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
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Choose a valid branch';
  end if;

  return coalesce((
    select setting.manual_enabled
    from public.branch_manual_attendance_access as setting
    where setting.branch_id = p_branch_id
  ), true);
end;
$$;

create or replace function public.tafi_admin_set_manual_attendance_enabled(
  p_session_token uuid,
  p_branch_id uuid,
  p_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
begin
  select admin_session.tafi_admin_id into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if v_admin_id is null then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;
  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id)
    or p_enabled is null then
    raise exception 'Choose a valid branch and manual attendance setting';
  end if;

  insert into public.branch_manual_attendance_access (
    branch_id, manual_enabled, updated_by_tafi_admin_id, updated_at
  )
  values (p_branch_id, p_enabled, v_admin_id, now())
  on conflict (branch_id) do update
  set manual_enabled = excluded.manual_enabled,
    updated_by_tafi_admin_id = excluded.updated_by_tafi_admin_id,
    updated_at = now();

  return true;
end;
$$;

create or replace function public.branch_admin_get_manual_attendance_enabled(
  p_session_token uuid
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
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return coalesce((
    select setting.manual_enabled
    from public.branch_manual_attendance_access as setting
    where setting.branch_id = v_branch_id
  ), true);
end;
$$;

create or replace function public.branch_admin_get_attendance_mode(
  p_session_token uuid,
  p_attendance_date date
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_attendance_date is null then
    raise exception 'An attendance date is required';
  end if;

  return coalesce((
    select mode.mode
    from public.branch_attendance_input_mode as mode
    where mode.branch_id = v_branch_id
      and mode.attendance_date = p_attendance_date
  ), 'manual');
end;
$$;

create or replace function public.branch_admin_set_attendance_mode(
  p_session_token uuid,
  p_attendance_date date,
  p_mode text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_period_start date;
  v_period_end date;
  v_is_locked boolean;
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
  if p_attendance_date is distinct from timezone('Asia/Manila', now())::date then
    raise exception 'Attendance mode can only be changed for today';
  end if;
  if p_mode is null or p_mode not in ('manual', 'facial') then
    raise exception 'Select either manual or facial attendance';
  end if;
  if p_mode = 'manual' and not coalesce((
    select setting.manual_enabled
    from public.branch_manual_attendance_access as setting
    where setting.branch_id = v_branch_id
  ), true) then
    raise exception 'Manual attendance has been disabled by TAFI Admin for this branch';
  end if;

  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(p_attendance_date) as bounds;

  select coalesce(
    control.is_locked,
    v_period_end < timezone('Asia/Manila', now())::date
  )
  into v_is_locked
  from (select 1) as anchor
  left join public.employee_attendance_period_control as control
    on control.branch_id = v_branch_id
    and control.period_start = v_period_start;

  if v_is_locked then
    raise exception 'This attendance period is locked';
  end if;

  insert into public.branch_attendance_input_mode (
    branch_id, attendance_date, mode, updated_by_branch_admin_id, updated_at
  )
  values (v_branch_id, p_attendance_date, p_mode, v_admin_id, now())
  on conflict (branch_id, attendance_date) do update
  set mode = excluded.mode,
    updated_by_branch_admin_id = excluded.updated_by_branch_admin_id,
    updated_at = now();

  return p_mode;
end;
$$;

drop function if exists public.branch_admin_list_face_enrollments(uuid);
create function public.branch_admin_list_face_enrollments(
  p_session_token uuid
)
returns table (
  employee_code text,
  enrolled_at timestamptz,
  profile_count integer
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select employee.employee_code,
    max(template.enrolled_at),
    count(*)::integer
  from public.branch_employee_face_template as template
  join public.employee
    on employee.id = template.employee_id
    and employee.branch_id = template.branch_id
  where template.branch_id = v_branch_id
    and employee.employment_status = 'active'
  group by employee.employee_code, employee.name
  order by employee.name, employee.employee_code;
end;
$$;

create or replace function public.branch_admin_list_face_templates(
  p_session_token uuid
)
returns table (
  employee_code text,
  embedding jsonb,
  enrolled_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select employee.employee_code, template.embedding, template.enrolled_at
  from public.branch_employee_face_template as template
  join public.employee
    on employee.id = template.employee_id
    and employee.branch_id = template.branch_id
  where template.branch_id = v_branch_id
    and employee.employment_status = 'active'
  order by employee.name, employee.employee_code;
end;
$$;

create or replace function public.branch_admin_save_face_template(
  p_session_token uuid,
  p_employee_code text,
  p_embedding jsonb,
  p_consent boolean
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
  if p_employee_code is null or length(trim(p_employee_code)) = 0
    or jsonb_typeof(p_embedding) is distinct from 'array' then
    raise exception 'A valid employee and face template are required';
  end if;
  if jsonb_array_length(p_embedding) < 16 or jsonb_array_length(p_embedding) > 2048
    or exists (
    select 1
    from jsonb_array_elements(p_embedding) as elements(element)
    where jsonb_typeof(elements.element) <> 'number'
    ) then
    raise exception 'A valid employee and face template are required';
  end if;

  select employee.id into v_employee_id
  from public.employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active';
  if not found then
    raise exception 'Active employee was not found in this branch';
  end if;

  insert into public.branch_employee_face_template (
    branch_id, employee_id, profile_slot, embedding, consented_at,
    consented_by_branch_admin_id, enrolled_at
  )
  values (
    v_branch_id, v_employee_id, 1, p_embedding, now(), v_admin_id, now()
  )
  on conflict (branch_id, employee_id, profile_slot) do update
  set embedding = excluded.embedding,
    consented_at = now(),
    consented_by_branch_admin_id = excluded.consented_by_branch_admin_id,
    enrolled_at = now();

  return true;
end;
$$;

create or replace function public.branch_admin_create_facial_enrollment_request(
  p_session_token uuid,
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
  v_branch_id uuid;
  v_employee_id uuid;
  v_request_id uuid;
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
    raise exception 'Confirm that the employee has agreed to face enrollment';
  end if;
  if p_employee_code is null or length(trim(p_employee_code)) = 0 then
    raise exception 'Select an active employee before requesting tablet enrollment';
  end if;

  select employee.id
  into v_employee_id
  from public.employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active';
  if not found then
    raise exception 'Active employee was not found in this branch';
  end if;

  perform 1
  from public.branch
  where id = v_branch_id
  for update;

  select candidate.profile_slot
  into v_profile_slot
  from (values (1::smallint), (2::smallint)) as candidate(profile_slot)
  where not exists (
    select 1
    from public.branch_employee_face_template as template
    where template.branch_id = v_branch_id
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
    where presence.branch_id = v_branch_id
      and presence.last_seen_at > now() - interval '20 seconds'
  ) then
    raise exception 'Tablet is not connected. Open the attendance tablet before requesting enrollment';
  end if;

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'expired',
    expired_at = now()
  where request.branch_id = v_branch_id
    and request.status in ('pending', 'claimed')
    and request.expires_at <= now();

  if exists (
    select 1
    from public.branch_facial_tablet_enrollment_request as request
    where request.branch_id = v_branch_id
      and request.status = 'claimed'
  ) then
    raise exception 'An employee enrollment is already open on the tablet';
  end if;

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'cancelled',
    cancelled_at = now()
  where request.branch_id = v_branch_id
    and request.status = 'pending';

  insert into public.branch_facial_tablet_enrollment_request (
    branch_id, employee_id, employee_code, profile_slot,
    consented_by_branch_admin_id, consented_at
  )
  values (
    v_branch_id, v_employee_id, trim(p_employee_code), v_profile_slot, v_admin_id, now()
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

drop function if exists public.branch_admin_poll_facial_enrollment_request(uuid);
create function public.branch_admin_poll_facial_enrollment_request(
  p_session_token uuid
)
returns table (
  request_id uuid,
  employee_code text,
  employee_name text,
  expires_at timestamptz,
  profile_slot smallint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_request_id uuid;
  v_employee_id uuid;
  v_employee_code text;
  v_expires_at timestamptz;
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

  insert into public.branch_facial_tablet_presence (
    branch_id, branch_admin_id, last_seen_at
  )
  values (v_branch_id, v_admin_id, now())
  on conflict (branch_id) do update
  set branch_admin_id = excluded.branch_admin_id,
    last_seen_at = now();

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'expired',
    expired_at = now()
  where request.branch_id = v_branch_id
    and request.status in ('pending', 'claimed')
    and request.expires_at <= now();

  select request.id, request.employee_id, request.employee_code, request.expires_at, request.profile_slot
  into v_request_id, v_employee_id, v_employee_code, v_expires_at, v_profile_slot
  from public.branch_facial_tablet_enrollment_request as request
  join public.employee
    on employee.id = request.employee_id
    and employee.branch_id = request.branch_id
    and employee.employment_status = 'active'
  where request.branch_id = v_branch_id
    and request.status = 'pending'
    and request.expires_at > now()
  order by request.created_at
  limit 1
  for update of request skip locked;

  if not found then
    select request.id, request.employee_id, request.employee_code, request.expires_at, request.profile_slot
    into v_request_id, v_employee_id, v_employee_code, v_expires_at, v_profile_slot
    from public.branch_facial_tablet_enrollment_request as request
    join public.employee
      on employee.id = request.employee_id
      and employee.branch_id = request.branch_id
      and employee.employment_status = 'active'
    where request.branch_id = v_branch_id
      and request.status = 'claimed'
      and request.claimed_by_branch_admin_id = v_admin_id
      and request.expires_at > now()
    order by request.claimed_at desc
    limit 1;

    if not found then
      return;
    end if;

    return query
    select v_request_id, v_employee_code, employee.name::text, v_expires_at, v_profile_slot
    from public.employee
    where employee.id = v_employee_id
      and employee.branch_id = v_branch_id
      and employee.employment_status = 'active';
    return;
  end if;

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'claimed',
    claimed_by_branch_admin_id = v_admin_id,
    claimed_at = now()
  where request.id = v_request_id;

  return query
  select v_request_id, v_employee_code, employee.name::text, v_expires_at, v_profile_slot
  from public.employee
  where employee.id = v_employee_id
    and employee.branch_id = v_branch_id
    and employee.employment_status = 'active';
end;
$$;

create or replace function public.branch_admin_cancel_facial_enrollment_request(
  p_session_token uuid,
  p_request_id uuid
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

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'cancelled',
    cancelled_at = now()
  where request.id = p_request_id
    and request.branch_id = v_branch_id
    and request.status = 'claimed'
    and request.claimed_by_branch_admin_id = v_admin_id;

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

  select request.employee_id, request.employee_code,
    request.consented_by_branch_admin_id, request.consented_at, request.profile_slot
  into v_employee_id, v_employee_code,
    v_consented_by_branch_admin_id, v_consented_at, v_profile_slot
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
    branch_id, employee_id, profile_slot, embedding, consented_at,
    consented_by_branch_admin_id, enrolled_at
  )
  values (
    v_branch_id, v_employee_id, v_profile_slot, p_embedding, v_consented_at,
    v_consented_by_branch_admin_id, now()
  )
  on conflict (branch_id, employee_id, profile_slot) do update
  set embedding = excluded.embedding,
    consented_at = excluded.consented_at,
    consented_by_branch_admin_id = excluded.consented_by_branch_admin_id,
    enrolled_at = now();

  update public.branch_facial_tablet_enrollment_request as request
  set status = 'completed',
    completed_at = now()
  where request.id = p_request_id;

  return v_employee_code;
end;
$$;

create or replace function public.branch_admin_delete_face_template(
  p_session_token uuid,
  p_employee_code text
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
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  delete from public.branch_employee_face_template as template
  using public.employee
  where template.employee_id = employee.id
    and template.branch_id = v_branch_id
    and employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code);
  return found;
end;
$$;

drop function if exists public.branch_admin_mark_facial_attendance(uuid, date, text, text);

create or replace function public.branch_admin_mark_facial_attendance(
  p_session_token uuid,
  p_attendance_date date,
  p_employee_code text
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
  v_now_local timestamp without time zone := timezone('Asia/Manila', now());
  v_period_start date;
  v_period_end date;
  v_is_locked boolean;
  v_resolved_shift text;
  v_shift_windows record;
  v_scan_state public.branch_facial_attendance_scan_state%rowtype;
  v_has_state boolean;
  v_has_attendance boolean;
  v_existing_attendance_status text;
  v_next_punch_number smallint;
  v_shift_block smallint;
  v_punch_type text;
  v_shift_start timestamp without time zone;
  v_window_start timestamp without time zone;
  v_window_end timestamp without time zone;
  v_late_minutes integer := 0;
  v_scans_completed smallint;
  v_completed_pairs smallint;
  v_new_status text;
  v_attendance_late_minutes integer;
  v_daily_rate numeric;
  v_affected_rows integer;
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
  if p_attendance_date is distinct from timezone('Asia/Manila', now())::date then
    raise exception 'Facial attendance can only mark today';
  end if;
  if not exists (
    select 1
    from public.branch_attendance_input_mode as mode
    where mode.branch_id = v_branch_id
      and mode.attendance_date = p_attendance_date
      and mode.mode = 'facial'
  ) then
    raise exception 'Automatic facial attendance is not active for today';
  end if;
  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(p_attendance_date) as bounds;

  select coalesce(
    control.is_locked,
    v_period_end < timezone('Asia/Manila', now())::date
  )
  into v_is_locked
  from (select 1) as anchor
  left join public.employee_attendance_period_control as control
    on control.branch_id = v_branch_id
    and control.period_start = v_period_start;

  if coalesce(v_is_locked, true) then
    raise exception 'This attendance period is locked';
  end if;

  select employee.id, employee.daily_rate
  into v_employee_id, v_daily_rate
  from public.employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code)
    and employee.employment_status = 'active';

  if not found then
    raise exception 'Active employee was not found in this branch';
  end if;
  if not exists (
    select 1
    from public.branch_employee_face_template as template
    where template.branch_id = v_branch_id
      and template.employee_id = v_employee_id
  ) then
    raise exception 'This employee does not have a face enrollment';
  end if;
  if exists (
    select 1
    from public.branch_employee_leave_request as leave_request
    where leave_request.branch_id = v_branch_id
      and leave_request.employee_code = trim(p_employee_code)
      and leave_request.status = 'approved'
      and p_attendance_date between leave_request.start_date and leave_request.end_date
  ) then
    raise exception 'This employee has approved leave for today';
  end if;

  perform public.branch_expire_facial_attendance_scans(v_branch_id, p_attendance_date);

  select scan_state.*
  into v_scan_state
  from public.branch_facial_attendance_scan_state as scan_state
  where scan_state.branch_id = v_branch_id
    and scan_state.employee_id = v_employee_id
    and scan_state.attendance_date = p_attendance_date
  for update;
  v_has_state := found;

  select attendance.status
  into v_existing_attendance_status
  from public.employee_attendance as attendance
  where attendance.employee_id = v_employee_id
    and attendance.attendance_date = p_attendance_date
  for update;
  v_has_attendance := found;

  if not v_has_state then
    if v_has_attendance and v_existing_attendance_status <> 'not_marked' then
      return 'already_recorded';
    end if;
    if exists (
      select 1
      from public.branch_facial_attendance_log as facial_log
      where facial_log.branch_id = v_branch_id
        and facial_log.employee_code = trim(p_employee_code)
        and facial_log.attendance_date = p_attendance_date
    ) then
      return 'already_recorded';
    end if;

    v_resolved_shift := public.branch_facial_attendance_shift_for_time(v_now_local);
    if v_resolved_shift is null then
      raise exception 'The system could not determine a shift from this scan time. Scan during a shift entry window or contact the Branch Admin';
    end if;

    select *
    into v_shift_windows
    from public.branch_facial_shift_windows(v_resolved_shift, p_attendance_date);

    v_next_punch_number := 1;
    if v_shift_windows.second_start is not null
      and v_now_local >= v_shift_windows.first_end + interval '15 minutes' then
      v_next_punch_number := 3;
    end if;

    insert into public.branch_facial_attendance_scan_state (
      branch_id, employee_id, employee_code, attendance_date, shift,
      next_punch_number, created_by_branch_admin_id, updated_by_branch_admin_id
    )
    values (
      v_branch_id, v_employee_id, trim(p_employee_code), p_attendance_date, v_resolved_shift,
      v_next_punch_number, v_admin_id, v_admin_id
    )
    on conflict (branch_id, employee_id, attendance_date) do nothing;

    select scan_state.*
    into v_scan_state
    from public.branch_facial_attendance_scan_state as scan_state
    where scan_state.branch_id = v_branch_id
      and scan_state.employee_id = v_employee_id
      and scan_state.attendance_date = p_attendance_date
    for update;
    v_resolved_shift := v_scan_state.shift;

    select *
    into v_shift_windows
    from public.branch_facial_shift_windows(v_resolved_shift, p_attendance_date);
  else
    v_resolved_shift := v_scan_state.shift;

    select *
    into v_shift_windows
    from public.branch_facial_shift_windows(v_resolved_shift, p_attendance_date);
  end if;

  if v_scan_state.is_invalid then
    return 'invalid';
  end if;
  if v_scan_state.next_punch_number = 5 then
    return 'already_recorded';
  end if;

  if v_scan_state.completed_pairs = 0
    and v_has_attendance
    and v_existing_attendance_status <> 'not_marked' then
    return 'already_recorded';
  end if;
  if v_scan_state.completed_pairs > 0
    and v_has_attendance
    and v_existing_attendance_status not in ('half_day', 'present', 'present_late') then
    raise exception 'Attendance was changed by an administrator; ask TAFI Admin to review before scanning again';
  end if;

  v_next_punch_number := v_scan_state.next_punch_number;
  if v_next_punch_number in (1, 3) then
    v_punch_type := 'in';
    v_shift_block := case when v_next_punch_number = 1 then 1 else 2 end;
    v_shift_start := case
      when v_shift_block = 1 then v_shift_windows.first_start
      else v_shift_windows.second_start
    end;
    v_window_start := v_shift_start - interval '15 minutes';
    v_window_end := case
      when v_shift_block = 1 then v_shift_windows.first_end
      else v_shift_windows.second_end
    end;
    if v_window_start is null or v_window_end is null then
      raise exception 'This shift does not have another scan-in period';
    end if;
    if v_now_local > v_window_end then
      raise exception 'The scan-in window for shift % has ended', v_shift_block;
    end if;
    v_late_minutes := greatest(
      0,
      ceil(extract(epoch from (v_now_local - v_shift_start)) / 60)::integer
    );
  else
    v_punch_type := 'out';
    v_shift_block := case when v_next_punch_number = 2 then 1 else 2 end;
    v_window_start := case
      when v_shift_block = 1 then v_shift_windows.first_end
      else v_shift_windows.second_end
    end - interval '15 minutes';
    v_window_end := case
      when v_shift_block = 1 and v_resolved_shift = '1pm-9pm'
        then p_attendance_date + time '23:30'
      when v_shift_block = 1
        then v_shift_windows.first_end + interval '15 minutes'
      when v_resolved_shift in (
        '9am-2pm | 6pm-9pm',
        '11am-4pm | 6pm-9pm'
      ) then p_attendance_date + time '23:30'
      else v_shift_windows.second_end + interval '15 minutes'
    end;
    if v_window_start is null or v_window_end is null then
      raise exception 'This shift does not have another scan-out period';
    end if;
  end if;

  if v_now_local < v_window_start or v_now_local > v_window_end then
    raise exception 'The required shift % scan-% window is % to % Manila time',
      v_shift_block, upper(v_punch_type), v_window_start, v_window_end;
  end if;

  insert into public.branch_facial_attendance_punch (
    branch_id, employee_id, attendance_date, punch_number, shift_block,
    punch_type, recorded_by_branch_admin_id
  )
  values (
    v_branch_id, v_employee_id, p_attendance_date, v_next_punch_number,
    v_shift_block, v_punch_type, v_admin_id
  );

  v_scans_completed := v_scan_state.scans_completed + 1;
  v_completed_pairs := v_scan_state.completed_pairs
    + case when v_punch_type = 'out' then 1 else 0 end;

  update public.branch_facial_attendance_scan_state as scan_state
  set next_punch_number = case v_next_punch_number
      when 1 then 2
      when 2 then case when v_shift_windows.required_scans = 2 then 5 else 3 end
      when 3 then 4
      when 4 then 5
    end,
    scans_completed = v_scans_completed,
    completed_pairs = v_completed_pairs,
    late_minutes = scan_state.late_minutes + v_late_minutes,
    updated_by_branch_admin_id = v_admin_id,
    updated_at = now()
  where scan_state.branch_id = v_branch_id
    and scan_state.employee_id = v_employee_id
    and scan_state.attendance_date = p_attendance_date;

  if v_punch_type = 'in' then
    return case when v_late_minutes > 0 then 'scan_in_recorded_late' else 'scan_in_recorded' end;
  end if;

  if v_shift_windows.required_scans = 2 or v_completed_pairs >= 2 then
    v_new_status := case
      when v_scan_state.late_minutes + v_late_minutes > 0 then 'present_late'
      else 'present'
    end;
    v_attendance_late_minutes := v_scan_state.late_minutes + v_late_minutes;
  else
    v_new_status := 'half_day';
    v_attendance_late_minutes := v_scan_state.late_minutes + v_late_minutes;
  end if;

  insert into public.employee_attendance (
    employee_id, attendance_date, shift, status, late_minutes,
    daily_rate_snapshot, submitted_by, updated_at
  )
  values (
    v_employee_id, p_attendance_date, p_shift, v_new_status,
    v_attendance_late_minutes, v_daily_rate, v_admin_id, now()
  )
  on conflict (employee_id, attendance_date) do update
  set shift = excluded.shift,
    status = excluded.status,
    late_minutes = excluded.late_minutes,
    daily_rate_snapshot = excluded.daily_rate_snapshot,
    submitted_by = excluded.submitted_by,
    updated_at = now()
  where public.employee_attendance.status = 'not_marked'
    or (
      public.employee_attendance.status = 'half_day'
      and v_new_status in ('present', 'present_late')
    );

  get diagnostics v_affected_rows = row_count;
  if v_affected_rows = 0 then
    raise exception 'Attendance was changed by an administrator; ask TAFI Admin to review';
  end if;

  insert into public.branch_facial_attendance_log (
    branch_id, employee_code, attendance_date, recorded_by_branch_admin_id
  )
  values (v_branch_id, trim(p_employee_code), p_attendance_date, v_admin_id)
  on conflict (branch_id, employee_code, attendance_date) do update
  set recorded_by_branch_admin_id = excluded.recorded_by_branch_admin_id,
    recorded_at = now();

  if v_completed_pairs = 1 then
    insert into public.branch_employee_attendance_submission (
      branch_id, branch_name, submitted_by_role, submitted_by_id,
      submitted_by_name, attendance_date, employee_count
    )
    select branch.id, branch.name, 'Branch Admin', branch_admin.id,
      branch_admin.name, p_attendance_date, 1
    from public.branch
    join public.branch_admin on branch_admin.id = v_admin_id
      and branch_admin.branch_id = branch.id
    where branch.id = v_branch_id;
  end if;

  return v_new_status;
end;
$$;

create or replace function public.branch_admin_delete_facial_punch(
  p_session_token uuid,
  p_attendance_date date,
  p_employee_code text,
  p_punch_number smallint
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
  v_scan_state public.branch_facial_attendance_scan_state%rowtype;
  v_now_local timestamp without time zone := timezone('Asia/Manila', now());
  v_period_start date;
  v_period_end date;
  v_is_locked boolean;
  v_remaining_scans smallint;
  v_completed_pairs smallint;
  v_late_minutes integer;
  v_has_facial_log boolean;
  v_facial_log_admin_id uuid;
  v_new_status text;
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
  if not exists (
    select 1
    from public.branch as branch
    where branch.id = v_branch_id
      and lower(trim(branch.name)) = 'tafi - ho'
  ) then
    raise exception 'Facial punch deletion is only available for the TAFI - HO branch';
  end if;
  if p_attendance_date is distinct from v_now_local::date then
    raise exception 'Facial punches can only be deleted from today';
  end if;
  if p_punch_number is null or p_punch_number not between 1 and 4 then
    raise exception 'Select a valid facial attendance punch';
  end if;

  select bounds.start_date, bounds.end_date
  into v_period_start, v_period_end
  from public.attendance_period_bounds(p_attendance_date) as bounds;

  select coalesce(
    control.is_locked,
    v_period_end < v_now_local::date
  )
  into v_is_locked
  from (select 1) as anchor
  left join public.employee_attendance_period_control as control
    on control.branch_id = v_branch_id
    and control.period_start = v_period_start;

  if coalesce(v_is_locked, true) then
    raise exception 'This attendance period is locked';
  end if;
  if p_employee_code is null or length(trim(p_employee_code)) = 0 then
    raise exception 'Select an employee before deleting a facial punch';
  end if;

  select employee.id
  into v_employee_id
  from public.employee
  where employee.branch_id = v_branch_id
    and employee.employee_code = trim(p_employee_code);
  if not found then
    raise exception 'Employee was not found in this branch';
  end if;

  select scan_state.*
  into v_scan_state
  from public.branch_facial_attendance_scan_state as scan_state
  where scan_state.branch_id = v_branch_id
    and scan_state.employee_id = v_employee_id
    and scan_state.attendance_date = p_attendance_date
  for update;
  if not found then
    raise exception 'No facial attendance shift was found for this employee today';
  end if;
  if not exists (
    select 1
    from public.branch_facial_attendance_punch as punch
    where punch.branch_id = v_branch_id
      and punch.employee_id = v_employee_id
      and punch.attendance_date = p_attendance_date
      and punch.punch_number = p_punch_number
  ) then
    raise exception 'This facial attendance punch no longer exists';
  end if;

  select facial_log.recorded_by_branch_admin_id
  into v_facial_log_admin_id
  from public.branch_facial_attendance_log as facial_log
  where facial_log.branch_id = v_branch_id
    and facial_log.employee_code = trim(p_employee_code)
    and facial_log.attendance_date = p_attendance_date;
  v_has_facial_log := found;

  delete from public.branch_facial_attendance_punch as punch
  where punch.branch_id = v_branch_id
    and punch.employee_id = v_employee_id
    and punch.attendance_date = p_attendance_date
    and punch.punch_number >= p_punch_number;

  select count(*)::smallint
  into v_remaining_scans
  from public.branch_facial_attendance_punch as punch
  where punch.branch_id = v_branch_id
    and punch.employee_id = v_employee_id
    and punch.attendance_date = p_attendance_date;

  select count(*) filter (where punch.punch_type = 'out')::smallint
  into v_completed_pairs
  from public.branch_facial_attendance_punch as punch
  where punch.branch_id = v_branch_id
    and punch.employee_id = v_employee_id
    and punch.attendance_date = p_attendance_date;
  select coalesce(sum(
    greatest(
      0,
      ceil(extract(epoch from (
        timezone('Asia/Manila', punch.recorded_at)
        - case punch.shift_block
            when 1 then windows.first_start
            else windows.second_start
          end
      )) / 60)::integer
    )
  ), 0)::integer
  into v_late_minutes
  from public.branch_facial_attendance_punch as punch
  cross join lateral public.branch_facial_shift_windows(
    v_scan_state.shift,
    p_attendance_date
  ) as windows
  where punch.branch_id = v_branch_id
    and punch.employee_id = v_employee_id
    and punch.attendance_date = p_attendance_date
    and punch.punch_type = 'in';

  if v_remaining_scans = 0 then
    delete from public.branch_facial_attendance_scan_state as scan_state
    where scan_state.branch_id = v_branch_id
      and scan_state.employee_id = v_employee_id
      and scan_state.attendance_date = p_attendance_date;
  else
    update public.branch_facial_attendance_scan_state as scan_state
    set next_punch_number = p_punch_number,
      scans_completed = v_remaining_scans,
      completed_pairs = v_completed_pairs,
      late_minutes = v_late_minutes,
      is_invalid = false,
      invalidated_at = null,
      updated_by_branch_admin_id = v_admin_id,
      updated_at = now()
    where scan_state.branch_id = v_branch_id
      and scan_state.employee_id = v_employee_id
      and scan_state.attendance_date = p_attendance_date;
  end if;

  if v_completed_pairs = 0 then
    delete from public.branch_facial_attendance_log as facial_log
    where facial_log.branch_id = v_branch_id
      and facial_log.employee_code = trim(p_employee_code)
      and facial_log.attendance_date = p_attendance_date;
  end if;

  if v_has_facial_log then
    if v_completed_pairs = 0 then
      delete from public.employee_attendance as attendance
      where attendance.employee_id = v_employee_id
        and attendance.attendance_date = p_attendance_date
        and attendance.shift = v_scan_state.shift
        and attendance.status in ('half_day', 'present', 'present_late')
        and attendance.submitted_by = v_facial_log_admin_id
        and attendance.submitted_by_tafi_admin_id is null;
    else
      if v_scan_state.shift = '1pm-9pm' or v_completed_pairs >= 2 then
        v_new_status := case when v_late_minutes > 0 then 'present_late' else 'present' end;
      else
        v_new_status := 'half_day';
      end if;

      update public.employee_attendance as attendance
      set shift = v_scan_state.shift,
        status = v_new_status,
        late_minutes = v_late_minutes,
        updated_at = now()
      where attendance.employee_id = v_employee_id
        and attendance.attendance_date = p_attendance_date
        and attendance.status in ('half_day', 'present', 'present_late')
        and attendance.submitted_by = v_facial_log_admin_id
        and attendance.submitted_by_tafi_admin_id is null;
    end if;
  end if;

  return true;
end;
$$;

drop function if exists public.branch_admin_get_facial_attendance_progress(uuid, date);

create or replace function public.branch_admin_get_facial_attendance_progress(
  p_session_token uuid,
  p_attendance_date date
)
returns table (
  employee_code text,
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
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_attendance_date is distinct from timezone('Asia/Manila', now())::date then
    raise exception 'Facial attendance progress is only available for today';
  end if;

  perform public.branch_expire_facial_attendance_scans(v_branch_id, p_attendance_date);

  return query
  select employee.employee_code,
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
  where employee.branch_id = v_branch_id
    and employee.employment_status = 'active'
  order by employee.name, employee.employee_code;
end;
$$;

do $$
declare
  v_definition text;
  v_updated_definition text;
  v_guard_start integer;
  v_error_position integer;
  v_end_if_offset integer;
  v_guard_end_exclusive integer;
begin
  v_definition := pg_get_functiondef(
    'public.branch_admin_save_attendance(uuid,date,jsonb)'::regprocedure
  );
  v_guard_start := strpos(
    v_definition,
    'if exists (select 1 from public.branch_attendance_input_mode as input_mode'
  );
  v_error_position := strpos(
    v_definition,
    'raise exception ''Manual attendance is disabled while facial attendance is active'';'
  );

  if v_guard_start > 0 and v_error_position > v_guard_start then
    v_end_if_offset := strpos(
      substring(v_definition from v_error_position),
      'end if;'
    );
    if v_end_if_offset = 0 then
      raise exception 'Could not safely remove the automatic-mode guard from branch attendance saving';
    end if;
    v_guard_end_exclusive := v_error_position + v_end_if_offset + length('end if;') - 1;
    v_updated_definition := substring(v_definition from 1 for v_guard_start - 1)
      || substring(v_definition from v_guard_end_exclusive);
    execute v_updated_definition;
  elsif v_guard_start > 0
    or v_error_position > 0 then
    raise exception 'Could not safely remove the automatic-mode guard from branch attendance saving';
  end if;
end;
$$;

do $$
declare
  v_definition text;
  v_updated_definition text;
  v_anchor constant text :=
    'if p_attendance_date is null or jsonb_typeof(p_records) is distinct from ''array'' then';
begin
  v_definition := pg_get_functiondef(
    'public.branch_admin_save_attendance(uuid,date,jsonb)'::regprocedure
  );
  if position('branch_manual_attendance_access' in v_definition) = 0 then
    if position(v_anchor in v_definition) = 0 then
      raise exception 'Could not safely add the TAFI manual attendance setting to branch attendance saving';
    end if;
    v_updated_definition := replace(
      v_definition,
      v_anchor,
      'if not coalesce((select setting.manual_enabled '
        || 'from public.branch_manual_attendance_access as setting '
        || 'where setting.branch_id = v_branch_id), true) then '
        || 'raise exception ''Manual attendance has been disabled by TAFI Admin for this branch''; '
        || 'end if; '
        || v_anchor
    );
    if v_updated_definition = v_definition then
      raise exception 'Could not add the TAFI manual attendance setting to branch attendance saving';
    end if;
    execute v_updated_definition;
  end if;
end;
$$;

revoke all on function public.tafi_admin_get_manual_attendance_enabled(uuid, uuid) from public;
revoke all on function public.tafi_admin_set_manual_attendance_enabled(uuid, uuid, boolean) from public;
revoke all on function public.branch_admin_get_manual_attendance_enabled(uuid) from public;
revoke all on function public.branch_admin_get_attendance_mode(uuid, date) from public;
revoke all on function public.branch_admin_set_attendance_mode(uuid, date, text) from public;
revoke all on function public.branch_admin_list_face_enrollments(uuid) from public;
revoke all on function public.branch_admin_list_face_templates(uuid) from public;
revoke all on function public.branch_admin_save_face_template(uuid, text, jsonb, boolean) from public;
revoke all on function public.branch_admin_create_facial_enrollment_request(uuid, text, boolean) from public;
revoke all on function public.branch_admin_poll_facial_enrollment_request(uuid) from public;
revoke all on function public.branch_admin_cancel_facial_enrollment_request(uuid, uuid) from public;
revoke all on function public.branch_admin_save_face_template_for_request(uuid, uuid, jsonb, boolean) from public;
revoke all on function public.branch_admin_delete_face_template(uuid, text) from public;
revoke all on function public.branch_admin_mark_facial_attendance(uuid, date, text) from public;
revoke all on function public.branch_admin_delete_facial_punch(uuid, date, text, smallint) from public;
revoke all on function public.branch_admin_get_facial_attendance_progress(uuid, date) from public;
revoke all on function public.branch_facial_shift_windows(text, date) from public;
revoke all on function public.branch_facial_attendance_shift_for_time(timestamp without time zone) from public, anon, authenticated;
revoke all on function public.branch_expire_facial_attendance_scans(uuid, date) from public;
revoke all on function public.branch_employee_face_template_cleanup() from public;
grant execute on function public.branch_admin_get_attendance_mode(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_set_attendance_mode(uuid, date, text) to anon, authenticated;
grant execute on function public.branch_admin_list_face_enrollments(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_face_templates(uuid) to anon, authenticated;
grant execute on function public.branch_admin_save_face_template(uuid, text, jsonb, boolean) to anon, authenticated;
grant execute on function public.branch_admin_create_facial_enrollment_request(uuid, text, boolean) to anon, authenticated;
grant execute on function public.branch_admin_poll_facial_enrollment_request(uuid) to anon, authenticated;
grant execute on function public.branch_admin_cancel_facial_enrollment_request(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_save_face_template_for_request(uuid, uuid, jsonb, boolean) to anon, authenticated;
grant execute on function public.branch_admin_delete_face_template(uuid, text) to anon, authenticated;
grant execute on function public.branch_admin_mark_facial_attendance(uuid, date, text) to anon, authenticated;
grant execute on function public.branch_admin_delete_facial_punch(uuid, date, text, smallint) to anon, authenticated;
grant execute on function public.branch_admin_get_facial_attendance_progress(uuid, date) to anon, authenticated;
grant execute on function public.tafi_admin_get_manual_attendance_enabled(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_set_manual_attendance_enabled(uuid, uuid, boolean) to anon, authenticated;
grant execute on function public.branch_admin_get_manual_attendance_enabled(uuid) to anon, authenticated;

commit;
