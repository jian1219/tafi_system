begin;

alter table public.employee_attendance
  drop constraint if exists employee_attendance_status_check;

alter table public.employee_attendance
  add constraint employee_attendance_status_check
  check (status in (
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

do $$
declare
  v_function regprocedure;
  v_definition text;
begin
  foreach v_function in array array[
    'public.branch_admin_save_attendance(uuid,date,jsonb)'::regprocedure,
    'public.tafi_admin_save_attendance(uuid,uuid,date,jsonb)'::regprocedure
  ]
  loop
    v_definition := pg_get_functiondef(v_function);
    if position('sick_leave' in v_definition) = 0
      or position('emergency_leave' in v_definition) = 0 then
      v_definition := regexp_replace(
        v_definition,
        '''birthday_leave''[[:space:]]*,[[:space:]]*''vl_with_pay''',
        '''birthday_leave'', ''sick_leave'', ''emergency_leave'', ''vl_with_pay'''
      );
      if position('sick_leave' in v_definition) = 0
        or position('emergency_leave' in v_definition) = 0 then
        raise exception 'Could not add Sick Leave and Emergency Leave attendance statuses to %', v_function;
      end if;
      execute v_definition;
    end if;
  end loop;
end;
$$;

commit;
