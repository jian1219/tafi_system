begin;

-- Run after employee_app_messaging.sql and employee_app_data_access.sql.

do $$
begin
  if to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Run supabase/employee_app_data_access.sql before this migration';
  end if;

  if to_regclass('public.employee_profile_photo') is null
    or to_regclass('public.employee_app_chat_participant') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.employee_account') is null then
    raise exception
      'Employee photos, employee accounts, and chat participants are required';
  end if;
end;
$$;

create or replace function public.employee_app_chat_get_employee_photo(
  p_session_token uuid,
  p_employee_id uuid
)
returns table (
  content_type text,
  photo_base64 text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_current_employee_id uuid;
begin
  v_current_employee_id :=
    public.employee_app_current_employee_id(p_session_token);

  return query
  select photo.content_type,
    pg_catalog.replace(
      pg_catalog.encode(photo.image_data, 'base64'),
      E'\n',
      ''
    )
  from public.employee_profile_photo as photo
  join public.employee as target
    on target.id = photo.employee_id
  where target.id = p_employee_id
    and target.id <> v_current_employee_id
    and target.employment_status = 'active'
    and exists (
      select 1
      from public.employee_account as target_account
      where target_account.employee_id = target.id
    )
    and exists (
      select 1
      from public.employee_app_chat_participant as current_membership
      join public.employee_app_chat_participant as target_membership
        on target_membership.conversation_id =
          current_membership.conversation_id
      where current_membership.employee_id = v_current_employee_id
        and target_membership.employee_id = target.id
        and current_membership.left_at is null
        and target_membership.left_at is null
    );
end;
$$;

revoke all on function public.employee_app_chat_get_employee_photo(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.employee_app_chat_get_employee_photo(uuid, uuid)
  to anon, authenticated;

commit;
