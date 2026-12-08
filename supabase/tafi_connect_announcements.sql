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
