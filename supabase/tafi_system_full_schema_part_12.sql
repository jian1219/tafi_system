-- TAFI SYSTEM SUPABASE SCHEMA - PART 12 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: tafi_admin_inventory.sql =====
begin;

-- Run after accountant_management.sql and tafi_admin_management.sql.
do $$
begin
  if to_regclass('public.inventory_information') is not null then
    if to_regclass('public.accountant_inventory_information') is not null
      or to_regclass('public.tafi_inventory_information') is not null
      or to_regclass('public.tafi_invintory_information') is not null then
      raise exception 'Multiple inventory tables exist. Resolve or merge their records before renaming.';
    end if;
  elsif to_regclass('public.accountant_inventory_information') is not null then
    if to_regclass('public.tafi_inventory_information') is not null
      or to_regclass('public.tafi_invintory_information') is not null then
      raise exception 'Multiple inventory tables exist. Resolve or merge their records before renaming.';
    end if;
    alter table public.accountant_inventory_information
      rename to inventory_information;
  elsif to_regclass('public.tafi_inventory_information') is not null then
    if to_regclass('public.tafi_invintory_information') is not null then
      raise exception 'Multiple inventory tables exist. Resolve or merge their records before renaming.';
    end if;
    alter table public.tafi_inventory_information
      rename to inventory_information;
  elsif to_regclass('public.tafi_invintory_information') is not null then
    alter table public.tafi_invintory_information
      rename to inventory_information;
  else
    raise exception 'Inventory table not found. Run accountant_management.sql first.';
  end if;
end;
$$;

alter table public.inventory_information
  alter column created_by_accountant_id drop not null,
  add column if not exists created_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict;

alter table public.inventory_information enable row level security;
revoke all on table public.inventory_information from public, anon, authenticated;

do $$
begin
  if exists (
    select 1
    from pg_constraint
    where conname = 'accountant_inventory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) and not exists (
    select 1
    from pg_constraint
    where conname = 'inventory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) then
    alter table public.inventory_information
      rename constraint accountant_inventory_information_one_creator
      to inventory_information_one_creator;
  elsif exists (
    select 1
    from pg_constraint
    where conname = 'tafi_inventory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) and not exists (
    select 1
    from pg_constraint
    where conname = 'inventory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) then
    alter table public.inventory_information
      rename constraint tafi_inventory_information_one_creator
      to inventory_information_one_creator;
  elsif exists (
    select 1
    from pg_constraint
    where conname = 'tafi_invintory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) and not exists (
    select 1
    from pg_constraint
    where conname = 'inventory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) then
    alter table public.inventory_information
      rename constraint tafi_invintory_information_one_creator
      to inventory_information_one_creator;
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'inventory_information_one_creator'
      and conrelid = 'public.inventory_information'::regclass
  ) then
    alter table public.inventory_information
      add constraint inventory_information_one_creator
      check (
        (created_by_accountant_id is not null)
        <> (created_by_tafi_admin_id is not null)
      );
  end if;
end;
$$;

create or replace function public.tafi_admin_list_inventory_information(
  p_session_token uuid
)
returns table (
  inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  supplier text,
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
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select inventory.id,
         inventory.stock_no,
         inventory.category,
         inventory.item_description,
         inventory.unit_of_measure,
         inventory.supplier,
         inventory.created_at
  from public.inventory_information as inventory
  order by inventory.stock_no, inventory.created_at desc;
end;
$$;

create or replace function public.tafi_admin_create_inventory_information(
  p_session_token uuid,
  p_stock_no text,
  p_category text,
  p_item_description text,
  p_unit_of_measure text,
  p_supplier text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_inventory_id uuid;
begin
  select admin_session.tafi_admin_id
  into v_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(trim(p_stock_no), '') is null
    or nullif(trim(p_category), '') is null
    or nullif(trim(p_item_description), '') is null
    or nullif(trim(p_unit_of_measure), '') is null
    or nullif(trim(p_supplier), '') is null then
    raise exception 'Stock number, category, item description, unit of measure, and supplier are required';
  end if;

  insert into public.inventory_information (
    stock_no,
    category,
    item_description,
    unit_of_measure,
    supplier,
    created_by_accountant_id,
    created_by_tafi_admin_id
  )
  values (
    trim(p_stock_no),
    trim(p_category),
    trim(p_item_description),
    trim(p_unit_of_measure),
    trim(p_supplier),
    null,
    v_admin_id
  )
  returning id into v_inventory_id;

  return v_inventory_id;
end;
$$;

create or replace function public.accountant_list_inventory_information(
  p_session_token uuid
)
returns table (
  inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  supplier text,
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
  select inventory.id,
         inventory.stock_no,
         inventory.category,
         inventory.item_description,
         inventory.unit_of_measure,
         inventory.supplier,
         inventory.created_at
  from public.inventory_information as inventory
  order by inventory.stock_no, inventory.created_at desc;
end;
$$;

create or replace function public.accountant_create_inventory_information(
  p_session_token uuid,
  p_stock_no text,
  p_category text,
  p_item_description text,
  p_unit_of_measure text,
  p_supplier text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  accountant_id uuid;
  inventory_id uuid;
begin
  select accountant_session.accountant_id
  into accountant_id
  from public.accountant_session as accountant_session
  where accountant_session.session_token = p_session_token
    and accountant_session.expires_at > now();

  if not found then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(trim(p_stock_no), '') is null
    or nullif(trim(p_category), '') is null
    or nullif(trim(p_item_description), '') is null
    or nullif(trim(p_unit_of_measure), '') is null
    or nullif(trim(p_supplier), '') is null then
    raise exception 'Stock number, category, item description, unit of measure, and supplier are required';
  end if;

  insert into public.inventory_information (
    stock_no,
    category,
    item_description,
    unit_of_measure,
    supplier,
    created_by_accountant_id
  )
  values (
    trim(p_stock_no),
    trim(p_category),
    trim(p_item_description),
    trim(p_unit_of_measure),
    trim(p_supplier),
    accountant_id
  )
  returning id into inventory_id;

  return inventory_id;
end;
$$;

revoke all on function public.tafi_admin_list_inventory_information(uuid) from public;
revoke all on function public.tafi_admin_create_inventory_information(uuid, text, text, text, text, text) from public;
revoke all on function public.accountant_list_inventory_information(uuid) from public;
revoke all on function public.accountant_create_inventory_information(uuid, text, text, text, text, text) from public;

grant execute on function public.tafi_admin_list_inventory_information(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_create_inventory_information(uuid, text, text, text, text, text) to anon, authenticated;
grant execute on function public.accountant_list_inventory_information(uuid) to anon, authenticated;
grant execute on function public.accountant_create_inventory_information(uuid, text, text, text, text, text) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_admin_sales.sql =====
-- Run after branch_management.sql, cash_receipts_journal.sql, cash_receipts_targets.sql,
-- deposit.sql, branch_transactions.sql, sales_discounts.sql, daily_summary_crj.sql,
-- tafi_admin_management.sql, and accountant_management.sql.
begin;

create or replace function public.tafi_admin_assert_sales_branch(
  p_session_token uuid,
  p_branch_id uuid
)
returns void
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
  ) and not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin or Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
end;
$$;

create or replace function public.tafi_admin_assert_sales_admin_branch(
  p_session_token uuid,
  p_branch_id uuid
)
returns void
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
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
end;
$$;

create or replace function public.tafi_admin_create_branch_cash_receipts_journal_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_date date := (now() at time zone 'Asia/Manila')::date;
  v_month_start date;
  v_next_si_no numeric;
  v_si_no text;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);

  if p_total_sales is null or p_total_sales < 0 or p_total_sales <> round(p_total_sales, 2)
    or p_consigment_sales is null or p_consigment_sales < 0
      or p_consigment_sales <> round(p_consigment_sales, 2)
    or p_discount is null or p_discount < 0 or p_discount <> round(p_discount, 2)
    or p_returns is null or p_returns < 0 or p_returns <> round(p_returns, 2)
    or p_food_panda is null or p_food_panda < 0 or p_food_panda <> round(p_food_panda, 2)
    or p_gcash is null or p_gcash < 0 or p_gcash <> round(p_gcash, 2)
    or p_creditable_withholding_tax is null or p_creditable_withholding_tax < 0
      or p_creditable_withholding_tax <> round(p_creditable_withholding_tax, 2)
    or p_cash_float is null or p_cash_float < 0 or p_cash_float <> round(p_cash_float, 2)
    or p_expense is null or p_expense < 0 or p_expense <> round(p_expense, 2)
    or p_cash_count is null or p_cash_count < 0 or p_cash_count <> round(p_cash_count, 2) then
    raise exception 'Enter valid amounts of zero or greater with up to two decimal places';
  end if;

  v_month_start := date_trunc('month', v_date)::date;
  perform pg_advisory_xact_lock(
    hashtext(p_branch_id::text),
    date_part('year', v_date)::integer * 100 + date_part('month', v_date)::integer
  );

  select coalesce(max(entry.si_no::numeric), 0) + 1
  into v_next_si_no
  from public.cash_receipts_journal as entry
  where entry.branch_id = p_branch_id
    and entry."date" >= v_month_start
    and entry."date" < (v_month_start + interval '1 month')::date
    and entry.si_no ~ '^[0-9]+$';

  v_si_no := v_next_si_no::text;

  insert into public.cash_receipts_journal (
    branch_id,
    si_no,
    "date",
    total_sales,
    consigment_sales,
    discount,
    returns,
    food_panda,
    gcash,
    creditable_withholding_tax,
    cash_float,
    expense,
    cash_count
  )
  values (
    p_branch_id,
    v_si_no,
    v_date,
    p_total_sales,
    p_consigment_sales,
    p_discount,
    p_returns,
    p_food_panda,
    p_gcash,
    p_creditable_withholding_tax,
    p_cash_float,
    p_expense,
    p_cash_count
  )
  returning si_no into v_si_no;

  return v_si_no;
end;
$$;

create or replace function public.tafi_admin_update_branch_cash_receipts_journal_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_si_no text;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);

  if p_entry_id is null then
    raise exception 'Select a Cash Receipts Journal entry to update';
  end if;

  if p_total_sales is null or p_total_sales < 0 or p_total_sales <> round(p_total_sales, 2)
    or p_consigment_sales is null or p_consigment_sales < 0
      or p_consigment_sales <> round(p_consigment_sales, 2)
    or p_discount is null or p_discount < 0 or p_discount <> round(p_discount, 2)
    or p_returns is null or p_returns < 0 or p_returns <> round(p_returns, 2)
    or p_food_panda is null or p_food_panda < 0 or p_food_panda <> round(p_food_panda, 2)
    or p_gcash is null or p_gcash < 0 or p_gcash <> round(p_gcash, 2)
    or p_creditable_withholding_tax is null or p_creditable_withholding_tax < 0
      or p_creditable_withholding_tax <> round(p_creditable_withholding_tax, 2)
    or p_cash_float is null or p_cash_float < 0 or p_cash_float <> round(p_cash_float, 2)
    or p_expense is null or p_expense < 0 or p_expense <> round(p_expense, 2)
    or p_cash_count is null or p_cash_count < 0 or p_cash_count <> round(p_cash_count, 2) then
    raise exception 'Enter valid amounts of zero or greater with up to two decimal places';
  end if;

  update public.cash_receipts_journal as entry
  set total_sales = p_total_sales,
    consigment_sales = p_consigment_sales,
    discount = p_discount,
    returns = p_returns,
    food_panda = p_food_panda,
    gcash = p_gcash,
    creditable_withholding_tax = p_creditable_withholding_tax,
    cash_float = p_cash_float,
    expense = p_expense,
    cash_count = p_cash_count
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in the selected branch';
  end if;

  return v_si_no;
end;
$$;

create or replace function public.tafi_admin_list_branch_cash_receipts_journal_entries(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.cash_receipts_journal
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Receipts Journal page range';
  end if;

  return query
  select entry.*
  from public.cash_receipts_journal as entry
  where entry.branch_id = p_branch_id
  order by entry."date" desc, entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

drop function if exists public.tafi_admin_create_branch_sales_target(uuid, uuid, date, numeric);
drop function if exists public.tafi_admin_update_branch_sales_target(uuid, uuid, uuid, date, numeric);

create or replace function public.tafi_admin_set_branch_sales_target(
  p_session_token uuid,
  p_branch_id uuid,
  p_date date,
  p_target_sales numeric
)
returns setof public.targets
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);
  if p_date is null or p_target_sales is null or p_target_sales < 0
    or p_target_sales <> round(p_target_sales, 2) then
    raise exception 'Enter a target date and target sales of zero or greater with up to two decimal places';
  end if;

  insert into public.targets (branch_id, "date", target_sales)
  values (p_branch_id, p_date, p_target_sales)
  on conflict (branch_id, "date")
  do update set target_sales = excluded.target_sales;

  update public.targets as saved_target
  set target_sales = p_target_sales
  where saved_target.branch_id = p_branch_id
    and saved_target."date" > p_date;

  return query
  select saved_target.*
  from public.targets as saved_target
  where saved_target.branch_id = p_branch_id
    and saved_target."date" = p_date;
end;
$$;

create or replace function public.tafi_admin_list_branch_sales_targets(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.targets
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid sales target page range';
  end if;

  return query
  select saved_target.*
  from public.targets as saved_target
  where saved_target.branch_id = p_branch_id
  order by saved_target."date" desc, saved_target.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_create_branch_sales_discount(
  p_session_token uuid,
  p_branch_id uuid,
  p_date date,
  p_type text,
  p_name text,
  p_sales_invoice text,
  p_billing text,
  p_consigment text,
  p_gross numeric,
  p_customer_count_per_order integer,
  p_no_person_granted_discount integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_discount_id uuid;
  v_customer_count_per_order integer;
  v_no_person_granted_discount integer;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);

  if p_date is null or p_type is null
    or p_type not in ('Senior Citizen', 'PWD', 'Eagle''s', 'Pag-ibig', 'Loyalty Card') then
    raise exception 'Select a valid date and discount type';
  end if;
  if p_gross is null or p_gross < 0 or p_gross <> round(p_gross, 2) then
    raise exception 'Enter a gross amount of zero or greater with up to two decimal places';
  end if;
  if p_type in ('Eagle''s', 'Pag-ibig', 'Loyalty Card') then
    v_customer_count_per_order := null;
    v_no_person_granted_discount := null;
  else
    if p_customer_count_per_order is null or p_customer_count_per_order < 1
      or p_no_person_granted_discount is null or p_no_person_granted_discount < 0
      or p_no_person_granted_discount > p_customer_count_per_order then
      raise exception 'Enter a customer count greater than zero and a discounted-person count from zero up to the customer count';
    end if;
    v_customer_count_per_order := p_customer_count_per_order;
    v_no_person_granted_discount := p_no_person_granted_discount;
  end if;

  insert into public.sales_discounts (
    branch_id,
    "date",
    "type",
    name,
    sales_invoice,
    billing,
    consigment,
    gross,
    customer_count_per_order,
    no_person_granted_discount
  )
  values (
    p_branch_id,
    p_date,
    p_type,
    nullif(btrim(p_name), ''),
    nullif(btrim(p_sales_invoice), ''),
    nullif(btrim(p_billing), ''),
    nullif(btrim(p_consigment), ''),
    p_gross,
    v_customer_count_per_order,
    v_no_person_granted_discount
  )
  returning id into v_discount_id;

  return v_discount_id;
end;
$$;

create or replace function public.tafi_admin_list_branch_sales_discounts(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.sales_discounts
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid sales discount page range';
  end if;

  return query
  select discount.*
  from public.sales_discounts as discount
  where discount.branch_id = p_branch_id
  order by discount."date" desc, discount.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_list_branch_daily_summary_crj(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.daily_summary_crj
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Receipts Journal summary page range';
  end if;

  return query
  select summary.*
  from public.daily_summary_crj as summary
  where summary.branch_id = p_branch_id
  order by summary."date" desc, summary.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_create_branch_deposit(
  p_session_token uuid,
  p_branch_id uuid,
  p_date_deposit date,
  p_deposit_am numeric,
  p_deposit_pm numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deposit_id uuid;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);
  if p_date_deposit is null
    or p_deposit_am is null or p_deposit_am < 0 or p_deposit_am <> round(p_deposit_am, 2)
    or p_deposit_pm is null or p_deposit_pm < 0 or p_deposit_pm <> round(p_deposit_pm, 2) then
    raise exception 'Enter a deposit date and valid AM and PM amounts with up to two decimal places';
  end if;
  if not exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = p_branch_id
      and entry."date" = p_date_deposit
  ) then
    raise exception 'No Cash Receipts Journal entry exists for this branch and date';
  end if;

  insert into public.deposit (branch_id, date_deposit, deposit_am, deposit_pm)
  values (p_branch_id, p_date_deposit, p_deposit_am, p_deposit_pm)
  returning id into v_deposit_id;
  return v_deposit_id;
end;
$$;

create or replace function public.tafi_admin_update_branch_deposit(
  p_session_token uuid,
  p_branch_id uuid,
  p_deposit_id uuid,
  p_date_deposit date,
  p_deposit_am numeric,
  p_deposit_pm numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deposit_id uuid;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);
  if p_deposit_id is null or p_date_deposit is null
    or p_deposit_am is null or p_deposit_am < 0 or p_deposit_am <> round(p_deposit_am, 2)
    or p_deposit_pm is null or p_deposit_pm < 0 or p_deposit_pm <> round(p_deposit_pm, 2) then
    raise exception 'Select a deposit and enter a date and valid AM and PM amounts with up to two decimal places';
  end if;
  if not exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = p_branch_id
      and entry."date" = p_date_deposit
  ) then
    raise exception 'No Cash Receipts Journal entry exists for this branch and date';
  end if;

  update public.deposit as saved_deposit
  set date_deposit = p_date_deposit,
    deposit_am = p_deposit_am,
    deposit_pm = p_deposit_pm
  where saved_deposit.id = p_deposit_id
    and saved_deposit.branch_id = p_branch_id
  returning saved_deposit.id into v_deposit_id;

  if not found then
    raise exception 'Deposit was not found in the selected branch';
  end if;
  return v_deposit_id;
end;
$$;

create or replace function public.tafi_admin_list_branch_deposits(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.deposit
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid deposit page range';
  end if;

  return query
  select saved_deposit.*
  from public.deposit as saved_deposit
  where saved_deposit.branch_id = p_branch_id
  order by saved_deposit.date_deposit desc, saved_deposit.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_create_branch_gcash_transaction(
  p_session_token uuid,
  p_branch_id uuid,
  p_date date,
  p_gcash_time text,
  p_reference_no text,
  p_sales_invoice text,
  p_amount numeric,
  p_reference text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_transaction_id uuid;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);
  if p_date is null or p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a transaction date and an amount of zero or greater with up to two decimal places';
  end if;

  insert into public.gcash_transaction (
    branch_id, "date", gcash_time, reference_no, sales_invoice, amount, reference
  )
  values (
    p_branch_id, p_date, p_gcash_time, p_reference_no, p_sales_invoice, p_amount, p_reference
  )
  returning id into v_transaction_id;
  return v_transaction_id;
end;
$$;

create or replace function public.tafi_admin_list_branch_gcash_transactions(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.gcash_transaction
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid GCash transaction page range';
  end if;

  return query
  select transaction_entry.*
  from public.gcash_transaction as transaction_entry
  where transaction_entry.branch_id = p_branch_id
  order by transaction_entry."date" desc, transaction_entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_create_branch_food_panda_transaction(
  p_session_token uuid,
  p_branch_id uuid,
  p_date date,
  p_food_panda text,
  p_reference_no text,
  p_sales_invoice_order_slip_no text,
  p_invoice text,
  p_amount numeric,
  p_reference text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_transaction_id uuid;
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);
  if p_date is null or p_amount is null or p_amount < 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a transaction date and an amount of zero or greater with up to two decimal places';
  end if;

  insert into public.food_panda_transaction (
    branch_id, "date", food_panda, reference_no, sales_invoice_order_slip_no, invoice, amount, reference
  )
  values (
    p_branch_id,
    p_date,
    p_food_panda,
    p_reference_no,
    p_sales_invoice_order_slip_no,
    p_invoice,
    p_amount,
    p_reference
  )
  returning id into v_transaction_id;
  return v_transaction_id;
end;
$$;

create or replace function public.tafi_admin_list_branch_food_panda_transactions(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.food_panda_transaction
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Food Panda transaction page range';
  end if;

  return query
  select transaction_entry.*
  from public.food_panda_transaction as transaction_entry
  where transaction_entry.branch_id = p_branch_id
  order by transaction_entry."date" desc, transaction_entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.tafi_admin_assert_sales_branch(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_assert_sales_admin_branch(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_branch_cash_receipts_journal_entry(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) from public, anon, authenticated;
revoke all on function public.tafi_admin_update_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_cash_receipts_journal_entries(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_sales_targets(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_branch_sales_discount(
  uuid, uuid, date, text, text, text, text, text, numeric, integer, integer
) from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_sales_discounts(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_daily_summary_crj(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_set_branch_sales_target(uuid, uuid, date, numeric)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_branch_deposit(uuid, uuid, date, numeric, numeric)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_branch_deposit(uuid, uuid, uuid, date, numeric, numeric)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_deposits(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_branch_gcash_transaction(
  uuid, uuid, date, text, text, text, numeric, text
) from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_gcash_transactions(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_create_branch_food_panda_transaction(
  uuid, uuid, date, text, text, text, text, numeric, text
) from public, anon, authenticated;
revoke all on function public.tafi_admin_list_branch_food_panda_transactions(uuid, uuid, integer, integer)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_create_branch_cash_receipts_journal_entry(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) to anon, authenticated;
grant execute on function public.tafi_admin_update_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_cash_receipts_journal_entries(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_sales_targets(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_branch_sales_discount(
  uuid, uuid, date, text, text, text, text, text, numeric, integer, integer
) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_sales_discounts(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_daily_summary_crj(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_branch_sales_target(uuid, uuid, date, numeric)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_branch_deposit(uuid, uuid, date, numeric, numeric)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_branch_deposit(uuid, uuid, uuid, date, numeric, numeric)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_deposits(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_branch_gcash_transaction(
  uuid, uuid, date, text, text, text, numeric, text
) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_gcash_transactions(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_create_branch_food_panda_transaction(
  uuid, uuid, date, text, text, text, text, numeric, text
) to anon, authenticated;
grant execute on function public.tafi_admin_list_branch_food_panda_transactions(uuid, uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_cdj.sql =====
-- Run after accountant_management.sql.
begin;

create table if not exists public.tafi_cdj (
  id uuid primary key default gen_random_uuid(),
  "date" date not null default ((now() at time zone 'Asia/Manila')::date),
  ref_no text not null default '',
  disbursement_voucher_no text not null default '',
  description text not null,
  account_titles text not null,
  payee_supplier text not null,
  tin text not null default '',
  cash numeric(14, 2) not null default 0 check (cash >= 0),
  bank_transfer numeric(14, 2) not null default 0 check (bank_transfer >= 0),
  gcash numeric(14, 2) not null default 0 check (gcash >= 0),
  cwt numeric(14, 2) not null default 0 check (cwt >= 0),
  total numeric(14, 2) generated always as (cash + bank_transfer + gcash + cwt) stored,
  created_at timestamptz not null default now()
);

create index if not exists tafi_cdj_date_idx
  on public.tafi_cdj ("date" desc, created_at desc);

alter table public.tafi_cdj enable row level security;
revoke all on table public.tafi_cdj from public, anon, authenticated;

create or replace function public.accountant_create_tafi_cdj_entry(
  p_session_token uuid,
  p_ref_no text,
  p_disbursement_voucher_no text,
  p_description text,
  p_account_titles text,
  p_payee_supplier text,
  p_tin text,
  p_cash numeric,
  p_bank_transfer numeric,
  p_gcash numeric,
  p_cwt numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry_id uuid;
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(btrim(p_description), '') is null
    or nullif(btrim(p_payee_supplier), '') is null then
    raise exception 'Description and Payee / Supplier are required';
  end if;

  if p_account_titles is null or btrim(p_account_titles) not in (
    'Accounts Receivable',
    'Advances to Employees',
    'Accounts Payable',
    'Accrued Expenses',
    'Lease Liability',
    'Franchise Payable',
    'VAT/WHHT PAYABLE',
    'Inventory - Tuna',
    'Inventory - Produce',
    'Inventory - Dry Goods',
    'Inventory - Dairy and Chilled Items',
    'Inventory - Packaging Materials',
    'Inventory - Beverages',
    'Inventory - Kitchen Supplies',
    'Inventory - Dining Supplies',
    'Admin Supplies',
    'Counter Supplies',
    'Cleaning Supplies',
    'Kitchen Equipment',
    'Dining Equipment',
    'Office Equipment',
    'Kitchen Furnitures & Fixtures',
    'Office Furnitures & Fixtures',
    'Wages - Service Crews',
    'Franchise Royalty Fees',
    'Advertising Expense',
    'Salaries Expense',
    'Employee Benefit Expense',
    'Travel and Accommodation Expense',
    'Performance Bonus Expense',
    'Human Resource Expense',
    'Professional Fees',
    'SSS Expense',
    'PhilHealth Expense',
    'Pag-Ibig Expense',
    'Rent Expense',
    'Insurance Expense',
    'Utilities Expense',
    'Communication Expenses',
    'Parking Attendant Fee',
    'Garbage Fee',
    'Transportation Expense',
    'Repairs and Maintenance',
    'Bank Charges',
    'Miscellaneous Expenses',
    'Taxes and Licenses',
    'Interest Expense',
    'Income Tax Expense'
  ) then
    raise exception 'Select a valid account title';
  end if;

  if v_cash < 0 or v_bank_transfer < 0 or v_gcash < 0 or v_cwt < 0
    or v_cash::text in ('NaN', 'Infinity', '-Infinity')
    or v_bank_transfer::text in ('NaN', 'Infinity', '-Infinity')
    or v_gcash::text in ('NaN', 'Infinity', '-Infinity')
    or v_cwt::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'Amounts must be finite values of zero or greater';
  end if;

  if v_cash <> round(v_cash, 2)
    or v_bank_transfer <> round(v_bank_transfer, 2)
    or v_gcash <> round(v_gcash, 2)
    or v_cwt <> round(v_cwt, 2) then
    raise exception 'Amounts can have up to two decimal places';
  end if;

  if v_cash + v_bank_transfer + v_gcash + v_cwt <= 0 then
    raise exception 'Enter an amount greater than zero';
  end if;

  insert into public.tafi_cdj (
    ref_no,
    disbursement_voucher_no,
    description,
    account_titles,
    payee_supplier,
    tin,
    cash,
    bank_transfer,
    gcash,
    cwt
  )
  values (
    coalesce(btrim(p_ref_no), ''),
    coalesce(btrim(p_disbursement_voucher_no), ''),
    btrim(p_description),
    btrim(p_account_titles),
    btrim(p_payee_supplier),
    coalesce(btrim(p_tin), ''),
    v_cash,
    v_bank_transfer,
    v_gcash,
    v_cwt
  )
  returning id into v_entry_id;

  return v_entry_id;
end;
$$;

create or replace function public.accountant_list_tafi_cdj_entries(
  p_session_token uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
  "date" date,
  ref_no text,
  disbursement_voucher_no text,
  description text,
  account_titles text,
  payee_supplier text,
  tin text,
  cash numeric,
  bank_transfer numeric,
  gcash numeric,
  cwt numeric,
  total numeric,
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

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid TAFI Cash Disbursement Journal page range';
  end if;

  return query
  select entry.id,
         entry."date",
         entry.ref_no,
         entry.disbursement_voucher_no,
         entry.description,
         entry.account_titles,
         entry.payee_supplier,
         entry.tin,
         entry.cash,
         entry.bank_transfer,
         entry.gcash,
         entry.cwt,
         entry.total,
         entry.created_at
  from public.tafi_cdj as entry
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.accountant_update_tafi_cdj_entry(
  p_session_token uuid,
  p_entry_id uuid,
  p_date date,
  p_ref_no text,
  p_disbursement_voucher_no text,
  p_description text,
  p_account_titles text,
  p_payee_supplier text,
  p_tin text,
  p_cash numeric,
  p_bank_transfer numeric,
  p_gcash numeric,
  p_cwt numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_entry_id is null or p_date is null then
    raise exception 'Select a TAFI Cash Disbursement Journal entry and date';
  end if;
  if nullif(btrim(coalesce(p_description, '')), '') is null
    or nullif(btrim(coalesce(p_payee_supplier, '')), '') is null then
    raise exception 'Description and Payee / Supplier are required';
  end if;

  if p_account_titles is null or btrim(p_account_titles) not in (
    'Accounts Receivable',
    'Advances to Employees',
    'Accounts Payable',
    'Accrued Expenses',
    'Lease Liability',
    'Franchise Payable',
    'VAT/WHHT PAYABLE',
    'Inventory - Tuna',
    'Inventory - Produce',
    'Inventory - Dry Goods',
    'Inventory - Dairy and Chilled Items',
    'Inventory - Packaging Materials',
    'Inventory - Beverages',
    'Inventory - Kitchen Supplies',
    'Inventory - Dining Supplies',
    'Admin Supplies',
    'Counter Supplies',
    'Cleaning Supplies',
    'Kitchen Equipment',
    'Dining Equipment',
    'Office Equipment',
    'Kitchen Furnitures & Fixtures',
    'Office Furnitures & Fixtures',
    'Wages - Service Crews',
    'Franchise Royalty Fees',
    'Advertising Expense',
    'Salaries Expense',
    'Employee Benefit Expense',
    'Travel and Accommodation Expense',
    'Performance Bonus Expense',
    'Human Resource Expense',
    'Professional Fees',
    'SSS Expense',
    'PhilHealth Expense',
    'Pag-Ibig Expense',
    'Rent Expense',
    'Insurance Expense',
    'Utilities Expense',
    'Communication Expenses',
    'Parking Attendant Fee',
    'Garbage Fee',
    'Transportation Expense',
    'Repairs and Maintenance',
    'Bank Charges',
    'Miscellaneous Expenses',
    'Taxes and Licenses',
    'Interest Expense',
    'Income Tax Expense'
  ) then
    raise exception 'Select a valid account title';
  end if;

  if v_cash < 0 or v_bank_transfer < 0 or v_gcash < 0 or v_cwt < 0
    or v_cash::text in ('NaN', 'Infinity', '-Infinity')
    or v_bank_transfer::text in ('NaN', 'Infinity', '-Infinity')
    or v_gcash::text in ('NaN', 'Infinity', '-Infinity')
    or v_cwt::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'Amounts must be finite values of zero or greater';
  end if;
  if v_cash <> round(v_cash, 2)
    or v_bank_transfer <> round(v_bank_transfer, 2)
    or v_gcash <> round(v_gcash, 2)
    or v_cwt <> round(v_cwt, 2) then
    raise exception 'Amounts can have up to two decimal places';
  end if;
  if v_cash + v_bank_transfer + v_gcash + v_cwt <= 0 then
    raise exception 'Enter an amount greater than zero';
  end if;

  update public.tafi_cdj as entry
  set "date" = p_date,
      ref_no = coalesce(btrim(p_ref_no), ''),
      disbursement_voucher_no = coalesce(btrim(p_disbursement_voucher_no), ''),
      description = btrim(p_description),
      account_titles = btrim(p_account_titles),
      payee_supplier = btrim(p_payee_supplier),
      tin = coalesce(btrim(p_tin), ''),
      cash = v_cash,
      bank_transfer = v_bank_transfer,
      gcash = v_gcash,
      cwt = v_cwt
  where entry.id = p_entry_id;

  if not found then
    raise exception 'TAFI Cash Disbursement Journal entry was not found';
  end if;

  return p_entry_id;
end;
$$;

create or replace function public.accountant_delete_tafi_cdj_entry(
  p_session_token uuid,
  p_entry_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry_id uuid;
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;
  if p_entry_id is null then
    raise exception 'Select a TAFI Cash Disbursement Journal entry to delete';
  end if;

  delete from public.tafi_cdj as entry
  where entry.id = p_entry_id
  returning entry.id into v_entry_id;

  if not found then
    raise exception 'TAFI Cash Disbursement Journal entry was not found';
  end if;

  return v_entry_id;
end;
$$;

revoke all on function public.accountant_create_tafi_cdj_entry(
  uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public;
grant execute on function public.accountant_create_tafi_cdj_entry(
  uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.accountant_list_tafi_cdj_entries(uuid, integer, integer)
  from public;
grant execute on function public.accountant_list_tafi_cdj_entries(uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.accountant_update_tafi_cdj_entry(
  uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public;
grant execute on function public.accountant_update_tafi_cdj_entry(
  uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.accountant_delete_tafi_cdj_entry(uuid, uuid)
  from public;
grant execute on function public.accountant_delete_tafi_cdj_entry(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: tafi_employee_document_20mb.sql =====
begin;

-- Run after tafi_employee_documents.sql.
alter table public.tafi_employee_document_record
  drop constraint if exists tafi_employee_document_record_file_data_check;

alter table public.tafi_employee_document_record
  add constraint tafi_employee_document_record_file_data_check
  check (octet_length(file_data) between 1 and 20971520);

create or replace function public.tafi_admin_upload_employee_document(
  p_session_token uuid,
  p_employee_id uuid,
  p_document_type text,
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
  v_tafi_admin_id uuid;
  v_file_data bytea;
  v_document_id uuid;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_employee_id is null or not exists (
    select 1 from public.employee as employee where employee.id = p_employee_id
  ) then
    raise exception 'Employee was not found';
  end if;

  if p_document_type is null or p_document_type not in (
    'incident_report',
    'investigation_report',
    'employee_contract',
    'employee_evaluation'
  ) then
    raise exception 'Select a valid employee document category';
  end if;

  if nullif(trim(p_file_name), '') is null or length(trim(p_file_name)) > 255 then
    raise exception 'File name must be between 1 and 255 characters';
  end if;

  if p_content_type is null or p_content_type not in (
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'image/jpeg',
    'image/png',
    'image/webp'
  ) then
    raise exception 'Upload a PDF, Word document, JPEG, PNG, or WebP image';
  end if;

  if p_file_base64 is null
    or length(p_file_base64) = 0
    or length(p_file_base64) > 27962028 then
    raise exception 'Employee documents must be no larger than 20 MB';
  end if;

  v_file_data := decode(p_file_base64, 'base64');
  if octet_length(v_file_data) = 0 or octet_length(v_file_data) > 20971520 then
    raise exception 'Employee documents must be no larger than 20 MB';
  end if;

  insert into public.tafi_employee_document_record (
    employee_id,
    document_type,
    file_name,
    content_type,
    file_data,
    uploaded_by_tafi_admin_id
  )
  values (
    p_employee_id,
    p_document_type,
    trim(p_file_name),
    p_content_type,
    v_file_data,
    v_tafi_admin_id
  )
  returning id into v_document_id;

  return v_document_id;
end;
$$;

revoke all on function public.tafi_admin_upload_employee_document(uuid, uuid, text, text, text, text) from public;
grant execute on function public.tafi_admin_upload_employee_document(uuid, uuid, text, text, text, text) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_employee_document_delete.sql =====
begin;

-- Run after tafi_employee_documents.sql.
create or replace function public.tafi_admin_delete_employee_document(
  p_session_token uuid,
  p_document_id uuid
)
returns boolean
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
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  delete from public.tafi_employee_document_record as record
  where record.id = p_document_id;

  if not found then
    raise exception 'Employee document was not found';
  end if;

  return true;
end;
$$;

revoke all on function public.tafi_admin_delete_employee_document(uuid, uuid) from public;
grant execute on function public.tafi_admin_delete_employee_document(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_employee_rankings.sql =====
begin;

-- Run after tafi_admin_management.sql and tafi_employee_documents.sql.
drop function if exists public.tafi_admin_list_employee_ranking_photos(uuid, uuid[]);
drop function if exists public.tafi_admin_list_employee_rankings(uuid, date, date);

create function public.tafi_admin_list_employee_rankings(
  p_session_token uuid,
  p_start_date date,
  p_end_date date
)
returns table (
  employee_id uuid,
  employee_name text,
  branch_name text,
  late_count integer,
  absent_count integer,
  incident_report_count integer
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

  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'A valid ranking date range is required';
  end if;

  return query
  with attendance_totals as (
    select attendance.employee_id,
      count(*) filter (where attendance.status = 'present_late')::integer as late_count,
      count(*) filter (where attendance.status = 'absent')::integer as absent_count
    from public.employee_attendance as attendance
    where attendance.attendance_date between p_start_date and p_end_date
    group by attendance.employee_id
  ),
  incident_totals as (
    select record.employee_id, count(*)::integer as incident_report_count
    from public.tafi_employee_document_record as record
    where record.document_type = 'incident_report'
      and record.uploaded_at >= (p_start_date::timestamp at time zone 'Asia/Manila')
      and record.uploaded_at < ((p_end_date + 1)::timestamp at time zone 'Asia/Manila')
    group by record.employee_id
  )
  select employee.id,
    employee.name,
    branch.name,
    coalesce(attendance.late_count, 0),
    coalesce(attendance.absent_count, 0),
    coalesce(incident.incident_report_count, 0)
  from public.employee as employee
  join public.branch as branch on branch.id = employee.branch_id
  left join attendance_totals as attendance on attendance.employee_id = employee.id
  left join incident_totals as incident on incident.employee_id = employee.id
  order by employee.name, employee.id;
end;
$$;

revoke all on function public.tafi_admin_list_employee_rankings(uuid, date, date) from public;
grant execute on function public.tafi_admin_list_employee_rankings(uuid, date, date) to anon, authenticated;

commit;
