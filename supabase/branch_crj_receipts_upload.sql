begin;

-- Run after branch_management.sql.
create table if not exists public.branch_crj_receipt_upload (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  receipt_date date not null,
  file_name text not null,
  content_type text not null,
  image_data bytea not null check (octet_length(image_data) between 1 and 20971520),
  uploaded_by_branch_admin_id uuid references public.branch_admin(id) on delete set null,
  uploaded_at timestamptz not null default now()
);

create index if not exists branch_crj_receipt_upload_branch_date_idx
  on public.branch_crj_receipt_upload (branch_id, receipt_date desc, uploaded_at desc);

alter table public.branch_crj_receipt_upload enable row level security;
revoke all on table public.branch_crj_receipt_upload from public, anon, authenticated;

create or replace function public.branch_admin_list_crj_receipt_uploads(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns table (
  receipt_id uuid,
  receipt_date date,
  branch_id uuid,
  file_name text,
  content_type text,
  uploaded_at timestamptz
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
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid receipt list page';
  end if;

  return query
  select receipt.id, receipt.receipt_date, receipt.branch_id,
    receipt.file_name, receipt.content_type, receipt.uploaded_at
  from public.branch_crj_receipt_upload as receipt
  where receipt.branch_id = v_branch_id
  order by receipt.receipt_date desc, receipt.uploaded_at desc, receipt.id
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.branch_admin_upload_crj_receipt_image(
  p_session_token uuid,
  p_receipt_date date,
  p_file_name text,
  p_content_type text,
  p_file_base64 text
)
returns uuid
language plpgsql
security definer
set search_path = ''
set statement_timeout = '60s'
as $$
declare
  v_branch_admin_id uuid;
  v_branch_id uuid;
  v_image_data bytea;
  v_receipt_id uuid;
begin
  select branch_admin.id, branch_admin.branch_id
  into v_branch_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_receipt_date is null then
    raise exception 'Select the receipt date';
  end if;
  if nullif(trim(p_file_name), '') is null or length(trim(p_file_name)) > 255 then
    raise exception 'Image file name must be between 1 and 255 characters';
  end if;
  if p_content_type is null or p_content_type not in ('image/jpeg', 'image/png', 'image/webp') then
    raise exception 'Upload a JPEG, PNG, or WebP image';
  end if;
  if p_file_base64 is null or length(p_file_base64) = 0 or length(p_file_base64) > 27962028 then
    raise exception 'Receipt images must be no larger than 20 MB';
  end if;

  v_image_data := decode(p_file_base64, 'base64');
  if octet_length(v_image_data) = 0 or octet_length(v_image_data) > 20971520 then
    raise exception 'Receipt images must be no larger than 20 MB';
  end if;

  insert into public.branch_crj_receipt_upload (
    branch_id,
    receipt_date,
    file_name,
    content_type,
    image_data,
    uploaded_by_branch_admin_id
  )
  values (
    v_branch_id,
    p_receipt_date,
    trim(p_file_name),
    p_content_type,
    v_image_data,
    v_branch_admin_id
  )
  returning id into v_receipt_id;

  return v_receipt_id;
end;
$$;

create or replace function public.branch_admin_get_crj_receipt_image(
  p_session_token uuid,
  p_receipt_id uuid
)
returns table (
  receipt_id uuid,
  receipt_date date,
  branch_id uuid,
  file_name text,
  content_type text,
  file_base64 text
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
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_receipt_id is null then
    raise exception 'Select a receipt image';
  end if;
  if not exists (
    select 1
    from public.branch_crj_receipt_upload as receipt
    where receipt.id = p_receipt_id
      and receipt.branch_id = v_branch_id
  ) then
    raise exception 'Receipt image was not found in this branch';
  end if;

  return query
  select receipt.id, receipt.receipt_date, receipt.branch_id,
    receipt.file_name, receipt.content_type,
    replace(encode(receipt.image_data, 'base64'), E'\n', '')
  from public.branch_crj_receipt_upload as receipt
  where receipt.id = p_receipt_id
    and receipt.branch_id = v_branch_id;
end;
$$;

revoke all on function public.branch_admin_list_crj_receipt_uploads(uuid, integer, integer) from public;
revoke all on function public.branch_admin_upload_crj_receipt_image(uuid, date, text, text, text) from public;
revoke all on function public.branch_admin_get_crj_receipt_image(uuid, uuid) from public;

grant execute on function public.branch_admin_list_crj_receipt_uploads(uuid, integer, integer) to anon, authenticated;
grant execute on function public.branch_admin_upload_crj_receipt_image(uuid, date, text, text, text) to anon, authenticated;
grant execute on function public.branch_admin_get_crj_receipt_image(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
