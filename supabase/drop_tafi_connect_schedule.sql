begin;

drop function if exists public.tafi_admin_get_connect_schedule(uuid, uuid, date);
drop function if exists public.tafi_admin_save_connect_schedule(uuid, uuid, date, text, jsonb);
drop function if exists public.employee_app_get_branch_schedule(uuid, date);
drop table if exists public.tafi_connect_schedule;

commit;
