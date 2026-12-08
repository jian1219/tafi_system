begin;

-- Run after tafi_complete_schema.sql.
-- Employee names are read from public.employee to avoid duplicating profile data.
create table if not exists public.employee_account (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null unique
    references public.employee(id) on delete cascade,
  email text not null,
  password_hash text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  password_updated_at timestamptz not null default now()
);

create unique index if not exists employee_account_email_lower_idx
  on public.employee_account (lower(email));

alter table public.employee_account enable row level security;
revoke all on table public.employee_account from public, anon, authenticated;

create or replace function public.super_admin_list_employee_staff(
  p_super_admin_email text,
  p_super_admin_password text
)
returns table (
  employee_id uuid,
  employee_code text,
  employee_name text,
  branch_name text,
  employment_status text,
  account_id uuid,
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
  select employee.id,
    employee.employee_code,
    employee.name,
    branch.name,
    employee.employment_status,
    employee_account.id,
    employee_account.email,
    employee_account.created_at,
    employee_account.password_updated_at
  from public.employee as employee
  join public.branch as branch on branch.id = employee.branch_id
  left join public.employee_account as employee_account
    on employee_account.employee_id = employee.id
  order by branch.name, employee.name, employee.employee_code;
end;
$$;

create or replace function public.super_admin_save_employee_account(
  p_super_admin_email text,
  p_super_admin_password text,
  p_employee_id uuid,
  p_account_email text,
  p_new_password text default null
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

  if p_employee_id is null or not exists (
    select 1 from public.employee as employee where employee.id = p_employee_id
  ) then
    raise exception 'Employee was not found';
  end if;

  if nullif(v_email, '') is null
    or length(v_email) > 254
    or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Enter a valid employee account email';
  end if;

  select employee_account.id
  into v_account_id
  from public.employee_account as employee_account
  where employee_account.employee_id = p_employee_id
  for update;

  if v_account_id is null then
    if p_new_password is null or length(trim(p_new_password)) < 8 then
      raise exception 'A password of at least 8 characters is required to create the account';
    end if;

    insert into public.employee_account (
      employee_id,
      email,
      password_hash
    )
    values (
      p_employee_id,
      v_email,
      extensions.crypt(p_new_password, extensions.gen_salt('bf'))
    )
    returning id into v_account_id;
  else
    if p_new_password is not null and length(trim(p_new_password)) < 8 then
      raise exception 'A new password must be at least 8 characters';
    end if;

    update public.employee_account as employee_account
    set email = v_email,
      password_hash = case
        when p_new_password is null then employee_account.password_hash
        else extensions.crypt(p_new_password, extensions.gen_salt('bf'))
      end,
      password_updated_at = case
        when p_new_password is null then employee_account.password_updated_at
        else now()
      end,
      updated_at = now()
    where employee_account.id = v_account_id;
  end if;

  return v_account_id;
end;
$$;

revoke all on function public.super_admin_list_employee_staff(text, text) from public;
revoke all on function public.super_admin_save_employee_account(text, text, uuid, text, text) from public;
grant execute on function public.super_admin_list_employee_staff(text, text) to anon, authenticated;
grant execute on function public.super_admin_save_employee_account(text, text, uuid, text, text) to anon, authenticated;

commit;
