begin;

do $$
begin
  if to_regclass('public.employee') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply the employee schema and employee app data-access migrations first';
  end if;
end;
$$;

create or replace function public.employee_app_get_government_ids(
  p_session_token uuid
)
returns table (
  tin_number text,
  sss_number text,
  pagibig_number text,
  philhealth_number text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  return query
  select employee.tin_number,
    employee.sss_number,
    employee.pagibig_number,
    employee.philhealth_number
  from public.employee as employee
  where employee.id = v_employee_id;
end;
$$;

revoke all on function public.employee_app_get_government_ids(uuid)
  from public, anon, authenticated;
grant execute on function public.employee_app_get_government_ids(uuid)
  to anon, authenticated;

commit;
