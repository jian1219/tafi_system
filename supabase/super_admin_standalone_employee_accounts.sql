begin;

-- Run after super_admin_employee_accounts.sql.
-- A null employee_id identifies a standalone account that is not tied to
-- public.employee. account_name is required only for standalone accounts.
alter table public.employee_account
  add column if not exists account_name text;

alter table public.employee_account
  alter column employee_id drop not null;

alter table public.employee_account
  drop constraint if exists employee_account_employee_id_key;

create unique index if not exists employee_account_employee_id_unique_idx
  on public.employee_account (employee_id)
  where employee_id is not null;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.employee_account'::regclass
      and conname = 'employee_account_standalone_name_check'
  ) then
    alter table public.employee_account
      add constraint employee_account_standalone_name_check
      check (
        employee_id is not null
        or nullif(trim(account_name), '') is not null
      );
  end if;
end;
$$;

create or replace function public.super_admin_list_standalone_employee_accounts(
  p_super_admin_email text,
  p_super_admin_password text
)
returns table (
  account_id uuid,
  account_name text,
  account_email text,
  account_created_at timestamptz,
  password_updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(
        p_super_admin_password,
        account.password_hash
      )
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  return query
  select employee_account.id,
    employee_account.account_name,
    employee_account.email,
    employee_account.created_at,
    employee_account.password_updated_at
  from public.employee_account as employee_account
  where employee_account.employee_id is null
  order by employee_account.account_name, employee_account.email;
end;
$$;

create or replace function public.super_admin_create_standalone_employee_account(
  p_super_admin_email text,
  p_super_admin_password text,
  p_account_name text,
  p_account_email text,
  p_account_password text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account_id uuid;
  v_email text := lower(trim(p_account_email));
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(
        p_super_admin_password,
        account.password_hash
      )
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if nullif(trim(p_account_name), '') is null
    or length(trim(p_account_name)) > 200 then
    raise exception 'Account name must be between 1 and 200 characters';
  end if;
  if nullif(v_email, '') is null
    or length(v_email) > 254
    or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Enter a valid account email';
  end if;
  if p_account_password is null or length(trim(p_account_password)) < 8 then
    raise exception 'A password of at least 8 characters is required';
  end if;
  if exists (
    select 1
    from public.employee_account as employee_account
    where lower(employee_account.email) = v_email
  ) then
    raise exception 'An employee account with this email already exists';
  end if;

  insert into public.employee_account (
    account_name,
    email,
    password_hash
  )
  values (
    trim(p_account_name),
    v_email,
    extensions.crypt(p_account_password, extensions.gen_salt('bf'))
  )
  returning id into v_account_id;

  return v_account_id;
end;
$$;

create or replace function public.super_admin_save_standalone_employee_account(
  p_super_admin_email text,
  p_super_admin_password text,
  p_account_id uuid,
  p_account_name text,
  p_account_email text,
  p_new_password text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email text := lower(trim(p_account_email));
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(
        p_super_admin_password,
        account.password_hash
      )
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if nullif(trim(p_account_name), '') is null
    or length(trim(p_account_name)) > 200 then
    raise exception 'Account name must be between 1 and 200 characters';
  end if;
  if nullif(v_email, '') is null
    or length(v_email) > 254
    or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Enter a valid account email';
  end if;
  if p_new_password is not null and length(trim(p_new_password)) < 8 then
    raise exception 'A new password must be at least 8 characters';
  end if;

  update public.employee_account as employee_account
  set account_name = trim(p_account_name),
    email = v_email,
    password_hash = case
      when p_new_password is null then employee_account.password_hash
      else extensions.crypt(p_new_password, extensions.gen_salt('bf'))
    end,
    password_updated_at = case
      when p_new_password is null then employee_account.password_updated_at
      else now()
    end,
    updated_at = now()
  where employee_account.id = p_account_id
    and employee_account.employee_id is null;

  if not found then
    raise exception 'Standalone employee account was not found';
  end if;

  return true;
end;
$$;

revoke all on function public.super_admin_list_standalone_employee_accounts(text, text) from public;
revoke all on function public.super_admin_create_standalone_employee_account(text, text, text, text, text) from public;
revoke all on function public.super_admin_save_standalone_employee_account(text, text, uuid, text, text, text) from public;
grant execute on function public.super_admin_list_standalone_employee_accounts(text, text) to anon, authenticated;
grant execute on function public.super_admin_create_standalone_employee_account(text, text, text, text, text) to anon, authenticated;
grant execute on function public.super_admin_save_standalone_employee_account(text, text, uuid, text, text, text) to anon, authenticated;

commit;
