begin;

-- Run after super_admin_standalone_employee_accounts.sql.
-- Only active employee-linked accounts can authenticate to the employee app.

create table if not exists public.employee_app_session (
  session_token uuid primary key default gen_random_uuid(),
  employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);

create index if not exists employee_app_session_expiry_idx
  on public.employee_app_session (expires_at);

create index if not exists employee_app_session_account_expiry_idx
  on public.employee_app_session (employee_account_id, expires_at);

alter table public.employee_app_session enable row level security;
revoke all on table public.employee_app_session from public, anon, authenticated;

create or replace function public.employee_app_revoke_sessions_on_password_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.password_hash is distinct from old.password_hash then
    delete from public.employee_app_session
    where employee_account_id = new.id;
  end if;

  return new;
end;
$$;

revoke all on function public.employee_app_revoke_sessions_on_password_change() from public;

drop trigger if exists employee_app_revoke_sessions_on_password_change
  on public.employee_account;

create trigger employee_app_revoke_sessions_on_password_change
after update of password_hash on public.employee_account
for each row
execute function public.employee_app_revoke_sessions_on_password_change();

create or replace function public.employee_app_revoke_sessions_on_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.employment_status is distinct from old.employment_status
    and new.employment_status <> 'active' then
    delete from public.employee_app_session as app_session
    using public.employee_account as account
    where account.id = app_session.employee_account_id
      and account.employee_id = new.id;
  end if;

  return new;
end;
$$;

revoke all on function public.employee_app_revoke_sessions_on_status_change() from public;

drop trigger if exists employee_app_revoke_sessions_on_status_change
  on public.employee;

create trigger employee_app_revoke_sessions_on_status_change
after update of employment_status on public.employee
for each row
execute function public.employee_app_revoke_sessions_on_status_change();

create or replace function public.employee_app_login(
  p_email text,
  p_password text
)
returns table (
  session_token uuid,
  session_expires_at timestamptz,
  account_id uuid,
  employee_id uuid,
  account_email text,
  employee_code text,
  employee_name text,
  branch_id uuid,
  branch_name text,
  employment_status text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account record;
  v_session_token uuid := gen_random_uuid();
  v_session_expires_at timestamptz := now() + interval '12 hours';
begin
  if p_email is null or p_password is null then
    return;
  end if;

  select account.id,
    account.employee_id,
    account.email as account_email,
    employee.employee_code,
    employee.name as employee_name,
    employee.branch_id,
    branch.name as branch_name,
    employee.employment_status
  into v_account
  from public.employee_account as account
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where lower(account.email) = lower(trim(p_email))
    and account.password_hash = extensions.crypt(
      p_password,
      account.password_hash
    )
    and employee.employment_status = 'active'
  limit 1;

  if not found then
    return;
  end if;

  delete from public.employee_app_session
  where expires_at <= now();

  insert into public.employee_app_session (
    session_token,
    employee_account_id,
    expires_at
  )
  values (
    v_session_token,
    v_account.id,
    v_session_expires_at
  );

  return query
  select v_session_token,
    v_session_expires_at,
    v_account.id,
    v_account.employee_id,
    v_account.account_email,
    v_account.employee_code,
    v_account.employee_name,
    v_account.branch_id,
    v_account.branch_name,
    v_account.employment_status;
end;
$$;

create or replace function public.employee_app_get_profile(
  p_session_token uuid
)
returns table (
  account_id uuid,
  employee_id uuid,
  account_email text,
  employee_code text,
  employee_name text,
  branch_id uuid,
  branch_name text,
  employment_status text,
  session_expires_at timestamptz
)
language sql
security definer
set search_path = ''
as $$
  select account.id,
    employee.id,
    account.email,
    employee.employee_code,
    employee.name,
    employee.branch_id,
    branch.name,
    employee.employment_status,
    app_session.expires_at
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';
$$;

create or replace function public.employee_app_logout(
  p_session_token uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.employee_app_session
  where session_token = p_session_token;

  return found;
end;
$$;

revoke all on function public.employee_app_login(text, text) from public;
revoke all on function public.employee_app_get_profile(uuid) from public;
revoke all on function public.employee_app_logout(uuid) from public;

grant execute on function public.employee_app_login(text, text) to anon, authenticated;
grant execute on function public.employee_app_get_profile(uuid) to anon, authenticated;
grant execute on function public.employee_app_logout(uuid) to anon, authenticated;

commit;
