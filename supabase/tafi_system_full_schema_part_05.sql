-- TAFI SYSTEM SUPABASE SCHEMA - PART 05 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: cash_receipts_journal.sql =====
-- Run after branch_management.sql.
begin;

create table if not exists public.cash_receipts_journal (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  si_no text not null,
  "date" date not null default ((now() at time zone 'Asia/Manila')::date),
  "day" text not null,
  total_sales numeric(14, 2) not null default 0,
  consigment_sales numeric(14, 2) not null default 0,
  gross_sales numeric(14, 2) not null default 0,
  discount numeric(14, 2) not null default 0,
  returns numeric(14, 2) not null default 0,
  net_sales numeric(14, 2) not null default 0,
  food_panda numeric(14, 2) not null default 0,
  gcash numeric(14, 2) not null default 0,
  total_noncash_sales numeric(14, 2) not null default 0,
  creditable_withholding_tax numeric(14, 2) not null default 0,
  net_cash_sales numeric(14, 2) not null default 0,
  cash_float numeric(14, 2) not null default 0,
  cash_available numeric(14, 2) not null default 0,
  expense numeric(14, 2) not null default 0,
  net_cash_available numeric(14, 2) not null default 0,
  cash_count numeric(14, 2) not null default 0,
  difference numeric(14, 2) not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists cash_receipts_journal_branch_date_idx
  on public.cash_receipts_journal (branch_id, "date" desc, created_at desc);

alter table public.cash_receipts_journal enable row level security;
revoke all on table public.cash_receipts_journal from public, anon, authenticated;

create or replace function public.cash_receipts_journal_calculate_fields()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new."day" := case extract(isodow from new."date")::integer
    when 1 then 'Monday'
    when 2 then 'Tuesday'
    when 3 then 'Wednesday'
    when 4 then 'Thursday'
    when 5 then 'Friday'
    when 6 then 'Saturday'
    when 7 then 'Sunday'
  end;
  new.gross_sales := new.total_sales - new.consigment_sales;
  new.net_sales := new.gross_sales - new.discount - new.returns;
  new.total_noncash_sales := new.food_panda + new.gcash;
  new.net_cash_sales := new.net_sales - new.total_noncash_sales - new.creditable_withholding_tax;
  new.cash_available := new.net_cash_sales + new.cash_float;
  new.net_cash_available := new.cash_available - new.expense;
  new.difference := new.cash_count - new.net_cash_available;
  return new;
end;
$$;

drop trigger if exists cash_receipts_journal_calculate_fields
  on public.cash_receipts_journal;
create trigger cash_receipts_journal_calculate_fields
before insert or update on public.cash_receipts_journal
for each row execute function public.cash_receipts_journal_calculate_fields();

drop function if exists public.branch_admin_create_cash_receipts_journal_entry(
  uuid, text, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
);
create or replace function public.branch_admin_create_cash_receipts_journal_entry(
  p_session_token uuid,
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
  v_branch_id uuid;
  v_date date := (now() at time zone 'Asia/Manila')::date;
  v_month_start date;
  v_next_si_no numeric;
  v_si_no text;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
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

  v_month_start := date_trunc('month', v_date)::date;
  perform pg_advisory_xact_lock(
    hashtext(v_branch_id::text),
    date_part('year', v_date)::integer * 100 + date_part('month', v_date)::integer
  );

  select coalesce(max(entry.si_no::numeric), 0) + 1
  into v_next_si_no
  from public.cash_receipts_journal as entry
  where entry.branch_id = v_branch_id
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
    v_branch_id,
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

create or replace function public.branch_admin_update_cash_receipts_journal_entry(
  p_session_token uuid,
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
  v_branch_id uuid;
  v_si_no text;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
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
    and entry.branch_id = v_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in your branch';
  end if;

  return v_si_no;
end;
$$;

drop function if exists public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text
);
drop function if exists public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text
);
create or replace function public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  p_session_token uuid,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric,
  p_date date,
  p_si_no text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_date date := p_date;
  v_year integer;
  v_next_si_no numeric;
  v_si_no text;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if v_date is null then
    raise exception 'Select a Cash Receipts Journal date';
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

  perform pg_advisory_xact_lock(
    hashtext(v_branch_id::text),
    hashtext('cash_receipts_journal_si_no')
  );

  v_si_no := nullif(btrim(p_si_no), '');
  if v_si_no is null then
    v_year := extract(year from v_date)::integer;
    select greatest(
      2101,
      coalesce(max(substring(entry.si_no from '[0-9]+$')::numeric), 2100) + 1
    )
    into v_next_si_no
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry.si_no ~ ('^' || v_year::text || '-[0-9]+$');
    v_si_no := v_year::text || '-' || v_next_si_no::text;
  elsif length(v_si_no) > 64 then
    raise exception 'SI No. must be 64 characters or fewer';
  end if;

  if exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry.si_no = v_si_no
  ) then
    raise exception 'SI No. already exists in this branch';
  end if;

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
    v_branch_id,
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

create or replace function public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  p_session_token uuid,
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
  p_cash_count numeric,
  p_date date,
  p_si_no text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_si_no text := nullif(btrim(p_si_no), '');
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_entry_id is null then
    raise exception 'Select a Cash Receipts Journal entry to update';
  end if;
  if p_date is null then
    raise exception 'Select a Cash Receipts Journal date';
  end if;
  if v_si_no is null then
    raise exception 'Enter an SI No.';
  end if;
  if length(v_si_no) > 64 then
    raise exception 'SI No. must be 64 characters or fewer';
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

  perform pg_advisory_xact_lock(
    hashtext(v_branch_id::text),
    hashtext('cash_receipts_journal_si_no')
  );
  if exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry.si_no = v_si_no
      and entry.id <> p_entry_id
  ) then
    raise exception 'SI No. already exists in this branch';
  end if;

  update public.cash_receipts_journal as entry
  set si_no = v_si_no,
    "date" = p_date,
    total_sales = p_total_sales,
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
    and entry.branch_id = v_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in your branch';
  end if;

  return v_si_no;
end;
$$;

create or replace function public.branch_admin_list_cash_receipts_journal_entries(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.cash_receipts_journal
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0
    or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Receipts Journal page range';
  end if;

  return query
  select entry.*
  from public.cash_receipts_journal as entry
  where entry.branch_id = v_branch_id
  order by entry."date" desc, entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.branch_admin_delete_cash_receipts_journal_entry(
  p_session_token uuid,
  p_entry_id uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_si_no text;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_entry_id is null then
    raise exception 'Select a Cash Receipts Journal entry to delete';
  end if;

  delete from public.cash_receipts_journal as entry
  where entry.id = p_entry_id
    and entry.branch_id = v_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in your branch';
  end if;

  return v_si_no;
end;
$$;

revoke all on function public.cash_receipts_journal_calculate_fields()
  from public, anon, authenticated;
revoke all on function public.branch_admin_create_cash_receipts_journal_entry(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) from public, anon, authenticated;
revoke all on function public.branch_admin_update_cash_receipts_journal_entry(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) from public, anon, authenticated;
revoke all on function public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) from public, anon, authenticated;
revoke all on function public.branch_admin_list_cash_receipts_journal_entries(
  uuid, integer, integer
) from public, anon, authenticated;
revoke all on function public.branch_admin_delete_cash_receipts_journal_entry(
  uuid, uuid
) from public, anon, authenticated;
grant execute on function public.branch_admin_create_cash_receipts_journal_entry(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) to anon, authenticated;
grant execute on function public.branch_admin_update_cash_receipts_journal_entry(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric
) to anon, authenticated;
grant execute on function public.branch_admin_create_cash_receipts_journal_entry_with_si_no(
  uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) to anon, authenticated;
grant execute on function public.branch_admin_update_cash_receipts_journal_entry_with_si_no(
  uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, date, text
) to anon, authenticated;
grant execute on function public.branch_admin_list_cash_receipts_journal_entries(
  uuid, integer, integer
) to anon, authenticated;
grant execute on function public.branch_admin_delete_cash_receipts_journal_entry(
  uuid, uuid
) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: sales_discounts.sql =====
-- Run after branch_management.sql.
begin;

create table if not exists public.sales_discounts (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null,
  "type" text not null check ("type" in (
    'Senior Citizen',
    'PWD',
    'Eagle''s',
    'Pag-ibig',
    'Loyalty Card'
  )),
  disc_rate numeric(5, 2) generated always as (
    case
      when "type" in ('Senior Citizen', 'PWD') then 20.00
      when "type" in ('Eagle''s', 'Pag-ibig', 'Loyalty Card') then 10.00
    end
  ) stored,
  name text,
  sales_invoice text,
  billing text,
  consigment text,
  gross numeric(14, 2) not null check (gross >= 0),
  customer_count_per_order integer check (customer_count_per_order > 0),
  no_person_granted_discount integer
    check (no_person_granted_discount >= 0
      and no_person_granted_discount <= customer_count_per_order),
  basis numeric(14, 2) generated always as (
    ((gross / customer_count_per_order) / 1.12) * no_person_granted_discount
  ) stored,
  gross_x_dr numeric(14, 2) generated always as (
    case
      when "type" in ('Eagle''s', 'Pag-ibig', 'Loyalty Card') then round(gross * 0.10, 2)
      else 0
    end
  ) stored,
  basic_x_dr numeric(14, 2) generated always as (
    case
      when "type" in ('Senior Citizen', 'PWD') then round(
        round(((gross / customer_count_per_order) / 1.12) * no_person_granted_discount, 2) * 0.20,
        2
      )
      else 0
    end
  ) stored,
  sc_pwd_bill_12 numeric(14, 2) generated always as (
    case
      when "type" in ('Senior Citizen', 'PWD') then round(
        round(((gross / customer_count_per_order) / 1.12) * no_person_granted_discount, 2) * 0.12,
        2
      )
      else null
    end
  ) stored,
  created_at timestamptz not null default now()
);

alter table public.sales_discounts
  add column if not exists gross_x_dr numeric(14, 2) generated always as (
    case
      when "type" in ('Eagle''s', 'Pag-ibig', 'Loyalty Card') then round(gross * 0.10, 2)
      else 0
    end
  ) stored,
  add column if not exists basic_x_dr numeric(14, 2) generated always as (
    case
      when "type" in ('Senior Citizen', 'PWD') then round(
        round(((gross / customer_count_per_order) / 1.12) * no_person_granted_discount, 2) * 0.20,
        2
      )
      else 0
    end
  ) stored,
  add column if not exists sc_pwd_bill_12 numeric(14, 2) generated always as (
    case
      when "type" in ('Senior Citizen', 'PWD') then round(
        round(((gross / customer_count_per_order) / 1.12) * no_person_granted_discount, 2) * 0.12,
        2
      )
      else null
    end
  ) stored;

alter table public.sales_discounts
  drop column if exists sc_pwd_bill_12;

alter table public.sales_discounts
  add column sc_pwd_bill_12 numeric(14, 2) generated always as (
    case
      when "type" in ('Senior Citizen', 'PWD') then round(
        round(((gross / customer_count_per_order) / 1.12) * no_person_granted_discount, 2) * 0.12,
        2
      )
      else null
    end
  ) stored;

alter table public.sales_discounts
  alter column customer_count_per_order drop not null,
  alter column no_person_granted_discount drop not null;

update public.sales_discounts
set customer_count_per_order = null,
    no_person_granted_discount = null
where "type" in ('Eagle''s', 'Pag-ibig', 'Loyalty Card');

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'sales_discounts_customer_counts_by_type_check'
      and conrelid = 'public.sales_discounts'::regclass
  ) then
    alter table public.sales_discounts
      add constraint sales_discounts_customer_counts_by_type_check
      check (
        (
          "type" in ('Eagle''s', 'Pag-ibig', 'Loyalty Card')
          and customer_count_per_order is null
          and no_person_granted_discount is null
        )
        or (
          "type" not in ('Eagle''s', 'Pag-ibig', 'Loyalty Card')
          and customer_count_per_order > 0
          and no_person_granted_discount >= 0
          and no_person_granted_discount <= customer_count_per_order
        )
      );
  end if;
end;
$$;

create index if not exists sales_discounts_branch_date_idx
  on public.sales_discounts (branch_id, "date" desc, created_at desc);

alter table public.sales_discounts enable row level security;
revoke all on table public.sales_discounts from public, anon, authenticated;

create or replace function public.branch_admin_create_sales_discount(
  p_session_token uuid,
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
  v_branch_id uuid;
  v_discount_id uuid;
  v_customer_count_per_order integer;
  v_no_person_granted_discount integer;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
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
    v_branch_id,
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

create or replace function public.branch_admin_list_sales_discounts(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.sales_discounts
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid sales discount page range';
  end if;

  return query
  select discount.*
  from public.sales_discounts as discount
  where discount.branch_id = v_branch_id
  order by discount."date" desc, discount.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.branch_admin_update_sales_discount(
  p_session_token uuid,
  p_discount_id uuid,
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
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_customer_count_per_order integer;
  v_no_person_granted_discount integer;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_discount_id is null or p_date is null or p_type is null
    or p_type not in ('Senior Citizen', 'PWD', 'Eagle''s', 'Pag-ibig', 'Loyalty Card') then
    raise exception 'Select a valid sales discount and discount type';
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

  update public.sales_discounts as discount
  set "date" = p_date,
      "type" = p_type,
      name = nullif(btrim(p_name), ''),
      sales_invoice = nullif(btrim(p_sales_invoice), ''),
      billing = nullif(btrim(p_billing), ''),
      consigment = nullif(btrim(p_consigment), ''),
      gross = p_gross,
      customer_count_per_order = v_customer_count_per_order,
      no_person_granted_discount = v_no_person_granted_discount
  where discount.id = p_discount_id
    and discount.branch_id = v_branch_id;

  if not found then
    raise exception 'Sales discount was not found for this branch.';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_delete_sales_discount(
  p_session_token uuid,
  p_discount_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_discount_id is null then
    raise exception 'A sales discount is required.';
  end if;

  delete from public.sales_discounts as discount
  where discount.id = p_discount_id
    and discount.branch_id = v_branch_id;

  if not found then
    raise exception 'Sales discount was not found for this branch.';
  end if;

  return true;
end;
$$;

revoke all on function public.branch_admin_create_sales_discount(
  uuid, date, text, text, text, text, text, numeric, integer, integer
) from public, anon, authenticated;
revoke all on function public.branch_admin_list_sales_discounts(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.branch_admin_update_sales_discount(
  uuid, uuid, date, text, text, text, text, text, numeric, integer, integer
) from public, anon, authenticated;
revoke all on function public.branch_admin_delete_sales_discount(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.branch_admin_create_sales_discount(
  uuid, date, text, text, text, text, text, numeric, integer, integer
) to anon, authenticated;
grant execute on function public.branch_admin_list_sales_discounts(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.branch_admin_update_sales_discount(
  uuid, uuid, date, text, text, text, text, text, numeric, integer, integer
) to anon, authenticated;
grant execute on function public.branch_admin_delete_sales_discount(uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: super_admin_standalone_employee_accounts.sql =====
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
-- ===== SOURCE MIGRATION: branch_admin_other_deductions_edit_delete.sql =====
begin;

create or replace function public.branch_admin_update_other_deduction(
  p_session_token uuid,
  p_deduction_id uuid,
  p_employee_code text,
  p_period_start date,
  p_period_end date,
  p_description text,
  p_amount numeric
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_existing_period_start date;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_deduction_id is null
    or nullif(trim(p_employee_code), '') is null
    or p_period_start is null
    or p_period_end is null
    or p_period_end < p_period_start
    or p_period_end > p_period_start + 6 then
    raise exception 'Choose a valid employee and payroll week';
  end if;
  if nullif(trim(p_description), '') is null or length(trim(p_description)) > 200 then
    raise exception 'Enter a description of up to 200 characters';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Deduction amount must be greater than zero';
  end if;

  select deduction.period_start into v_existing_period_start
  from public.branch_employee_other_deduction as deduction
  where deduction.id = p_deduction_id
    and deduction.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'Other deduction was not found in this branch';
  end if;

  if exists (
    select 1
    from public.branch_weekly_payroll_snapshot as snapshot
    where snapshot.branch_id = v_branch_id
      and snapshot.period_start in (v_existing_period_start, p_period_start)
  ) then
    raise exception 'This deduction belongs to a saved payroll snapshot and cannot be edited';
  end if;

  if not exists (
    select 1
    from public.employee as employee
    where employee.branch_id = v_branch_id
      and employee.employee_code = trim(p_employee_code)
  ) then
    raise exception 'Employee was not found in this branch';
  end if;

  update public.branch_employee_other_deduction
  set employee_code = trim(p_employee_code),
      period_start = p_period_start,
      period_end = p_period_end,
      description = trim(p_description),
      amount = p_amount
  where id = p_deduction_id
    and branch_id = v_branch_id;

  return true;
end;
$$;

create or replace function public.branch_admin_delete_other_deduction(
  p_session_token uuid,
  p_deduction_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_period_start date;
begin
  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_deduction_id is null then
    raise exception 'Choose an other deduction to delete';
  end if;

  select deduction.period_start into v_period_start
  from public.branch_employee_other_deduction as deduction
  where deduction.id = p_deduction_id
    and deduction.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'Other deduction was not found in this branch';
  end if;

  if exists (
    select 1
    from public.branch_weekly_payroll_snapshot as snapshot
    where snapshot.branch_id = v_branch_id
      and snapshot.period_start = v_period_start
  ) then
    raise exception 'This deduction belongs to a saved payroll snapshot and cannot be deleted';
  end if;

  delete from public.branch_employee_other_deduction
  where id = p_deduction_id
    and branch_id = v_branch_id;

  return true;
end;
$$;

revoke all on function public.branch_admin_update_other_deduction(uuid, uuid, text, date, date, text, numeric) from public;
revoke all on function public.branch_admin_delete_other_deduction(uuid, uuid) from public;
grant execute on function public.branch_admin_update_other_deduction(uuid, uuid, text, date, date, text, numeric) to anon, authenticated;
grant execute on function public.branch_admin_delete_other_deduction(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: branch_daily_summary_cdj.sql =====
-- Run after branch_cdj.sql.
begin;

create table if not exists public.branch_daily_summary_cdj (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null,
  check_ref_no text not null default '',
  disbursement_voucher_no text not null default '',
  cash numeric(14, 2) not null default 0,
  bank_transfer numeric(14, 2) not null default 0,
  gcash numeric(14, 2) not null default 0,
  cwt numeric(14, 2) not null default 0,
  total numeric(14, 2) generated always as (cash + bank_transfer + gcash + cwt) stored,
  "Accounts Receivable" numeric(14, 2) not null default 0,
  "Advances to Employees" numeric(14, 2) not null default 0,
  "Accounts Payable" numeric(14, 2) not null default 0,
  "Accrued Expenses" numeric(14, 2) not null default 0,
  "Lease Liability" numeric(14, 2) not null default 0,
  "Franchise Payable" numeric(14, 2) not null default 0,
  "VAT/WHHT PAYABLE" numeric(14, 2) not null default 0,
  "Inventory - Tuna" numeric(14, 2) not null default 0,
  "Inventory - Produce" numeric(14, 2) not null default 0,
  "Inventory - Dry Goods" numeric(14, 2) not null default 0,
  "Inventory - Dairy and Chilled Items" numeric(14, 2) not null default 0,
  "Inventory - Packaging Materials" numeric(14, 2) not null default 0,
  "Inventory - Beverages" numeric(14, 2) not null default 0,
  "Inventory - Kitchen Supplies" numeric(14, 2) not null default 0,
  "Inventory - Dining Supplies" numeric(14, 2) not null default 0,
  "Admin Supplies" numeric(14, 2) not null default 0,
  "Counter Supplies" numeric(14, 2) not null default 0,
  "Cleaning Supplies" numeric(14, 2) not null default 0,
  "Kitchen Equipment" numeric(14, 2) not null default 0,
  "Dining Equipment" numeric(14, 2) not null default 0,
  "Office Equipment" numeric(14, 2) not null default 0,
  "Kitchen Furnitures & Fixtures" numeric(14, 2) not null default 0,
  "Office Furnitures & Fixtures" numeric(14, 2) not null default 0,
  "Wages - Service Crews" numeric(14, 2) not null default 0,
  "Franchise Royalty Fees" numeric(14, 2) not null default 0,
  "Advertising Expense" numeric(14, 2) not null default 0,
  "Salaries Expense" numeric(14, 2) not null default 0,
  "Employee Benefit Expense" numeric(14, 2) not null default 0,
  "Travel and Accommodation Expense" numeric(14, 2) not null default 0,
  "Performance Bonus Expense" numeric(14, 2) not null default 0,
  "Human Resource Expense" numeric(14, 2) not null default 0,
  "Professional Fees" numeric(14, 2) not null default 0,
  "SSS Expense" numeric(14, 2) not null default 0,
  "PhilHealth Expense" numeric(14, 2) not null default 0,
  "Pag-Ibig Expense" numeric(14, 2) not null default 0,
  "Rent Expense" numeric(14, 2) not null default 0,
  "Insurance Expense" numeric(14, 2) not null default 0,
  "Utilities Expense" numeric(14, 2) not null default 0,
  "Communication Expenses" numeric(14, 2) not null default 0,
  "Parking Attendant Fee" numeric(14, 2) not null default 0,
  "Garbage Fee" numeric(14, 2) not null default 0,
  "Transportation Expense" numeric(14, 2) not null default 0,
  "Repairs and Maintenance" numeric(14, 2) not null default 0,
  "Bank Charges" numeric(14, 2) not null default 0,
  "Miscellaneous Expenses" numeric(14, 2) not null default 0,
  "Taxes and Licenses" numeric(14, 2) not null default 0,
  "Interest Expense" numeric(14, 2) not null default 0,
  "Income Tax Expense" numeric(14, 2) not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, "date")
);

create index if not exists branch_daily_summary_cdj_branch_date_idx
  on public.branch_daily_summary_cdj (branch_id, "date" desc);

alter table public.branch_daily_summary_cdj enable row level security;
revoke all on table public.branch_daily_summary_cdj from public, anon, authenticated;

create or replace function public.branch_admin_refresh_daily_summary_cdj(
  p_branch_id uuid,
  p_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.branch_cdj as entry
    where entry.branch_id = p_branch_id
      and entry."date" = p_date
  ) then
    delete from public.branch_daily_summary_cdj as summary
    where summary.branch_id = p_branch_id
      and summary."date" = p_date;
    return;
  end if;

  insert into public.branch_daily_summary_cdj (
    branch_id,
    "date",
    cash,
    bank_transfer,
    gcash,
    cwt,
    "Accounts Receivable",
    "Advances to Employees",
    "Accounts Payable",
    "Accrued Expenses",
    "Lease Liability",
    "Franchise Payable",
    "VAT/WHHT PAYABLE",
    "Inventory - Tuna",
    "Inventory - Produce",
    "Inventory - Dry Goods",
    "Inventory - Dairy and Chilled Items",
    "Inventory - Packaging Materials",
    "Inventory - Beverages",
    "Inventory - Kitchen Supplies",
    "Inventory - Dining Supplies",
    "Admin Supplies",
    "Counter Supplies",
    "Cleaning Supplies",
    "Kitchen Equipment",
    "Dining Equipment",
    "Office Equipment",
    "Kitchen Furnitures & Fixtures",
    "Office Furnitures & Fixtures",
    "Wages - Service Crews",
    "Franchise Royalty Fees",
    "Advertising Expense",
    "Salaries Expense",
    "Employee Benefit Expense",
    "Travel and Accommodation Expense",
    "Performance Bonus Expense",
    "Human Resource Expense",
    "Professional Fees",
    "SSS Expense",
    "PhilHealth Expense",
    "Pag-Ibig Expense",
    "Rent Expense",
    "Insurance Expense",
    "Utilities Expense",
    "Communication Expenses",
    "Parking Attendant Fee",
    "Garbage Fee",
    "Transportation Expense",
    "Repairs and Maintenance",
    "Bank Charges",
    "Miscellaneous Expenses",
    "Taxes and Licenses",
    "Interest Expense",
    "Income Tax Expense"
  )
  select p_branch_id,
         p_date,
         coalesce(sum(entry.cash), 0),
         coalesce(sum(entry.bank_transfer), 0),
         coalesce(sum(entry.gcash), 0),
         coalesce(sum(entry.cwt), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Accounts Receivable'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Advances to Employees'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Accounts Payable'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Accrued Expenses'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Lease Liability'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Franchise Payable'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'VAT/WHHT PAYABLE'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Tuna'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Produce'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Dry Goods'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Dairy and Chilled Items'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Packaging Materials'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Beverages'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Kitchen Supplies'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Inventory - Dining Supplies'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Admin Supplies'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Counter Supplies'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Cleaning Supplies'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Kitchen Equipment'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Dining Equipment'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Office Equipment'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Kitchen Furnitures & Fixtures'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Office Furnitures & Fixtures'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Wages - Service Crews'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Franchise Royalty Fees'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Advertising Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Salaries Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Employee Benefit Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Travel and Accommodation Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Performance Bonus Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Human Resource Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Professional Fees'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'SSS Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'PhilHealth Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Pag-Ibig Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Rent Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Insurance Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Utilities Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Communication Expenses'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Parking Attendant Fee'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Garbage Fee'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Transportation Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Repairs and Maintenance'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Bank Charges'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Miscellaneous Expenses'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Taxes and Licenses'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Interest Expense'), 0),
         coalesce(sum(entry.total) filter (where entry.account_titles = 'Income Tax Expense'), 0)
  from public.branch_cdj as entry
  where entry.branch_id = p_branch_id
    and entry."date" = p_date
  on conflict (branch_id, "date") do update
  set cash = excluded.cash,
      bank_transfer = excluded.bank_transfer,
      gcash = excluded.gcash,
      cwt = excluded.cwt,
      "Accounts Receivable" = excluded."Accounts Receivable",
      "Advances to Employees" = excluded."Advances to Employees",
      "Accounts Payable" = excluded."Accounts Payable",
      "Accrued Expenses" = excluded."Accrued Expenses",
      "Lease Liability" = excluded."Lease Liability",
      "Franchise Payable" = excluded."Franchise Payable",
      "VAT/WHHT PAYABLE" = excluded."VAT/WHHT PAYABLE",
      "Inventory - Tuna" = excluded."Inventory - Tuna",
      "Inventory - Produce" = excluded."Inventory - Produce",
      "Inventory - Dry Goods" = excluded."Inventory - Dry Goods",
      "Inventory - Dairy and Chilled Items" = excluded."Inventory - Dairy and Chilled Items",
      "Inventory - Packaging Materials" = excluded."Inventory - Packaging Materials",
      "Inventory - Beverages" = excluded."Inventory - Beverages",
      "Inventory - Kitchen Supplies" = excluded."Inventory - Kitchen Supplies",
      "Inventory - Dining Supplies" = excluded."Inventory - Dining Supplies",
      "Admin Supplies" = excluded."Admin Supplies",
      "Counter Supplies" = excluded."Counter Supplies",
      "Cleaning Supplies" = excluded."Cleaning Supplies",
      "Kitchen Equipment" = excluded."Kitchen Equipment",
      "Dining Equipment" = excluded."Dining Equipment",
      "Office Equipment" = excluded."Office Equipment",
      "Kitchen Furnitures & Fixtures" = excluded."Kitchen Furnitures & Fixtures",
      "Office Furnitures & Fixtures" = excluded."Office Furnitures & Fixtures",
      "Wages - Service Crews" = excluded."Wages - Service Crews",
      "Franchise Royalty Fees" = excluded."Franchise Royalty Fees",
      "Advertising Expense" = excluded."Advertising Expense",
      "Salaries Expense" = excluded."Salaries Expense",
      "Employee Benefit Expense" = excluded."Employee Benefit Expense",
      "Travel and Accommodation Expense" = excluded."Travel and Accommodation Expense",
      "Performance Bonus Expense" = excluded."Performance Bonus Expense",
      "Human Resource Expense" = excluded."Human Resource Expense",
      "Professional Fees" = excluded."Professional Fees",
      "SSS Expense" = excluded."SSS Expense",
      "PhilHealth Expense" = excluded."PhilHealth Expense",
      "Pag-Ibig Expense" = excluded."Pag-Ibig Expense",
      "Rent Expense" = excluded."Rent Expense",
      "Insurance Expense" = excluded."Insurance Expense",
      "Utilities Expense" = excluded."Utilities Expense",
      "Communication Expenses" = excluded."Communication Expenses",
      "Parking Attendant Fee" = excluded."Parking Attendant Fee",
      "Garbage Fee" = excluded."Garbage Fee",
      "Transportation Expense" = excluded."Transportation Expense",
      "Repairs and Maintenance" = excluded."Repairs and Maintenance",
      "Bank Charges" = excluded."Bank Charges",
      "Miscellaneous Expenses" = excluded."Miscellaneous Expenses",
      "Taxes and Licenses" = excluded."Taxes and Licenses",
      "Interest Expense" = excluded."Interest Expense",
      "Income Tax Expense" = excluded."Income Tax Expense",
      updated_at = now();
end;
$$;

create or replace function public.branch_cdj_sync_daily_summary()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.branch_admin_refresh_daily_summary_cdj(old.branch_id, old."date");
    return old;
  end if;

  perform public.branch_admin_refresh_daily_summary_cdj(new.branch_id, new."date");
  if tg_op = 'UPDATE'
    and (old.branch_id is distinct from new.branch_id or old."date" is distinct from new."date") then
    perform public.branch_admin_refresh_daily_summary_cdj(old.branch_id, old."date");
  end if;
  return new;
end;
$$;

drop trigger if exists branch_cdj_sync_daily_summary on public.branch_cdj;
create trigger branch_cdj_sync_daily_summary
after insert or update or delete on public.branch_cdj
for each row execute function public.branch_cdj_sync_daily_summary();

create or replace function public.branch_admin_list_daily_summary_cdj(
  p_session_token uuid,
  p_offset integer,
  p_limit integer
)
returns setof public.branch_daily_summary_cdj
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
    raise exception 'Invalid daily summary page range';
  end if;

  return query
  select summary.*
  from public.branch_daily_summary_cdj as summary
  where summary.branch_id = v_branch_id
  order by summary."date" desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.branch_admin_update_daily_summary_cdj_refs(
  p_session_token uuid,
  p_date date,
  p_check_ref_no text,
  p_disbursement_voucher_no text
)
returns void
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

  update public.branch_daily_summary_cdj as summary
  set check_ref_no = coalesce(p_check_ref_no, ''),
      disbursement_voucher_no = coalesce(p_disbursement_voucher_no, ''),
      updated_at = now()
  where summary.branch_id = v_branch_id
    and summary."date" = p_date;

  if not found then
    raise exception 'No daily summary exists for the selected date';
  end if;
end;
$$;

revoke all on function public.branch_admin_refresh_daily_summary_cdj(uuid, date)
  from public, anon, authenticated;
revoke all on function public.branch_cdj_sync_daily_summary()
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_daily_summary_cdj(uuid, integer, integer)
  from public;
revoke all on function public.branch_admin_update_daily_summary_cdj_refs(uuid, date, text, text)
  from public;

grant execute on function public.branch_admin_list_daily_summary_cdj(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.branch_admin_update_daily_summary_cdj_refs(uuid, date, text, text)
  to anon, authenticated;

do $$
declare
  source_day record;
begin
  for source_day in
    select distinct entry.branch_id, entry."date"
    from public.branch_cdj as entry
  loop
    perform public.branch_admin_refresh_daily_summary_cdj(source_day.branch_id, source_day."date");
  end loop;
end;
$$;

notify pgrst, 'reload schema';

commit;
