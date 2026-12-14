-- TAFI SYSTEM SUPABASE SCHEMA - PART 17 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_inventory.sql =====
-- Run after branch_management.sql, tafi_admin_management.sql, tafi_stock_inventory.sql, and accountant_management.sql.
begin;

create table if not exists public.branch_inventory (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  stock_inventory_id uuid
    references public.tafi_stock_inventory(id) on delete restrict,
  local_stock_no text,
  local_item_description text,
  local_unit_of_measure text,
  local_category text,
  available numeric(14, 3) not null default 0,
  created_at timestamptz not null default now(),
  unique (branch_id, stock_inventory_id)
);

alter table public.branch_inventory
  alter column stock_inventory_id drop not null,
  add column if not exists local_stock_no text,
  add column if not exists local_item_description text,
  add column if not exists local_unit_of_measure text,
  add column if not exists local_category text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.branch_inventory'::regclass
      and conname = 'branch_inventory_item_source_check'
  ) then
    alter table public.branch_inventory
      add constraint branch_inventory_item_source_check
      check (
        (stock_inventory_id is not null
          and local_stock_no is null
          and local_item_description is null
          and local_unit_of_measure is null
          and local_category is null)
        or (stock_inventory_id is null
          and nullif(btrim(local_stock_no), '') is not null
          and nullif(btrim(local_item_description), '') is not null
          and nullif(btrim(local_unit_of_measure), '') is not null
          and nullif(btrim(local_category), '') is not null)
      );
  end if;
end;
$$;

create unique index if not exists branch_inventory_local_stock_no_uidx
  on public.branch_inventory (branch_id, lower(local_stock_no))
  where stock_inventory_id is null;

do $$
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'branch_inventory'
      and column_name = 'onhand'
  ) then
    alter table public.branch_inventory
      add column available_migration numeric(14, 3);

    update public.branch_inventory
    set available_migration = onhand - allocated;

    alter table public.branch_inventory drop column available;
    alter table public.branch_inventory drop column onhand;
    alter table public.branch_inventory drop column allocated;
    alter table public.branch_inventory
      rename column available_migration to available;
    alter table public.branch_inventory
      alter column available set default 0;
    alter table public.branch_inventory
      alter column available set not null;
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.branch_inventory'::regclass
      and conname = 'branch_inventory_available_nonnegative_check'
  ) then
    alter table public.branch_inventory
      add constraint branch_inventory_available_nonnegative_check
      check (available >= 0);
  end if;
end;
$$;

create index if not exists branch_inventory_branch_idx
  on public.branch_inventory (branch_id);

create table if not exists public.branch_inventory_daily_log (
  id uuid primary key default gen_random_uuid(),
  branch_inventory_id uuid not null
    references public.branch_inventory(id) on delete cascade,
  usage_date date not null,
  beginning_stock numeric(14, 3) not null check (beginning_stock >= 0),
  usage_quantity numeric(14, 3) not null default 0 check (usage_quantity >= 0),
  ending_stock numeric(14, 3)
    generated always as (beginning_stock - usage_quantity) stored,
  created_at timestamptz not null default now(),
  unique (branch_inventory_id, usage_date),
  check (usage_quantity <= beginning_stock)
);

alter table public.branch_inventory_daily_log
  drop column if exists opening_stock;

create index if not exists branch_inventory_daily_log_date_idx
  on public.branch_inventory_daily_log (branch_inventory_id, usage_date desc);

alter table public.branch_inventory enable row level security;
revoke all on table public.branch_inventory from public, anon, authenticated;
alter table public.branch_inventory_daily_log enable row level security;
revoke all on table public.branch_inventory_daily_log from public, anon, authenticated;

drop function if exists public.branch_admin_list_tafi_stock_items(uuid);
create function public.branch_admin_list_tafi_stock_items(
  p_session_token uuid
)
returns table (
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.branch_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         inventory.category,
         coalesce(barcode_totals.item_count, 0::numeric)
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join (
    select saved.stock_no, sum(saved.scan_count)::numeric as item_count
    from public.tafi_admin_stock_in_scans as saved
    group by saved.stock_no
  ) as barcode_totals
    on barcode_totals.stock_no = stock.stock_no
  order by inventory.category, stock.stock_no;
end;
$$;

drop function if exists public.branch_admin_list_inventory(uuid);

create function public.branch_admin_list_inventory(
  p_session_token uuid
)
returns table (
  branch_inventory_id uuid,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric,
  created_at timestamptz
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

  return query
  select branch_stock.id,
         stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(inventory.category, branch_stock.local_category),
         branch_stock.available,
         branch_stock.created_at
  from public.branch_inventory as branch_stock
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where branch_stock.branch_id = v_branch_id
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

drop function if exists public.branch_admin_add_inventory_item(uuid, uuid, numeric);

create function public.branch_admin_add_inventory_item(
  p_session_token uuid,
  p_stock_inventory_id uuid,
  p_available numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_branch_inventory_id uuid;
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

  if p_stock_inventory_id is null then
    raise exception 'A TAFI stock item is required';
  end if;

  if p_available is null or p_available < 0 then
    raise exception 'Available quantity must be zero or greater';
  end if;

  insert into public.branch_inventory (branch_id, stock_inventory_id, available)
  values (v_branch_id, p_stock_inventory_id, p_available)
  returning id into v_branch_inventory_id;

  return v_branch_inventory_id;
end;
$$;

create or replace function public.branch_admin_add_local_inventory_item(
  p_session_token uuid,
  p_stock_no text,
  p_category text,
  p_item_description text,
  p_unit_of_measure text,
  p_available numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_branch_inventory_id uuid;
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
  if nullif(btrim(p_stock_no), '') is null
    or nullif(btrim(p_category), '') is null
    or nullif(btrim(p_item_description), '') is null
    or nullif(btrim(p_unit_of_measure), '') is null then
    raise exception 'Stock number, category, item description, and unit of measure are required';
  end if;
  if length(btrim(p_stock_no)) > 64
    or length(btrim(p_category)) > 100
    or length(btrim(p_item_description)) > 200
    or length(btrim(p_unit_of_measure)) > 64 then
    raise exception 'Inventory item details exceed the allowed length';
  end if;
  if p_available is null or p_available < 0 or p_available <> round(p_available, 3) then
    raise exception 'Available quantity must be zero or greater with up to three decimal places';
  end if;
  if exists (
    select 1
    from public.branch_inventory as branch_stock
    left join public.tafi_stock_inventory as stock
      on stock.id = branch_stock.stock_inventory_id
    where branch_stock.branch_id = v_branch_id
      and lower(coalesce(stock.stock_no, branch_stock.local_stock_no)) = lower(btrim(p_stock_no))
  ) then
    raise exception 'That stock number already exists in this branch';
  end if;

  insert into public.branch_inventory (
    branch_id,
    local_stock_no,
    local_category,
    local_item_description,
    local_unit_of_measure,
    available
  )
  values (
    v_branch_id,
    btrim(p_stock_no),
    btrim(p_category),
    btrim(p_item_description),
    btrim(p_unit_of_measure),
    p_available
  )
  returning id into v_branch_inventory_id;

  return v_branch_inventory_id;
end;
$$;

drop function if exists public.tafi_admin_list_branch_inventory(uuid);

create function public.tafi_admin_list_branch_inventory(
  p_session_token uuid
)
returns table (
  branch_inventory_id uuid,
  branch_name text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric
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
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  return query
  select branch_stock.id,
         branch.name,
         stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(inventory.category, branch_stock.local_category),
         branch_stock.available
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by branch.name,
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

drop function if exists public.accountant_list_branch_stock_inventory(uuid);

create function public.accountant_list_branch_stock_inventory(
  p_session_token uuid
)
returns table (
  branch_inventory_id uuid,
  branch_name text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select branch_stock.id,
         branch.name,
         stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(inventory.category, branch_stock.local_category),
         branch_stock.available,
         branch_stock.created_at
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by branch.name,
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.accountant_list_inventory_branches(
  p_session_token uuid
)
returns table (
  branch_id uuid,
  branch_name text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select branch.id, branch.name
  from public.branch as branch
  order by branch.name;
end;
$$;

drop function if exists public.branch_admin_list_inventory_daily_log(uuid);

create function public.branch_admin_list_inventory_daily_log(
  p_session_token uuid
)
returns table (
  usage_date date,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  beginning_stock numeric,
  usage_quantity numeric,
  ending_stock numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_usage_date date := timezone('Asia/Manila', now())::date;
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

  return query
  select v_usage_date,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(today_log.beginning_stock, previous_log.ending_stock, branch_stock.available),
         coalesce(today_log.usage_quantity, 0),
         coalesce(
           today_log.ending_stock,
           today_log.beginning_stock,
           previous_log.ending_stock,
           branch_stock.available
         )
  from public.branch_inventory as branch_stock
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join lateral (
    select daily_log.ending_stock
    from public.branch_inventory_daily_log as daily_log
    where daily_log.branch_inventory_id = branch_stock.id
      and daily_log.usage_date < v_usage_date
    order by daily_log.usage_date desc
    limit 1
  ) as previous_log on true
  left join public.branch_inventory_daily_log as today_log
    on today_log.branch_inventory_id = branch_stock.id
    and today_log.usage_date = v_usage_date
  where branch_stock.branch_id = v_branch_id
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.branch_admin_list_inventory_usage_dates(
  p_session_token uuid
)
returns table (
  usage_date date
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

  return query
  select distinct daily_log.usage_date
  from public.branch_inventory_daily_log as daily_log
  join public.branch_inventory as branch_stock
    on branch_stock.id = daily_log.branch_inventory_id
  where branch_stock.branch_id = v_branch_id
  order by daily_log.usage_date desc;
end;
$$;

create or replace function public.branch_admin_list_inventory_usage_history(
  p_session_token uuid,
  p_usage_date date
)
returns table (
  usage_date date,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  beginning_stock numeric,
  usage_quantity numeric,
  ending_stock numeric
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

  if p_usage_date is null or p_usage_date > timezone('Asia/Manila', now())::date then
    raise exception 'A valid usage history date is required';
  end if;

  return query
  select daily_log.usage_date,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         daily_log.beginning_stock,
         daily_log.usage_quantity,
         daily_log.ending_stock
  from public.branch_inventory_daily_log as daily_log
  join public.branch_inventory as branch_stock
    on branch_stock.id = daily_log.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where branch_stock.branch_id = v_branch_id
    and daily_log.usage_date = p_usage_date
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.branch_admin_list_inventory_monthly_usage(
  p_session_token uuid,
  p_month_start date
)
returns table (
  month_start date,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  usage_total numeric,
  days_recorded bigint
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

  if p_month_start is null
    or p_month_start <> date_trunc('month', p_month_start::timestamp)::date
    or p_month_start > date_trunc('month', timezone('Asia/Manila', now()))::date then
    raise exception 'A valid current or past month is required';
  end if;

  return query
  select p_month_start,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(sum(daily_log.usage_quantity), 0)::numeric,
         count(daily_log.id)::bigint
  from public.branch_inventory as branch_stock
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join public.branch_inventory_daily_log as daily_log
    on daily_log.branch_inventory_id = branch_stock.id
    and daily_log.usage_date >= p_month_start
    and daily_log.usage_date < (p_month_start + interval '1 month')::date
  where branch_stock.branch_id = v_branch_id
  group by branch_stock.id,
           coalesce(stock.stock_no, branch_stock.local_stock_no),
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.item_description, branch_stock.local_item_description),
           coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure)
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.accountant_list_branch_inventory_usage_history(
  p_session_token uuid,
  p_branch_id uuid,
  p_usage_date date
)
returns table (
  usage_date date,
  branch_id uuid,
  branch_name text,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  beginning_stock numeric,
  usage_quantity numeric,
  ending_stock numeric
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Selected branch was not found';
  end if;

  if p_usage_date is null or p_usage_date > timezone('Asia/Manila', now())::date then
    raise exception 'A valid usage history date is required';
  end if;

  return query
  select daily_log.usage_date,
         branch.id,
         branch.name,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         daily_log.beginning_stock,
         daily_log.usage_quantity,
         daily_log.ending_stock
  from public.branch_inventory_daily_log as daily_log
  join public.branch_inventory as branch_stock
    on branch_stock.id = daily_log.branch_inventory_id
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where branch_stock.branch_id = p_branch_id
    and daily_log.usage_date = p_usage_date
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.accountant_list_branch_inventory_monthly_usage(
  p_session_token uuid,
  p_branch_id uuid,
  p_month_start date
)
returns table (
  month_start date,
  branch_id uuid,
  branch_name text,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  usage_total numeric,
  days_recorded bigint
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Selected branch was not found';
  end if;

  if p_month_start is null
    or p_month_start <> date_trunc('month', p_month_start::timestamp)::date
    or p_month_start > date_trunc('month', timezone('Asia/Manila', now()))::date then
    raise exception 'A valid current or past month is required';
  end if;

  return query
  select p_month_start,
         branch.id,
         branch.name,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(sum(daily_log.usage_quantity), 0)::numeric,
         count(daily_log.id)::bigint
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join public.branch_inventory_daily_log as daily_log
    on daily_log.branch_inventory_id = branch_stock.id
    and daily_log.usage_date >= p_month_start
    and daily_log.usage_date < (p_month_start + interval '1 month')::date
  where branch_stock.branch_id = p_branch_id
  group by branch.id,
           branch.name,
           branch_stock.id,
           coalesce(stock.stock_no, branch_stock.local_stock_no),
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.item_description, branch_stock.local_item_description),
           coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure)
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.tafi_admin_list_branch_inventory_usage_history(
  p_session_token uuid,
  p_branch_id uuid,
  p_usage_date date
)
returns table (
  usage_date date,
  branch_id uuid,
  branch_name text,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  beginning_stock numeric,
  usage_quantity numeric,
  ending_stock numeric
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
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Selected branch was not found';
  end if;

  if p_usage_date is null or p_usage_date > timezone('Asia/Manila', now())::date then
    raise exception 'A valid usage history date is required';
  end if;

  return query
  select daily_log.usage_date,
         branch.id,
         branch.name,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         daily_log.beginning_stock,
         daily_log.usage_quantity,
         daily_log.ending_stock
  from public.branch_inventory_daily_log as daily_log
  join public.branch_inventory as branch_stock
    on branch_stock.id = daily_log.branch_inventory_id
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where branch_stock.branch_id = p_branch_id
    and daily_log.usage_date = p_usage_date
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.tafi_admin_list_branch_inventory_monthly_usage(
  p_session_token uuid,
  p_branch_id uuid,
  p_month_start date
)
returns table (
  month_start date,
  branch_id uuid,
  branch_name text,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  usage_total numeric,
  days_recorded bigint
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
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_id is null
    or not exists (select 1 from public.branch where id = p_branch_id) then
    raise exception 'Selected branch was not found';
  end if;

  if p_month_start is null
    or p_month_start <> date_trunc('month', p_month_start::timestamp)::date
    or p_month_start > date_trunc('month', timezone('Asia/Manila', now()))::date then
    raise exception 'A valid current or past month is required';
  end if;

  return query
  select p_month_start,
         branch.id,
         branch.name,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(sum(daily_log.usage_quantity), 0)::numeric,
         count(daily_log.id)::bigint
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join public.branch_inventory_daily_log as daily_log
    on daily_log.branch_inventory_id = branch_stock.id
    and daily_log.usage_date >= p_month_start
    and daily_log.usage_date < (p_month_start + interval '1 month')::date
  where branch_stock.branch_id = p_branch_id
  group by branch.id,
           branch.name,
           branch_stock.id,
           coalesce(stock.stock_no, branch_stock.local_stock_no),
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.item_description, branch_stock.local_item_description),
           coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure)
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.branch_admin_record_inventory_daily_usage(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_usage_quantity numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_branch_available numeric(14, 3);
  v_usage_date date := timezone('Asia/Manila', now())::date;
  v_beginning_stock numeric(14, 3);
  v_previous_usage numeric(14, 3);
  v_usage_delta numeric(14, 3);
  v_daily_log_id uuid;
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

  if p_usage_quantity is null or p_usage_quantity < 0 then
    raise exception 'Daily usage must be zero or greater';
  end if;

  if p_usage_quantity <> round(p_usage_quantity, 3) then
    raise exception 'Daily usage can have up to three decimal places';
  end if;

  select branch_stock.available
  into v_branch_available
  from public.branch_inventory as branch_stock
  where branch_stock.id = p_branch_inventory_id
    and branch_stock.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'The selected inventory item does not belong to this branch';
  end if;

  select daily_log.id,
         daily_log.beginning_stock,
         daily_log.usage_quantity
  into v_daily_log_id,
       v_beginning_stock,
       v_previous_usage
  from public.branch_inventory_daily_log as daily_log
  where daily_log.branch_inventory_id = p_branch_inventory_id
    and daily_log.usage_date = v_usage_date
  for update;

  if found then
    if p_usage_quantity > v_beginning_stock then
      raise exception 'Daily usage cannot exceed the beginning stock';
    end if;

    v_usage_delta := p_usage_quantity - v_previous_usage;
    if v_usage_delta > v_branch_available then
      raise exception 'Daily usage exceeds the available branch stock';
    end if;

    update public.branch_inventory
    set available = available - v_usage_delta
    where id = p_branch_inventory_id;

    update public.branch_inventory_daily_log
    set usage_quantity = p_usage_quantity
    where id = v_daily_log_id;

    return v_daily_log_id;
  end if;

  select coalesce(
    (
      select daily_log.ending_stock
      from public.branch_inventory_daily_log as daily_log
      where daily_log.branch_inventory_id = p_branch_inventory_id
        and daily_log.usage_date < v_usage_date
      order by daily_log.usage_date desc
      limit 1
    ),
    v_branch_available
  )
  into v_beginning_stock;

  if p_usage_quantity > v_beginning_stock
    or p_usage_quantity > v_branch_available then
    raise exception 'Daily usage exceeds the available beginning stock';
  end if;

  insert into public.branch_inventory_daily_log (
    branch_inventory_id,
    usage_date,
    beginning_stock,
    usage_quantity
  )
  values (
    p_branch_inventory_id,
    v_usage_date,
    v_beginning_stock,
    p_usage_quantity
  )
  returning id into v_daily_log_id;

  update public.branch_inventory
  set available = available - p_usage_quantity
  where id = p_branch_inventory_id;

  return v_daily_log_id;
end;
$$;

revoke all on function public.branch_admin_list_tafi_stock_items(uuid) from public;
revoke all on function public.branch_admin_list_inventory(uuid) from public;
revoke all on function public.branch_admin_add_inventory_item(uuid, uuid, numeric) from public;
revoke all on function public.branch_admin_add_local_inventory_item(uuid, text, text, text, text, numeric) from public;
revoke all on function public.tafi_admin_list_branch_inventory(uuid) from public;
revoke all on function public.accountant_list_branch_stock_inventory(uuid) from public;
revoke all on function public.branch_admin_list_inventory_daily_log(uuid) from public;
revoke all on function public.branch_admin_list_inventory_usage_dates(uuid) from public;
revoke all on function public.branch_admin_list_inventory_usage_history(uuid, date) from public;
revoke all on function public.branch_admin_list_inventory_monthly_usage(uuid, date) from public;
revoke all on function public.branch_admin_record_inventory_daily_usage(uuid, uuid, numeric) from public;
revoke all on function public.accountant_list_inventory_branches(uuid) from public;
revoke all on function public.accountant_list_branch_inventory_usage_history(uuid, uuid, date) from public;
revoke all on function public.accountant_list_branch_inventory_monthly_usage(uuid, uuid, date) from public;
revoke all on function public.tafi_admin_list_branch_inventory_usage_history(uuid, uuid, date) from public;
revoke all on function public.tafi_admin_list_branch_inventory_monthly_usage(uuid, uuid, date) from public;

grant execute on function public.branch_admin_list_tafi_stock_items(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_inventory(uuid) to anon, authenticated;
grant execute on function public.branch_admin_add_inventory_item(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.branch_admin_add_local_inventory_item(uuid, text, text, text, text, numeric) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_inventory(uuid) to anon, authenticated;
grant execute on function public.accountant_list_branch_stock_inventory(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_daily_log(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_usage_dates(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_usage_history(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_monthly_usage(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_record_inventory_daily_usage(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.accountant_list_inventory_branches(uuid) to anon, authenticated;
grant execute on function public.accountant_list_branch_inventory_usage_history(uuid, uuid, date) to anon, authenticated;
grant execute on function public.accountant_list_branch_inventory_monthly_usage(uuid, uuid, date) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_inventory_usage_history(uuid, uuid, date) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_inventory_monthly_usage(uuid, uuid, date) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: employee_app_cash_advance_requests.sql =====
begin;

-- Run after TAFI Admin, employee-account, and employee-app data-access
-- migrations. This stores employee-submitted CA requests separately from
-- released cash-advance loans and payroll repayments.

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.branch_employee_cash_advance_loan') is null
    or to_regprocedure('public.employee_app_current_employee_id(uuid)') is null then
    raise exception
      'Apply TAFI Admin, employee account, employee app data-access, and cash advance migrations first';
  end if;

  if to_regprocedure('public.tafi_admin_create_cash_advance_loan(uuid,uuid,text,date,numeric)') is null then
    raise exception 'Apply the TAFI Admin cash advance migration first';
  end if;
end;
$$;

create table if not exists public.employee_app_cash_advance_request (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null
    references public.employee(id) on delete restrict,
  payee text not null
    check (char_length(trim(payee)) between 1 and 150),
  advance_date date not null,
  release_date date,
  ca_no text not null
    check (char_length(trim(ca_no)) between 1 and 100),
  department text not null
    check (char_length(trim(department)) between 1 and 100),
  amount numeric(12, 2) not null
    check (amount > 0),
  purpose text not null
    check (char_length(trim(purpose)) between 1 and 2000),
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_app_cash_advance_request_release_date_check
    check (release_date is null or release_date >= advance_date)
);

alter table public.employee_app_cash_advance_request
  add column if not exists updated_at timestamptz not null default now();

alter table public.employee_app_cash_advance_request
  add column if not exists status text not null default 'pending';

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.employee_app_cash_advance_request'::regclass
      and conname = 'employee_app_cash_advance_request_status_check'
  ) then
    alter table public.employee_app_cash_advance_request
      add constraint employee_app_cash_advance_request_status_check
      check (status in ('pending', 'approved', 'cancelled'));
  end if;
end;
$$;

alter table public.employee_app_cash_advance_request
  add column if not exists approved_cash_advance_loan_id uuid
    references public.branch_employee_cash_advance_loan(id);

create unique index if not exists employee_app_cash_advance_request_approved_loan_uidx
  on public.employee_app_cash_advance_request (approved_cash_advance_loan_id)
  where approved_cash_advance_loan_id is not null;

create index if not exists employee_app_cash_advance_request_employee_date_idx
  on public.employee_app_cash_advance_request (employee_id, submitted_at desc);

alter table public.employee_app_cash_advance_request enable row level security;
revoke all on table public.employee_app_cash_advance_request
  from public, anon, authenticated;

create or replace function public.employee_app_submit_cash_advance_request(
  p_session_token uuid,
  p_payee text,
  p_advance_date date,
  p_ca_no text,
  p_department text,
  p_amount numeric,
  p_purpose text,
  p_release_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_request_id uuid;
begin
  v_employee_id := public.employee_app_current_employee_id(p_session_token);

  if nullif(trim(p_payee), '') is null
    or char_length(trim(p_payee)) > 150 then
    raise exception 'Payee must be between 1 and 150 characters';
  end if;

  if p_advance_date is null then
    raise exception 'Date of advance is required';
  end if;

  if nullif(trim(p_ca_no), '') is null
    or char_length(trim(p_ca_no)) > 100 then
    raise exception 'CA No must be between 1 and 100 characters';
  end if;

  if nullif(trim(p_department), '') is null
    or char_length(trim(p_department)) > 100 then
    raise exception 'Department must be between 1 and 100 characters';
  end if;

  if p_amount is null or p_amount <= 0 or p_amount > 9999999999.99 then
    raise exception 'Amount must be greater than zero and within the supported limit';
  end if;

  if nullif(trim(p_purpose), '') is null
    or char_length(trim(p_purpose)) > 2000 then
    raise exception 'Purpose must be between 1 and 2,000 characters';
  end if;

  if p_release_date is not null and p_release_date < p_advance_date then
    raise exception 'Release date cannot be before the date of advance';
  end if;

  insert into public.employee_app_cash_advance_request (
    employee_id,
    payee,
    advance_date,
    release_date,
    ca_no,
    department,
    amount,
    purpose
  )
  values (
    v_employee_id,
    trim(p_payee),
    p_advance_date,
    p_release_date,
    trim(p_ca_no),
    trim(p_department),
    p_amount,
    trim(p_purpose)
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

drop function if exists public.tafi_admin_list_employee_cash_advance_requests(uuid, uuid);

create function public.tafi_admin_list_employee_cash_advance_requests(
  p_session_token uuid,
  p_employee_account_id uuid
)
returns table (
  request_id uuid,
  employee_id uuid,
  payee text,
  advance_date date,
  release_date date,
  ca_no text,
  department text,
  amount numeric,
  purpose text,
  submitted_at timestamptz,
  status text,
  approved_cash_advance_loan_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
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

  if p_employee_account_id is null then
    raise exception 'Select an employee account';
  end if;

  select account.employee_id
  into v_employee_id
  from public.employee_account as account
  where account.id = p_employee_account_id
    and account.employee_id is not null;

  if not found then
    raise exception 'The selected account is not linked to an employee';
  end if;

  return query
  select request.id,
    request.employee_id,
    request.payee,
    request.advance_date,
    request.release_date,
    request.ca_no,
    request.department,
    request.amount,
    request.purpose,
    request.submitted_at,
    request.status,
    request.approved_cash_advance_loan_id
  from public.employee_app_cash_advance_request as request
  where request.employee_id = v_employee_id
  order by request.submitted_at desc, request.id desc;
end;
$$;

drop function if exists public.tafi_admin_update_employee_cash_advance_request(
  uuid, uuid, text, date, text, text, numeric, text, date
);

create or replace function public.tafi_admin_update_employee_cash_advance_request(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_request_id uuid,
  p_payee text,
  p_advance_date date,
  p_ca_no text,
  p_department text,
  p_amount numeric,
  p_purpose text,
  p_release_date date default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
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

  if p_request_id is null then
    raise exception 'Select a cash advance request to update';
  end if;

  select account.employee_id
  into v_employee_id
  from public.employee_account as account
  where account.id = p_employee_account_id
    and account.employee_id is not null;

  if not found then
    raise exception 'The selected account is not linked to an employee';
  end if;

  if nullif(trim(p_payee), '') is null
    or char_length(trim(p_payee)) > 150 then
    raise exception 'Payee must be between 1 and 150 characters';
  end if;

  if p_advance_date is null then
    raise exception 'Date of advance is required';
  end if;

  if nullif(trim(p_ca_no), '') is null
    or char_length(trim(p_ca_no)) > 100 then
    raise exception 'CA No must be between 1 and 100 characters';
  end if;

  if nullif(trim(p_department), '') is null
    or char_length(trim(p_department)) > 100 then
    raise exception 'Department must be between 1 and 100 characters';
  end if;

  if p_amount is null or p_amount <= 0 or p_amount > 9999999999.99 then
    raise exception 'Amount must be greater than zero and within the supported limit';
  end if;

  if nullif(trim(p_purpose), '') is null
    or char_length(trim(p_purpose)) > 2000 then
    raise exception 'Purpose must be between 1 and 2,000 characters';
  end if;

  if p_release_date is not null and p_release_date < p_advance_date then
    raise exception 'Release date cannot be before the date of advance';
  end if;

  update public.employee_app_cash_advance_request as request
  set payee = trim(p_payee),
    advance_date = p_advance_date,
    release_date = p_release_date,
    ca_no = trim(p_ca_no),
    department = trim(p_department),
    amount = p_amount,
    purpose = trim(p_purpose),
    updated_at = now()
  where request.id = p_request_id
    and request.employee_id = v_employee_id
    and request.status = 'pending';

  if not found then
    raise exception 'Cash advance request was not found or is no longer pending';
  end if;

  return true;
end;
$$;

create or replace function public.tafi_admin_resolve_employee_cash_advance_request(
  p_session_token uuid,
  p_employee_account_id uuid,
  p_request_id uuid,
  p_action text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_branch_id uuid;
  v_employee_code text;
  v_advance_date date;
  v_amount numeric;
  v_status text;
  v_loan_id uuid;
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

  if p_action is null or p_action not in ('approve', 'cancel') then
    raise exception 'Action must be approve or cancel';
  end if;

  select account.employee_id
  into v_employee_id
  from public.employee_account as account
  where account.id = p_employee_account_id
    and account.employee_id is not null;

  if not found then
    raise exception 'The selected account is not linked to an employee';
  end if;

  select request.status,
    employee.branch_id,
    employee.employee_code,
    request.advance_date,
    request.amount
  into v_status,
    v_branch_id,
    v_employee_code,
    v_advance_date,
    v_amount
  from public.employee_app_cash_advance_request as request
  join public.employee as employee
    on employee.id = request.employee_id
  where request.id = p_request_id
    and request.employee_id = v_employee_id
  for update of request;

  if not found then
    raise exception 'Cash advance request was not found for the selected employee';
  end if;

  if v_status <> 'pending' then
    raise exception 'Only pending cash advance requests can be approved or canceled';
  end if;

  if p_action = 'approve' then
    v_loan_id := public.tafi_admin_create_cash_advance_loan(
      p_session_token,
      v_branch_id,
      v_employee_code,
      v_advance_date,
      v_amount
    );

    update public.employee_app_cash_advance_request as request
    set status = 'approved',
      approved_cash_advance_loan_id = v_loan_id,
      updated_at = now()
    where request.id = p_request_id
      and request.employee_id = v_employee_id
      and request.status = 'pending';

    if not found then
      raise exception 'Cash advance request is no longer pending';
    end if;

    return v_loan_id;
  end if;

  update public.employee_app_cash_advance_request as request
  set status = 'cancelled',
    updated_at = now()
  where request.id = p_request_id
    and request.employee_id = v_employee_id
    and request.status = 'pending';

  if not found then
    raise exception 'Cash advance request is no longer pending';
  end if;

  return null;
end;
$$;

revoke all on function public.employee_app_submit_cash_advance_request(
  uuid, text, date, text, text, numeric, text, date
) from public, anon, authenticated;
revoke all on function public.tafi_admin_list_employee_cash_advance_requests(
  uuid, uuid
) from public, anon, authenticated;
revoke all on function public.tafi_admin_update_employee_cash_advance_request(
  uuid, uuid, uuid, text, date, text, text, numeric, text, date
) from public, anon, authenticated;
revoke all on function public.tafi_admin_resolve_employee_cash_advance_request(
  uuid, uuid, uuid, text
) from public, anon, authenticated;

grant execute on function public.employee_app_submit_cash_advance_request(
  uuid, text, date, text, text, numeric, text, date
) to anon, authenticated;
grant execute on function public.tafi_admin_update_employee_cash_advance_request(
  uuid, uuid, uuid, text, date, text, text, numeric, text, date
) to anon, authenticated;
grant execute on function public.tafi_admin_resolve_employee_cash_advance_request(
  uuid, uuid, uuid, text
) to anon, authenticated;
grant execute on function public.tafi_admin_list_employee_cash_advance_requests(
  uuid, uuid
) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: employee_app_government_ids.sql =====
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
