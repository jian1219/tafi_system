-- TAFI SYSTEM SUPABASE SCHEMA - PART 19 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: tafi_admin_facial_enrollment.sql =====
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
-- ===== SOURCE MIGRATION: tafi_admin_stock_in_records.sql =====
-- Run after tafi_admin_stock_in_scans.sql and the TAFI Admin inventory RPC.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null then
    raise exception 'Run tafi_admin_stock_in_scans.sql before this migration.';
  end if;
  if to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null then
    raise exception 'The session-validating inventory RPC is missing; install the TAFI Admin inventory migration first.';
  end if;
end;
$$;

create table if not exists public.stock_in_records (
  barcode text not null,
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  stock_in_count bigint not null check (stock_in_count > 0),
  date date not null,
  primary key (barcode, date)
);

create index if not exists stock_in_records_date_idx
  on public.stock_in_records (date desc, stock_no, barcode);

alter table public.stock_in_records enable row level security;
revoke all on table public.stock_in_records from public, anon, authenticated;

do $$
declare
  v_function regprocedure;
begin
  for v_function in
    select p.oid::regprocedure
    from pg_catalog.pg_proc as p
    join pg_catalog.pg_namespace as ns
      on ns.oid = p.pronamespace
    where ns.nspname = 'public'
      and p.proname = 'tafi_admin_record_stock_in_scan'
      and p.prokind = 'f'
  loop
    execute format('drop function %s', v_function);
  end loop;
end;
$$;

create function public.tafi_admin_record_stock_in_scan(
  p_session_token uuid,
  p_barcode text,
  p_stock_no text default null,
  p_date date default current_date
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  scan_count bigint,
  needs_stock_selection boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := btrim(p_barcode);
  v_stock_no text := nullif(btrim(p_stock_no), '');
  v_item_description text;
  v_unit_of_measure text;
  v_item_matches integer;
  v_scan public.tafi_admin_stock_in_scans%rowtype;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  if v_barcode is null or v_barcode = '' then
    raise exception 'A barcode is required.';
  end if;
  if p_date is null then
    raise exception 'A stock-in date is required.';
  end if;

  if v_stock_no is null then
    update public.tafi_admin_stock_in_scans as saved
    set scan_count = saved.scan_count + 1,
        updated_at = now()
    where saved.barcode = v_barcode
    returning saved.* into v_scan;

    if found then
      insert into public.stock_in_records as saved (
        barcode,
        stock_no,
        item_description,
        unit_of_measure,
        stock_in_count,
        date
      )
      values (
        v_scan.barcode,
        v_scan.stock_no,
        v_scan.item_description,
        v_scan.unit_of_measure,
        1,
        p_date
      )
      on conflict on constraint stock_in_records_pkey do update
      set stock_no = excluded.stock_no,
          item_description = excluded.item_description,
          unit_of_measure = excluded.unit_of_measure,
          stock_in_count = saved.stock_in_count + excluded.stock_in_count;

      return query
      select v_scan.barcode, v_scan.stock_no, v_scan.item_description,
             v_scan.unit_of_measure, v_scan.scan_count, false;
    else
      return query
      select v_barcode, null::text, null::text, null::text, 0::bigint, true;
    end if;
    return;
  end if;

  select count(*)::integer
  into v_item_matches
  from public.inventory_information as inventory
  where inventory.stock_no = v_stock_no;

  if v_item_matches = 0 then
    raise exception 'The selected stock number does not exist.';
  elsif v_item_matches > 1 then
    raise exception 'The selected stock number is not unique.';
  end if;

  select inventory.item_description, inventory.unit_of_measure
  into v_item_description, v_unit_of_measure
  from public.inventory_information as inventory
  where inventory.stock_no = v_stock_no;

  insert into public.tafi_admin_stock_in_scans as saved (
    barcode,
    stock_no,
    item_description,
    unit_of_measure,
    scan_count
  )
  values (
    v_barcode,
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    1
  )
  on conflict on constraint tafi_admin_stock_in_scans_pkey do update
  set scan_count = saved.scan_count + 1,
      updated_at = now()
  where saved.stock_no = excluded.stock_no
    and saved.item_description = excluded.item_description
    and saved.unit_of_measure = excluded.unit_of_measure
  returning saved.* into v_scan;

  if not found then
    raise exception 'This barcode is already linked to a different item.';
  end if;

  insert into public.stock_in_records as saved (
    barcode,
    stock_no,
    item_description,
    unit_of_measure,
    stock_in_count,
    date
  )
  values (
    v_scan.barcode,
    v_scan.stock_no,
    v_scan.item_description,
    v_scan.unit_of_measure,
    1,
    p_date
  )
  on conflict on constraint stock_in_records_pkey do update
  set stock_no = excluded.stock_no,
      item_description = excluded.item_description,
      unit_of_measure = excluded.unit_of_measure,
      stock_in_count = saved.stock_in_count + excluded.stock_in_count;

  return query
  select v_scan.barcode, v_scan.stock_no, v_scan.item_description,
         v_scan.unit_of_measure, v_scan.scan_count, false;
end;
$$;

do $$
declare
  v_function regprocedure;
begin
  for v_function in
    select p.oid::regprocedure
    from pg_catalog.pg_proc as p
    join pg_catalog.pg_namespace as ns
      on ns.oid = p.pronamespace
    where ns.nspname = 'public'
      and p.proname = 'tafi_admin_list_stock_in_records'
      and p.prokind = 'f'
  loop
    execute format('drop function %s', v_function);
  end loop;
end;
$$;

create function public.tafi_admin_list_stock_in_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_in_count bigint,
  date date
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  return query
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_in_count,
         saved.date
  from public.stock_in_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

revoke all on function public.tafi_admin_record_stock_in_scan(uuid, text, text, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_stock_in_records(uuid, date, date)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_record_stock_in_scan(uuid, text, text, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_in_records(uuid, date, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_stock_in_scan_price.sql =====
-- Run after tafi_admin_stock_in_scans.sql and the TAFI Admin inventory RPC.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null then
    raise exception 'Run tafi_admin_stock_in_scans.sql before this migration.';
  end if;
  if to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null then
    raise exception 'The session-validating inventory RPC is missing; install the TAFI Admin inventory migration first.';
  end if;
end;
$$;

alter table public.tafi_admin_stock_in_scans
  add column if not exists price numeric(12, 2);

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.tafi_admin_stock_in_scans'::regclass
      and conname = 'tafi_admin_stock_in_scans_price_nonnegative'
  ) then
    alter table public.tafi_admin_stock_in_scans
      add constraint tafi_admin_stock_in_scans_price_nonnegative
      check (price is null or price >= 0);
  end if;
end;
$$;

drop function if exists public.tafi_admin_list_stock_in_scans(uuid);

create function public.tafi_admin_list_stock_in_scans(
  p_session_token uuid
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  price numeric,
  scan_count bigint,
  needs_stock_selection boolean,
  updated_at timestamptz,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  return query
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.price,
         saved.scan_count,
         false,
         saved.updated_at,
         saved.created_at
  from public.tafi_admin_stock_in_scans as saved
  order by saved.stock_no, saved.barcode;
end;
$$;

create or replace function public.tafi_admin_update_stock_in_scan_price(
  p_session_token uuid,
  p_barcode text,
  p_price numeric
)
returns table (
  barcode text,
  price numeric
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_barcode_result text;
  v_price_result numeric;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  if v_barcode is null then
    raise exception 'A barcode is required.';
  end if;

  if p_price is not null and (
    p_price < 0
    or p_price > 9999999999.99
    or p_price <> round(p_price, 2)
  ) then
    raise exception 'Price must be zero or greater and have no more than two decimal places.';
  end if;

  update public.tafi_admin_stock_in_scans as saved
  set price = p_price,
      updated_at = now()
  where saved.barcode = v_barcode
  returning saved.barcode, saved.price
  into v_barcode_result, v_price_result;

  if not found then
    raise exception 'The barcode was not found in Barcode Inventory.';
  end if;

  return query
  select v_barcode_result, v_price_result;
end;
$$;

revoke all on function public.tafi_admin_list_stock_in_scans(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_stock_in_scan_price(uuid, text, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_stock_in_scans(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_stock_in_scan_price(uuid, text, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_stock_out_records.sql =====
-- Run after tafi_admin_stock_in_scans.sql and the TAFI Admin inventory RPC.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null then
    raise exception 'Run tafi_admin_stock_in_scans.sql before this migration.';
  end if;
  if to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null then
    raise exception 'The session-validating inventory RPC is missing; install the TAFI Admin inventory migration first.';
  end if;
end;
$$;

create table if not exists public.stock_out_records (
  barcode text not null,
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  stock_out_count bigint not null check (stock_out_count > 0),
  date date not null,
  primary key (barcode, date)
);

create index if not exists stock_out_records_date_idx
  on public.stock_out_records (date desc, stock_no, barcode);

alter table public.stock_out_records enable row level security;
revoke all on table public.stock_out_records from public, anon, authenticated;

-- Remove every previous overload so PostgREST can resolve the RPC unambiguously.
do $$
declare
  v_function regprocedure;
begin
  for v_function in
    select p.oid::regprocedure
    from pg_catalog.pg_proc as p
    join pg_catalog.pg_namespace as ns
      on ns.oid = p.pronamespace
    where ns.nspname = 'public'
      and p.proname = 'tafi_admin_record_stock_out_scan'
      and p.prokind = 'f'
  loop
    execute format('drop function %s', v_function);
  end loop;
end;
$$;

create function public.tafi_admin_record_stock_out_scan(
  p_session_token uuid,
  p_barcode text,
  p_quantity numeric default 1,
  p_date date default current_date
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_out_count bigint,
  date date,
  remaining_count bigint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := btrim(p_barcode);
  v_scan public.tafi_admin_stock_in_scans%rowtype;
  v_record public.stock_out_records%rowtype;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  if v_barcode is null or v_barcode = '' then
    raise exception 'A barcode is required.';
  end if;
  if p_quantity is null or p_quantity <= 0 or p_quantity <> trunc(p_quantity) then
    raise exception 'Stock-out quantity must be a whole number greater than zero.';
  end if;
  if p_date is null then
    raise exception 'A stock-out date is required.';
  end if;

  select saved.*
  into v_scan
  from public.tafi_admin_stock_in_scans as saved
  where saved.barcode = v_barcode
  for update;

  if not found then
    raise exception 'This barcode is not in Barcode Inventory.';
  end if;
  if v_scan.scan_count < p_quantity then
    raise exception 'The stock-out quantity exceeds the remaining barcode count.';
  end if;

  update public.tafi_admin_stock_in_scans as saved
  set scan_count = saved.scan_count - p_quantity,
      updated_at = now()
  where saved.barcode = v_barcode
  returning saved.* into v_scan;

  insert into public.stock_out_records as saved (
    barcode,
    stock_no,
    item_description,
    unit_of_measure,
    stock_out_count,
    date
  )
  values (
    v_scan.barcode,
    v_scan.stock_no,
    v_scan.item_description,
    v_scan.unit_of_measure,
    p_quantity::bigint,
    p_date
  )
  on conflict on constraint stock_out_records_pkey do update
  set stock_no = excluded.stock_no,
      item_description = excluded.item_description,
      unit_of_measure = excluded.unit_of_measure,
      stock_out_count = saved.stock_out_count + excluded.stock_out_count
  returning saved.* into v_record;

  return query
  select v_record.barcode,
         v_record.stock_no,
         v_record.item_description,
         v_record.unit_of_measure,
         v_record.stock_out_count,
         v_record.date,
         v_scan.scan_count;
end;
$$;

drop function if exists public.tafi_admin_list_stock_out_records(uuid, date);
drop function if exists public.tafi_admin_list_stock_out_records(uuid, date, date);
create function public.tafi_admin_list_stock_out_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_out_count bigint,
  date date
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  return query
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_out_count,
         saved.date
  from public.stock_out_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
      saved.date >= date_trunc('month', p_month::timestamp)::date
      and saved.date < (
        date_trunc('month', p_month::timestamp) + interval '1 month'
      )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

revoke all on function public.tafi_admin_record_stock_out_scan(uuid, text, numeric, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_record_stock_out_scan(uuid, text, numeric, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_connect_announcements.sql =====
begin;

-- Run after tafi_admin_management.sql and employee_app_data_access.sql.

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.tafi_admin') is null
    or to_regclass('public.employee_app_session') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply TAFI Admin management and employee app authentication/data-access migrations first';
  end if;
end;
$$;

create table if not exists public.tafi_connect_announcement (
  id uuid primary key default gen_random_uuid(),
  body text,
  attachment_name text,
  attachment_content_type text,
  attachment_data bytea,
  publish_at timestamptz not null,
  created_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint tafi_connect_announcement_body_length_check
    check (body is null or char_length(body) <= 10000),
  constraint tafi_connect_announcement_attachment_size_check
    check (
      attachment_data is null
      or octet_length(attachment_data) between 1 and 20971520
    ),
  constraint tafi_connect_announcement_attachment_type_check
    check (
      attachment_content_type is null
      or attachment_content_type in (
        'application/pdf',
        'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'image/jpeg',
        'image/png',
        'image/webp',
        'text/plain'
      )
    ),
  constraint tafi_connect_announcement_attachment_shape_check
    check (
      (
        attachment_name is null
        and attachment_content_type is null
        and attachment_data is null
      )
      or (
        attachment_name is not null
        and attachment_content_type is not null
        and attachment_data is not null
      )
    ),
  constraint tafi_connect_announcement_content_check
    check (nullif(trim(body), '') is not null or attachment_data is not null),
  constraint tafi_connect_announcement_attachment_name_check
    check (
      attachment_name is null
      or char_length(trim(attachment_name)) between 1 and 255
    )
);

create index if not exists tafi_connect_announcement_publish_at_idx
  on public.tafi_connect_announcement (publish_at desc, created_at desc);

alter table public.tafi_connect_announcement enable row level security;
revoke all on table public.tafi_connect_announcement
  from public, anon, authenticated;

create or replace function public.tafi_admin_list_announcements(
  p_session_token uuid,
  p_limit integer default 100
)
returns table (
  announcement_id uuid,
  body text,
  attachment_name text,
  attachment_content_type text,
  attachment_size_bytes integer,
  publish_at timestamptz,
  created_at timestamptz,
  is_published boolean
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

  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Announcement page size must be between 1 and 100';
  end if;

  return query
  select announcement.id,
    announcement.body,
    announcement.attachment_name,
    announcement.attachment_content_type,
    octet_length(announcement.attachment_data),
    announcement.publish_at,
    announcement.created_at,
    announcement.publish_at <= now()
  from public.tafi_connect_announcement as announcement
  order by announcement.publish_at desc, announcement.created_at desc
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_create_announcement(
  p_session_token uuid,
  p_body text,
  p_attachment_name text,
  p_attachment_content_type text,
  p_attachment_base64 text,
  p_publish_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
declare
  v_tafi_admin_id uuid;
  v_body text;
  v_attachment_data bytea;
  v_announcement_id uuid;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session'
      using errcode = '28000';
  end if;

  v_body := nullif(trim(p_body), '');
  if v_body is not null and char_length(v_body) > 10000 then
    raise exception 'Announcement text must be 10,000 characters or fewer';
  end if;

  if p_publish_at is null then
    raise exception 'Choose a publish date and time';
  end if;

  if p_attachment_base64 is null then
    if p_attachment_name is not null or p_attachment_content_type is not null then
      raise exception 'Attachment name and type require an attachment file';
    end if;
  else
    if nullif(trim(p_attachment_name), '') is null
      or char_length(trim(p_attachment_name)) > 255 then
      raise exception 'Attachment name must be between 1 and 255 characters';
    end if;

    if p_attachment_content_type is null or p_attachment_content_type not in (
      'application/pdf',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'image/jpeg',
      'image/png',
      'image/webp',
      'text/plain'
    ) then
      raise exception 'Choose a supported image or document file';
    end if;

    if length(p_attachment_base64) = 0
      or length(p_attachment_base64) > 27962028 then
      raise exception 'Announcement attachments must be no larger than 20 MB';
    end if;

    v_attachment_data := decode(p_attachment_base64, 'base64');
    if octet_length(v_attachment_data) = 0
      or octet_length(v_attachment_data) > 20971520 then
      raise exception 'Announcement attachments must be no larger than 20 MB';
    end if;
  end if;

  if v_body is null and v_attachment_data is null then
    raise exception 'Enter announcement text or attach an image/file';
  end if;

  insert into public.tafi_connect_announcement (
    body,
    attachment_name,
    attachment_content_type,
    attachment_data,
    publish_at,
    created_by_tafi_admin_id
  )
  values (
    v_body,
    nullif(trim(p_attachment_name), ''),
    p_attachment_content_type,
    v_attachment_data,
    p_publish_at,
    v_tafi_admin_id
  )
  returning id into v_announcement_id;

  return v_announcement_id;
end;
$$;

create or replace function public.tafi_admin_get_announcement_attachment(
  p_session_token uuid,
  p_announcement_id uuid
)
returns table (
  file_name text,
  content_type text,
  file_base64 text
)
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
    raise exception 'Invalid or expired TAFI Admin session'
      using errcode = '28000';
  end if;

  if p_announcement_id is null or not exists (
    select 1
    from public.tafi_connect_announcement as announcement
    where announcement.id = p_announcement_id
      and announcement.attachment_data is not null
  ) then
    raise exception 'Announcement attachment was not found';
  end if;

  return query
  select announcement.attachment_name,
    announcement.attachment_content_type,
    replace(encode(announcement.attachment_data, 'base64'), E'\n', '')
  from public.tafi_connect_announcement as announcement
  where announcement.id = p_announcement_id;
end;
$$;

create or replace function public.tafi_admin_delete_announcement(
  p_session_token uuid,
  p_announcement_id uuid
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

  delete from public.tafi_connect_announcement as announcement
  where announcement.id = p_announcement_id;

  if not found then
    raise exception 'Announcement was not found';
  end if;

  return true;
end;
$$;

create or replace function public.employee_app_list_announcements(
  p_session_token uuid,
  p_limit integer default 50
)
returns table (
  announcement_id uuid,
  body text,
  attachment_name text,
  attachment_content_type text,
  attachment_size_bytes integer,
  publish_at timestamptz,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Announcement page size must be between 1 and 100';
  end if;

  return query
  select announcement.id,
    announcement.body,
    announcement.attachment_name,
    announcement.attachment_content_type,
    octet_length(announcement.attachment_data),
    announcement.publish_at,
    announcement.created_at
  from public.tafi_connect_announcement as announcement
  where announcement.publish_at <= now()
  order by announcement.publish_at desc, announcement.created_at desc
  limit p_limit;
end;
$$;

create or replace function public.employee_app_get_announcement_attachment(
  p_session_token uuid,
  p_announcement_id uuid
)
returns table (
  file_name text,
  content_type text,
  file_base64 text
)
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  if p_announcement_id is null or not exists (
    select 1
    from public.tafi_connect_announcement as announcement
    where announcement.id = p_announcement_id
      and announcement.publish_at <= now()
      and announcement.attachment_data is not null
  ) then
    raise exception 'Announcement attachment was not found';
  end if;

  return query
  select announcement.attachment_name,
    announcement.attachment_content_type,
    replace(encode(announcement.attachment_data, 'base64'), E'\n', '')
  from public.tafi_connect_announcement as announcement
  where announcement.id = p_announcement_id
    and announcement.publish_at <= now();
end;
$$;

revoke all on function public.tafi_admin_list_announcements(uuid, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_announcement(
  uuid, text, text, text, text, timestamptz
) from public, anon, authenticated;
revoke all on function public.tafi_admin_get_announcement_attachment(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_announcement(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_announcements(uuid, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_announcement_attachment(uuid, uuid)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_announcements(uuid, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_announcement(
  uuid, text, text, text, text, timestamptz
) to anon, authenticated;
grant execute on function public.tafi_admin_get_announcement_attachment(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_delete_announcement(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_announcements(uuid, integer)
  to anon, authenticated;
grant execute on function public.employee_app_get_announcement_attachment(uuid, uuid)
  to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: accountant_branch_cdj.sql =====
-- Run after branch_cdj.sql, branch_daily_summary_cdj.sql, branch_inventory.sql,
-- branch_management.sql, and accountant_management.sql.
begin;

create or replace function public.accountant_list_branch_cdj_entries(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
  branch_id uuid,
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

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Disbursement Journal page range';
  end if;

  return query
  select entry.id,
         entry.branch_id,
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
  where entry.branch_id = p_branch_id
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.accountant_list_branch_daily_summary_cdj(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns setof public.branch_daily_summary_cdj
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
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid daily summary page range';
  end if;

  return query
  select summary.*
  from public.branch_daily_summary_cdj as summary
  where summary.branch_id = p_branch_id
  order by summary."date" desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.accountant_update_branch_cdj_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid,
  p_date date,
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
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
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

  if p_entry_id is null or p_date is null then
    raise exception 'A Cash Disbursement Journal entry and date are required';
  end if;
  if nullif(btrim(coalesce(p_description, '')), '') is null
    or nullif(btrim(coalesce(p_payee_supplier, '')), '') is null then
    raise exception 'Description and payee / supplier are required';
  end if;
  if btrim(coalesce(p_account_titles, '')) not in (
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
    raise exception 'Payment amounts must be finite values of zero or greater';
  end if;
  if v_cash <> round(v_cash, 2)
    or v_bank_transfer <> round(v_bank_transfer, 2)
    or v_gcash <> round(v_gcash, 2)
    or v_cwt <> round(v_cwt, 2) then
    raise exception 'Payment amounts can have up to two decimal places';
  end if;
  if v_cash + v_bank_transfer + v_gcash + v_cwt <= 0 then
    raise exception 'Enter an amount greater than zero';
  end if;

  update public.branch_cdj as entry
  set "date" = p_date,
      ref_no = coalesce(btrim(p_ref_no), ''),
      disbursement_voucher_no = coalesce(btrim(p_disbursement_voucher_no), ''),
      description = btrim(p_description),
      account_titles = btrim(p_account_titles),
      payee_supplier = btrim(p_payee_supplier),
      tin = coalesce(btrim(p_tin), ''),
      cash = v_cash,
      bank_transfer = v_bank_transfer,
      gcash = v_gcash,
      cwt = v_cwt
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id;

  if not found then
    raise exception 'Cash Disbursement Journal entry was not found for the selected branch';
  end if;

  return p_entry_id;
end;
$$;

create or replace function public.accountant_delete_branch_cdj_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid
)
returns boolean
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
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_entry_id is null then
    raise exception 'A Cash Disbursement Journal entry is required';
  end if;

  delete from public.branch_cdj as entry
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id;

  if not found then
    raise exception 'Cash Disbursement Journal entry was not found for the selected branch';
  end if;

  return true;
end;
$$;

revoke all on function public.accountant_list_branch_cdj_entries(uuid, uuid, integer, integer)
  from public;
grant execute on function public.accountant_list_branch_cdj_entries(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.accountant_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  from public;
grant execute on function public.accountant_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.accountant_update_branch_cdj_entry(
  uuid, uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public;
grant execute on function public.accountant_update_branch_cdj_entry(
  uuid, uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.accountant_delete_branch_cdj_entry(uuid, uuid, uuid)
  from public;
grant execute on function public.accountant_delete_branch_cdj_entry(uuid, uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: accountant_tafi_barcode_records.sql =====
-- Run after tafi_admin_stock_in_scans.sql, tafi_admin_stock_in_scan_price.sql,
-- tafi_admin_stock_in_records.sql, tafi_admin_stock_out_records.sql,
-- and the Accountant session migration.
begin;

do $$
begin
  if to_regclass('public.accountant_session') is null
    or to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null then
    raise exception 'Install Accountant sessions, TAFI barcode inventory, and stock record migrations first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_admin_stock_in_scans'
      and column_name = 'price'
  ) then
    raise exception 'Run tafi_admin_stock_in_scan_price.sql before this migration.';
  end if;
end;
$$;

create or replace function public.accountant_list_tafi_barcode_inventory(
  p_session_token uuid
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  price numeric,
  scan_count bigint,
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
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.price,
         saved.scan_count,
         saved.created_at,
         saved.updated_at
  from public.tafi_admin_stock_in_scans as saved
  order by saved.stock_no, saved.barcode;
end;
$$;

create or replace function public.accountant_list_tafi_stock_in_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_in_count bigint,
  date date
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
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_in_count,
         saved.date
  from public.stock_in_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

create or replace function public.accountant_list_tafi_stock_out_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_out_count bigint,
  date date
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
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_out_count,
         saved.date
  from public.stock_out_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

revoke all on function public.accountant_list_tafi_barcode_inventory(uuid)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  from public, anon, authenticated;

grant execute on function public.accountant_list_tafi_barcode_inventory(uuid)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_inventory_item_delete.sql =====
-- Run after branch_inventory.sql.
begin;

do $$
begin
  if to_regclass('public.branch_inventory') is null
    or to_regclass('public.branch_inventory_daily_log') is null
    or to_regclass('public.branch_admin_session') is null
    or to_regclass('public.branch_admin') is null then
    raise exception 'Install branch_inventory.sql and branch admin session tables first.';
  end if;
end;
$$;

create or replace function public.branch_admin_delete_inventory_item(
  p_session_token uuid,
  p_branch_inventory_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_available numeric;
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

  select branch_stock.available
  into v_available
  from public.branch_inventory as branch_stock
  where branch_stock.id = p_branch_inventory_id
    and branch_stock.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'Inventory item was not found for this branch';
  end if;
  if v_available <> 0 then
    raise exception 'Inventory items can only be deleted when Available is 0';
  end if;

  delete from public.branch_inventory as branch_stock
  where branch_stock.id = p_branch_inventory_id
    and branch_stock.branch_id = v_branch_id;

  if not found then
    raise exception 'Inventory item could not be deleted';
  end if;

  return true;
end;
$$;

revoke all on function public.branch_admin_delete_inventory_item(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.branch_admin_delete_inventory_item(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
