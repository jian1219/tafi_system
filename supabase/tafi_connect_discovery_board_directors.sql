begin;

-- Run after tafi_admin_management.sql, employee_app_authentication.sql,
-- and employee_app_data_access.sql.
do $$
begin
  if to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Apply the TAFI Admin management migration before the board directors migration';
  end if;
  if to_regclass('public.employee_app_session') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply the employee app authentication and data-access migrations before the board directors migration';
  end if;
end;
$$;

create table if not exists public.tafi_connect_board_director (
  id uuid primary key default gen_random_uuid(),
  name text not null check (btrim(name) <> ''),
  "position" text not null check (btrim("position") <> ''),
  description text not null default '',
  profile_image_png bytea,
  display_order integer not null default 0,
  created_at timestamptz not null default now()
);

alter table public.tafi_connect_board_director
  add column if not exists profile_image_png bytea;

do $$
declare
  v_has_legacy_image_urls boolean;
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_connect_board_director'
      and column_name = 'profile_image_url'
  ) then
    execute
      'select exists (
        select 1
        from public.tafi_connect_board_director
        where profile_image_url is not null
      )'
      into v_has_legacy_image_urls;

    if v_has_legacy_image_urls then
      raise exception
        'Existing profile image URLs must be saved as PNG files and cleared before applying this migration';
    end if;
  end if;
end;
$$;

alter table public.tafi_connect_board_director
  drop column if exists profile_image_url;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.tafi_connect_board_director'::regclass
      and conname = 'tafi_connect_board_director_profile_image_png_size_check'
  ) then
    alter table public.tafi_connect_board_director
      add constraint tafi_connect_board_director_profile_image_png_size_check
      check (
        profile_image_png is null
        or octet_length(profile_image_png) between 8 and 1048576
      );
  end if;
end;
$$;

create index if not exists tafi_connect_board_director_display_order_idx
  on public.tafi_connect_board_director (display_order, created_at);

alter table public.tafi_connect_board_director enable row level security;
revoke all on table public.tafi_connect_board_director
  from public, anon, authenticated;

drop function if exists public.tafi_admin_list_board_directors(uuid);
drop function if exists public.tafi_admin_create_board_director(
  uuid, text, text, text, text, integer
);
drop function if exists public.tafi_admin_update_board_director(
  uuid, uuid, text, text, text, text, integer
);

create or replace function public.tafi_admin_list_board_directors(
  p_session_token uuid
)
returns table (
  director_id uuid,
  name text,
  "position" text,
  description text,
  profile_image_base64 text,
  display_order integer,
  created_at timestamptz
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

  return query
  select director.id,
    director.name,
    director."position",
    director.description,
    replace(encode(director.profile_image_png, 'base64'), E'\n', ''),
    director.display_order,
    director.created_at
  from public.tafi_connect_board_director as director
  order by director.display_order, director.created_at, director.id;
end;
$$;

create or replace function public.tafi_admin_create_board_director(
  p_session_token uuid,
  p_name text,
  p_position text,
  p_description text,
  p_profile_image_png_base64 text,
  p_display_order integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_director_id uuid;
  v_profile_image_base64 text;
  v_profile_image_png bytea;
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

  if nullif(btrim(p_name), '') is null
    or char_length(btrim(p_name)) > 150 then
    raise exception 'Director name must be between 1 and 150 characters';
  end if;

  if nullif(btrim(p_position), '') is null
    or char_length(btrim(p_position)) > 150 then
    raise exception 'Director position must be between 1 and 150 characters';
  end if;

  if char_length(coalesce(p_description, '')) > 5000 then
    raise exception 'Director description must be 5,000 characters or fewer';
  end if;

  v_profile_image_base64 := nullif(btrim(p_profile_image_png_base64), '');
  if v_profile_image_base64 is not null then
    if char_length(v_profile_image_base64) > 1398104 then
      raise exception 'PNG profile image must be 1 MB or smaller';
    end if;

    v_profile_image_png := decode(v_profile_image_base64, 'base64');
    if octet_length(v_profile_image_png) not between 8 and 1048576 then
      raise exception 'PNG profile image must be between 8 bytes and 1 MB';
    end if;

    if substring(v_profile_image_png from 1 for 8)
      <> decode('89504e470d0a1a0a', 'hex') then
      raise exception 'Profile image must be a valid PNG file';
    end if;
  end if;

  insert into public.tafi_connect_board_director (
    name,
    "position",
    description,
    profile_image_png,
    display_order
  )
  values (
    btrim(p_name),
    btrim(p_position),
    btrim(coalesce(p_description, '')),
    v_profile_image_png,
    coalesce(p_display_order, 0)
  )
  returning id into v_director_id;

  return v_director_id;
end;
$$;

create or replace function public.tafi_admin_update_board_director(
  p_session_token uuid,
  p_director_id uuid,
  p_name text,
  p_position text,
  p_description text,
  p_profile_image_png_base64 text,
  p_display_order integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile_image_base64 text;
  v_profile_image_png bytea;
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

  if p_director_id is null then
    raise exception 'Select a board director to update';
  end if;

  if nullif(btrim(p_name), '') is null
    or char_length(btrim(p_name)) > 150 then
    raise exception 'Director name must be between 1 and 150 characters';
  end if;

  if nullif(btrim(p_position), '') is null
    or char_length(btrim(p_position)) > 150 then
    raise exception 'Director position must be between 1 and 150 characters';
  end if;

  if char_length(coalesce(p_description, '')) > 5000 then
    raise exception 'Director description must be 5,000 characters or fewer';
  end if;

  v_profile_image_base64 := nullif(btrim(p_profile_image_png_base64), '');
  if v_profile_image_base64 is not null then
    if char_length(v_profile_image_base64) > 1398104 then
      raise exception 'PNG profile image must be 1 MB or smaller';
    end if;

    v_profile_image_png := decode(v_profile_image_base64, 'base64');
    if octet_length(v_profile_image_png) not between 8 and 1048576 then
      raise exception 'PNG profile image must be between 8 bytes and 1 MB';
    end if;

    if substring(v_profile_image_png from 1 for 8)
      <> decode('89504e470d0a1a0a', 'hex') then
      raise exception 'Profile image must be a valid PNG file';
    end if;
  end if;

  update public.tafi_connect_board_director as director
  set name = btrim(p_name),
    "position" = btrim(p_position),
    description = btrim(coalesce(p_description, '')),
    profile_image_png = coalesce(v_profile_image_png, director.profile_image_png),
    display_order = coalesce(p_display_order, 0)
  where director.id = p_director_id;

  if not found then
    raise exception 'Board director was not found';
  end if;

  return p_director_id;
end;
$$;

create or replace function public.tafi_admin_delete_board_director(
  p_session_token uuid,
  p_director_id uuid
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

  if p_director_id is null then
    raise exception 'Select a board director to delete';
  end if;

  delete from public.tafi_connect_board_director as director
  where director.id = p_director_id;

  if not found then
    raise exception 'Board director was not found';
  end if;

  return true;
end;
$$;

create or replace function public.employee_app_list_board_directors(
  p_session_token uuid
)
returns table (
  director_id uuid,
  name text,
  "position" text,
  description text,
  profile_image_base64 text,
  display_order integer,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  return query
  select director.id,
    director.name,
    director."position",
    director.description,
    replace(encode(director.profile_image_png, 'base64'), E'\n', ''),
    director.display_order,
    director.created_at
  from public.tafi_connect_board_director as director
  order by director.display_order, director.created_at, director.id;
end;
$$;

revoke all on function public.tafi_admin_list_board_directors(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_board_director(
  uuid, text, text, text, text, integer
) from public, anon, authenticated;
revoke all on function public.tafi_admin_update_board_director(
  uuid, uuid, text, text, text, text, integer
) from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_board_director(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_board_directors(uuid)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_board_directors(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_board_director(
  uuid, text, text, text, text, integer
) to anon, authenticated;
grant execute on function public.tafi_admin_update_board_director(
  uuid, uuid, text, text, text, text, integer
) to anon, authenticated;
grant execute on function public.tafi_admin_delete_board_director(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_board_directors(uuid)
  to anon, authenticated;

commit;
