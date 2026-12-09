begin;

-- Run after employee_app_authentication.sql,
-- employee_app_data_access.sql, and tafi_admin_management.sql.
do $$
begin
  if to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.tafi_admin_session') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply employee app authentication/data access and TAFI Admin migrations first.';
  end if;
end;
$$;

create table if not exists public.employee_feed_post (
  id uuid primary key default gen_random_uuid(),
  author_employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  post_text text not null default ''
    check (char_length(post_text) <= 5000),
  created_at timestamptz not null default now()
);

create index if not exists employee_feed_post_recent_idx
  on public.employee_feed_post (created_at desc, id desc);

create table if not exists public.employee_feed_post_media (
  post_id uuid primary key
    references public.employee_feed_post(id) on delete cascade,
  content_type text not null
    check (content_type in ('image/jpeg', 'image/png', 'image/webp')),
  image_data bytea not null
    check (octet_length(image_data) between 1 and 2097152),
  created_at timestamptz not null default now()
);

create table if not exists public.employee_feed_comment (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null
    references public.employee_feed_post(id) on delete cascade,
  author_employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  comment_text text not null
    check (
      char_length(trim(comment_text)) between 1 and 2000
      and comment_text = trim(comment_text)
    ),
  created_at timestamptz not null default now()
);

create index if not exists employee_feed_comment_post_recent_idx
  on public.employee_feed_comment (post_id, created_at, id);

create table if not exists public.employee_feed_reaction (
  post_id uuid not null
    references public.employee_feed_post(id) on delete cascade,
  employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  reaction_type text not null
    check (reaction_type in ('like', 'love', 'care', 'haha', 'wow', 'sad', 'angry')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (post_id, employee_account_id)
);

create index if not exists employee_feed_reaction_post_type_idx
  on public.employee_feed_reaction (post_id, reaction_type);

alter table public.employee_feed_post enable row level security;
alter table public.employee_feed_post_media enable row level security;
alter table public.employee_feed_comment enable row level security;
alter table public.employee_feed_reaction enable row level security;

revoke all on table public.employee_feed_post,
  public.employee_feed_post_media,
  public.employee_feed_comment,
  public.employee_feed_reaction
from public, anon, authenticated;

create or replace function public.employee_app_create_feed_post(
  p_session_token uuid,
  p_post_text text default null,
  p_image_content_type text default null,
  p_image_base64 text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '30s'
as $$
declare
  v_employee_id uuid;
  v_employee_account_id uuid;
  v_post_text text := nullif(trim(p_post_text), '');
  v_image_data bytea;
  v_post_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;

  if v_post_text is not null and char_length(v_post_text) > 5000 then
    raise exception 'Post text must be 5,000 characters or fewer.';
  end if;

  if p_image_base64 is null then
    if p_image_content_type is not null then
      raise exception 'Image content type requires an image.';
    end if;
  else
    if p_image_content_type is null
      or p_image_content_type not in ('image/jpeg', 'image/png', 'image/webp') then
      raise exception 'Choose a JPEG, PNG, or WebP image.';
    end if;
    if length(p_image_base64) = 0 or length(p_image_base64) > 2796204 then
      raise exception 'Post images must be no larger than 2 MB.';
    end if;

    v_image_data := decode(p_image_base64, 'base64');
    if octet_length(v_image_data) = 0 or octet_length(v_image_data) > 2097152 then
      raise exception 'Post images must be no larger than 2 MB.';
    end if;
  end if;

  if v_post_text is null and v_image_data is null then
    raise exception 'Enter post text or attach an image.';
  end if;

  if not exists (
    select 1
    from public.employee as employee
    where employee.id = v_employee_id
      and employee.employment_status = 'active'
  ) then
    raise exception 'An active employee account is required.';
  end if;

  insert into public.employee_feed_post (
    author_employee_account_id,
    post_text
  )
  values (v_employee_account_id, coalesce(v_post_text, ''))
  returning id into v_post_id;

  if v_image_data is not null then
    insert into public.employee_feed_post_media (
      post_id,
      content_type,
      image_data
    )
    values (v_post_id, p_image_content_type, v_image_data);
  end if;

  return v_post_id;
end;
$$;

create or replace function public.employee_app_list_feed_posts(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 20
)
returns table (
  post_id uuid,
  author_employee_id uuid,
  author_name text,
  employee_code text,
  branch_name text,
  post_text text,
  has_image boolean,
  image_content_type text,
  created_at timestamptz,
  reaction_counts jsonb,
  comment_count bigint,
  my_reaction text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
begin
  perform public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 50 then
    raise exception 'Feed pagination must use an offset of zero or greater and a page size from 1 to 50.';
  end if;

  return query
  select post.id,
         employee.id,
         employee.name,
         employee.employee_code,
         branch.name,
         post.post_text,
         media.post_id is not null,
         media.content_type,
         post.created_at,
         coalesce(reaction_summary.reaction_counts, '{}'::jsonb),
         (
           select count(*)::bigint
           from public.employee_feed_comment as comment
           where comment.post_id = post.id
         ),
         my_reaction.reaction_type
  from public.employee_feed_post as post
  join public.employee_account as account
    on account.id = post.author_employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_feed_post_media as media
    on media.post_id = post.id
  left join lateral (
    select jsonb_object_agg(counts.reaction_type, counts.reaction_count) as reaction_counts
    from (
      select reaction.reaction_type, count(*)::integer as reaction_count
      from public.employee_feed_reaction as reaction
      where reaction.post_id = post.id
      group by reaction.reaction_type
    ) as counts
  ) as reaction_summary on true
  left join public.employee_feed_reaction as my_reaction
    on my_reaction.post_id = post.id
    and my_reaction.employee_account_id = v_employee_account_id
  order by post.created_at desc, post.id desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.employee_app_get_feed_post_image(
  p_session_token uuid,
  p_post_id uuid
)
returns table (
  content_type text,
  image_base64 text
)
language plpgsql
security definer
set search_path = ''
set statement_timeout = '30s'
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  return query
  select media.content_type,
         encode(media.image_data, 'base64')
  from public.employee_feed_post_media as media
  where media.post_id = p_post_id;
end;
$$;

create or replace function public.employee_app_list_feed_comments(
  p_session_token uuid,
  p_post_id uuid,
  p_offset integer default 0,
  p_limit integer default 50
)
returns table (
  comment_id uuid,
  post_id uuid,
  author_employee_id uuid,
  author_name text,
  employee_code text,
  branch_name text,
  comment_text text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.employee_app_current_employee_id(p_session_token);

  if p_post_id is null or not exists (
    select 1 from public.employee_feed_post as post where post.id = p_post_id
  ) then
    raise exception 'The selected post was not found.';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Comment pagination must use an offset of zero or greater and a page size from 1 to 100.';
  end if;

  return query
  select comment.id,
         comment.post_id,
         employee.id,
         employee.name,
         employee.employee_code,
         branch.name,
         comment.comment_text,
         comment.created_at
  from public.employee_feed_comment as comment
  join public.employee_account as account
    on account.id = comment.author_employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where comment.post_id = p_post_id
  order by comment.created_at, comment.id
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.employee_app_add_feed_comment(
  p_session_token uuid,
  p_post_id uuid,
  p_comment_text text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_employee_account_id uuid;
  v_comment_text text := nullif(trim(p_comment_text), '');
  v_comment_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_post_id is null or not exists (
    select 1 from public.employee_feed_post as post where post.id = p_post_id
  ) then
    raise exception 'The selected post was not found.';
  end if;
  if v_comment_text is null or char_length(v_comment_text) > 2000 then
    raise exception 'Comment text must contain 1 to 2,000 characters.';
  end if;
  if not exists (
    select 1 from public.employee as employee
    where employee.id = v_employee_id and employee.employment_status = 'active'
  ) then
    raise exception 'An active employee account is required.';
  end if;

  insert into public.employee_feed_comment (
    post_id,
    author_employee_account_id,
    comment_text
  )
  values (p_post_id, v_employee_account_id, v_comment_text)
  returning id into v_comment_id;

  return v_comment_id;
end;
$$;

create or replace function public.employee_app_set_feed_reaction(
  p_session_token uuid,
  p_post_id uuid,
  p_reaction_type text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_account_id uuid;
begin
  perform public.employee_app_current_employee_id(p_session_token);

  select app_session.employee_account_id
  into v_employee_account_id
  from public.employee_app_session as app_session
  where app_session.session_token = p_session_token
    and app_session.expires_at > now();

  if not found then
    raise exception 'Employee app session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_post_id is null or not exists (
    select 1 from public.employee_feed_post as post where post.id = p_post_id
  ) then
    raise exception 'The selected post was not found.';
  end if;
  if p_reaction_type is not null and p_reaction_type not in (
    'like', 'love', 'care', 'haha', 'wow', 'sad', 'angry'
  ) then
    raise exception 'Choose a supported post reaction or null to remove your reaction.';
  end if;

  if p_reaction_type is null then
    delete from public.employee_feed_reaction as reaction
    where reaction.post_id = p_post_id
      and reaction.employee_account_id = v_employee_account_id;
    return null;
  end if;

  insert into public.employee_feed_reaction as saved (
    post_id,
    employee_account_id,
    reaction_type
  )
  values (p_post_id, v_employee_account_id, p_reaction_type)
  on conflict (post_id, employee_account_id) do update
  set reaction_type = excluded.reaction_type,
      updated_at = now();

  return p_reaction_type;
end;
$$;

create or replace function public.tafi_admin_list_employee_feed_posts(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 50
)
returns table (
  post_id uuid,
  author_employee_id uuid,
  author_name text,
  employee_code text,
  branch_name text,
  post_text text,
  has_image boolean,
  image_content_type text,
  created_at timestamptz,
  reaction_counts jsonb,
  comment_count bigint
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
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'Post pagination must use an offset of zero or greater and a page size from 1 to 100.';
  end if;

  return query
  select post.id,
         employee.id,
         employee.name,
         employee.employee_code,
         branch.name,
         post.post_text,
         media.post_id is not null,
         media.content_type,
         post.created_at,
         coalesce(reaction_summary.reaction_counts, '{}'::jsonb),
         (
           select count(*)::bigint
           from public.employee_feed_comment as comment
           where comment.post_id = post.id
         )
  from public.employee_feed_post as post
  join public.employee_account as account
    on account.id = post.author_employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  left join public.employee_feed_post_media as media
    on media.post_id = post.id
  left join lateral (
    select jsonb_object_agg(counts.reaction_type, counts.reaction_count) as reaction_counts
    from (
      select reaction.reaction_type, count(*)::integer as reaction_count
      from public.employee_feed_reaction as reaction
      where reaction.post_id = post.id
      group by reaction.reaction_type
    ) as counts
  ) as reaction_summary on true
  order by post.created_at desc, post.id desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.tafi_admin_get_employee_feed_post_image(
  p_session_token uuid,
  p_post_id uuid
)
returns table (
  content_type text,
  image_base64 text
)
language plpgsql
security definer
set search_path = ''
set statement_timeout = '30s'
as $$
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;

  return query
  select media.content_type,
         encode(media.image_data, 'base64')
  from public.employee_feed_post_media as media
  where media.post_id = p_post_id;
end;
$$;

create or replace function public.tafi_admin_delete_employee_feed_post(
  p_session_token uuid,
  p_post_id uuid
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
    raise exception 'TAFI Admin session is invalid or expired'
      using errcode = '28000';
  end if;
  if p_post_id is null then
    raise exception 'A post is required.';
  end if;

  delete from public.employee_feed_post as post
  where post.id = p_post_id;

  return found;
end;
$$;

revoke all on function public.employee_app_create_feed_post(uuid, text, text, text)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_feed_posts(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_get_feed_post_image(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.employee_app_list_feed_comments(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.employee_app_add_feed_comment(uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.employee_app_set_feed_reaction(uuid, uuid, text)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_employee_feed_posts(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_get_employee_feed_post_image(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_employee_feed_post(uuid, uuid)
  from public, anon, authenticated;

grant execute on function public.employee_app_create_feed_post(uuid, text, text, text)
  to anon, authenticated;
grant execute on function public.employee_app_list_feed_posts(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_get_feed_post_image(uuid, uuid)
  to anon, authenticated;
grant execute on function public.employee_app_list_feed_comments(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.employee_app_add_feed_comment(uuid, uuid, text)
  to anon, authenticated;
grant execute on function public.employee_app_set_feed_reaction(uuid, uuid, text)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_employee_feed_posts(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_get_employee_feed_post_image(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_delete_employee_feed_post(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
