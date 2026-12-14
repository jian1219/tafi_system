-- TAFI SYSTEM SUPABASE SCHEMA - PART 20 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_inventory_ref.sql =====
-- Run after branch_inventory.sql.
begin;

create table if not exists public.branch_inventory_ref (
  branch_id uuid not null references public.branch(id) on delete cascade,
  stock_inventory_id uuid not null
    references public.tafi_stock_inventory(id) on delete restrict,
  barcode text,
  available numeric(14, 3) not null default 0 check (available >= 0),
  primary key (branch_id, stock_inventory_id)
);

alter table public.branch_inventory_ref
  add column if not exists barcode text;

alter table public.branch_inventory_ref enable row level security;
revoke all on table public.branch_inventory_ref from public, anon, authenticated;

create table if not exists public.branch_inventory_ref_history (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  stock_no text not null,
  description text not null,
  unit_of_measure text not null,
  stock_out_qty numeric(14, 3) not null check (stock_out_qty > 0),
  stock_out_at timestamptz not null default now()
);

create index if not exists branch_inventory_ref_history_branch_time_idx
  on public.branch_inventory_ref_history (branch_id, stock_out_at desc);

alter table public.branch_inventory_ref_history enable row level security;
revoke all on table public.branch_inventory_ref_history from public, anon, authenticated;

create table if not exists public.branch_inventory_ref_stock_in_history (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  stock_no text not null,
  description text not null,
  unit_of_measure text not null,
  stock_in_qty numeric(14, 3) not null check (stock_in_qty > 0),
  stock_in_at timestamptz not null default now()
);

create index if not exists branch_inventory_ref_stock_in_history_branch_time_idx
  on public.branch_inventory_ref_stock_in_history (branch_id, stock_in_at desc);

alter table public.branch_inventory_ref_stock_in_history enable row level security;
revoke all on table public.branch_inventory_ref_stock_in_history from public, anon, authenticated;

drop function if exists public.branch_admin_list_inventory_ref(uuid);

create or replace function public.branch_admin_list_inventory_ref(
  p_session_token uuid
)
returns table (
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  barcode text,
  available numeric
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
  select branch_stock.stock_inventory_id,
    stock.stock_no,
    stock.item_description,
    stock.unit_of_measure,
    inventory.category,
    branch_stock.barcode,
    branch_stock.available
  from public.branch_inventory_ref as branch_stock
  join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where branch_stock.branch_id = v_branch_id
  order by inventory.category, stock.stock_no;
end;
$$;

drop function if exists public.branch_admin_list_inventory_ref_history(uuid, integer, integer, date);
drop function if exists public.branch_admin_list_inventory_ref_history(uuid, integer, integer);

create or replace function public.branch_admin_list_inventory_ref_history(
  p_session_token uuid,
  p_limit integer,
  p_offset integer,
  p_day date default null
)
returns table (
  history_id uuid,
  stock_no text,
  description text,
  unit_of_measure text,
  stock_out_qty numeric,
  stock_out_at timestamptz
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
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'History page size must be between 1 and 100';
  end if;
  if p_offset is null or p_offset < 0 then
    raise exception 'History offset must be zero or greater';
  end if;

  return query
  select history.id,
         history.stock_no,
         history.description,
         history.unit_of_measure,
         history.stock_out_qty,
         history.stock_out_at
  from public.branch_inventory_ref_history as history
  where history.branch_id = v_branch_id
    and (
      p_day is null
      or (
        history.stock_out_at >= (p_day::timestamp at time zone 'Asia/Manila')
        and history.stock_out_at < ((p_day + 1)::timestamp at time zone 'Asia/Manila')
      )
    )
  order by history.stock_out_at desc, history.id desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.branch_admin_list_inventory_ref_stock_out_totals(
  p_session_token uuid,
  p_day date
)
returns table (
  stock_no text,
  description text,
  unit_of_measure text,
  total_stock_out numeric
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
  if p_day is null then
    raise exception 'Select a day to view Stock Out totals';
  end if;

  return query
  select history.stock_no,
         history.description,
         history.unit_of_measure,
         sum(history.stock_out_qty)::numeric
  from public.branch_inventory_ref_history as history
  where history.branch_id = v_branch_id
    and history.stock_out_at >= (p_day::timestamp at time zone 'Asia/Manila')
    and history.stock_out_at < ((p_day + 1)::timestamp at time zone 'Asia/Manila')
  group by history.stock_no, history.description, history.unit_of_measure
  order by history.description, history.stock_no;
end;
$$;

create or replace function public.branch_admin_list_inventory_ref_stock_out_monthly_totals(
  p_session_token uuid,
  p_month date
)
returns table (
  stock_no text,
  description text,
  unit_of_measure text,
  total_stock_out numeric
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
  if p_month is null or extract(day from p_month) <> 1 then
    raise exception 'Select a valid month';
  end if;

  return query
  select history.stock_no,
         history.description,
         history.unit_of_measure,
         sum(history.stock_out_qty)::numeric
  from public.branch_inventory_ref_history as history
  where history.branch_id = v_branch_id
    and history.stock_out_at >= (p_month::timestamp at time zone 'Asia/Manila')
    and history.stock_out_at < ((p_month + interval '1 month') at time zone 'Asia/Manila')
  group by history.stock_no, history.description, history.unit_of_measure
  order by history.description, history.stock_no;
end;
$$;

create or replace function public.branch_admin_list_inventory_ref_stock_in_history(
  p_session_token uuid,
  p_limit integer,
  p_offset integer
)
returns table (
  history_id uuid,
  stock_no text,
  description text,
  unit_of_measure text,
  stock_in_qty numeric,
  stock_in_at timestamptz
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
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'History page size must be between 1 and 100';
  end if;
  if p_offset is null or p_offset < 0 then
    raise exception 'History offset must be zero or greater';
  end if;

  return query
  select history.id,
         history.stock_no,
         history.description,
         history.unit_of_measure,
         history.stock_in_qty,
         history.stock_in_at
  from public.branch_inventory_ref_stock_in_history as history
  where history.branch_id = v_branch_id
  order by history.stock_in_at desc, history.id desc
  limit p_limit
  offset p_offset;
end;
$$;

drop function if exists public.branch_admin_add_inventory_ref_item(uuid, uuid, numeric);

create or replace function public.branch_admin_add_inventory_ref_item(
  p_session_token uuid,
  p_stock_inventory_id uuid
)
returns boolean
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

  if p_stock_inventory_id is null or not exists (
    select 1
    from public.tafi_stock_inventory as stock
    where stock.id = p_stock_inventory_id
  ) then
    raise exception 'A valid TAFI stock item is required';
  end if;

  if exists (
    select 1
    from public.branch_inventory_ref as branch_stock
    where branch_stock.branch_id = v_branch_id
      and branch_stock.stock_inventory_id = p_stock_inventory_id
  ) then
    raise exception 'Stock item is already in Ref Inventory';
  end if;

  insert into public.branch_inventory_ref (branch_id, stock_inventory_id)
  values (v_branch_id, p_stock_inventory_id);

  return true;
end;
$$;

create or replace function public.branch_admin_delete_inventory_ref_item(
  p_session_token uuid,
  p_stock_inventory_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_available numeric;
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

  select branch_stock.available
  into v_available
  from public.branch_inventory_ref as branch_stock
  where branch_stock.branch_id = v_branch_id
    and branch_stock.stock_inventory_id = p_stock_inventory_id
  for update;

  if not found then
    raise exception 'Stock item was not found in Ref Inventory';
  end if;
  if v_available <> 0 then
    raise exception 'Scan out all available Ref stock before deleting this item';
  end if;

  delete from public.branch_inventory_ref as branch_stock
  where branch_stock.branch_id = v_branch_id
    and branch_stock.stock_inventory_id = p_stock_inventory_id;

  return true;
end;
$$;

create or replace function public.branch_admin_update_inventory_ref_barcode(
  p_session_token uuid,
  p_stock_inventory_id uuid,
  p_barcode text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_barcode text := nullif(btrim(p_barcode), '');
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

  if length(coalesce(v_barcode, '')) > 128 then
    raise exception 'Barcode cannot exceed 128 characters';
  end if;

  if v_barcode is not null then
    perform pg_advisory_xact_lock(hashtext(v_branch_id::text), hashtext(v_barcode));
    if exists (
      select 1
      from public.branch_inventory_ref as existing
      where existing.branch_id = v_branch_id
        and existing.barcode = v_barcode
        and existing.stock_inventory_id <> p_stock_inventory_id
    ) then
      raise exception 'This barcode is already assigned to another Ref Inventory item';
    end if;
  end if;

  update public.branch_inventory_ref
  set barcode = v_barcode
  where branch_id = v_branch_id
    and stock_inventory_id = p_stock_inventory_id;

  if not found then
    raise exception 'Stock item was not found in Ref Inventory';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_scan_counter_inventory_out(
  p_session_token uuid,
  p_barcode text,
  p_quantity numeric
)
returns table (
  barcode text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_out numeric,
  remaining_quantity numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_barcode text := nullif(btrim(p_barcode), '');
  v_stock_inventory_id uuid;
  v_stock_no text;
  v_item_description text;
  v_unit_of_measure text;
  v_available numeric;
  v_matching_barcodes integer;
  v_remaining_quantity numeric;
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
  if v_barcode is null then
    raise exception 'Scan or enter a barcode';
  end if;
  if length(v_barcode) > 128 then
    raise exception 'Barcode cannot exceed 128 characters';
  end if;
  if p_quantity is null or p_quantity <= 0 or p_quantity <> trunc(p_quantity)
    or p_quantity::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'Enter a whole-number quantity greater than zero';
  end if;

  perform pg_advisory_xact_lock(hashtext(v_branch_id::text), hashtext(v_barcode));

  select count(*)::integer
  into v_matching_barcodes
  from public.branch_inventory_ref as branch_stock
  where branch_stock.branch_id = v_branch_id
    and branch_stock.barcode = v_barcode;

  if v_matching_barcodes = 0 then
    raise exception 'This barcode is not assigned to an item in this branch''s Ref Inventory';
  end if;
  if v_matching_barcodes > 1 then
    raise exception 'This barcode is assigned to multiple items in this branch''s Ref Inventory';
  end if;

  select branch_stock.stock_inventory_id
  into v_stock_inventory_id
  from public.branch_inventory_ref as branch_stock
  where branch_stock.branch_id = v_branch_id
    and branch_stock.barcode = v_barcode
  for update;

  select branch_stock.available,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure
  into v_available,
       v_stock_no,
       v_item_description,
       v_unit_of_measure
  from public.branch_inventory_ref as branch_stock
  join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where branch_stock.branch_id = v_branch_id
    and branch_stock.stock_inventory_id = v_stock_inventory_id
  for update of branch_stock;

  if not found then
    raise exception 'The scanned item is not in this branch''s Ref Inventory';
  end if;
  if p_quantity > v_available then
    raise exception 'Stock-out quantity exceeds the Ref Inventory available quantity';
  end if;

  update public.branch_inventory_ref as ref_stock
  set available = ref_stock.available - p_quantity
  where ref_stock.branch_id = v_branch_id
    and ref_stock.stock_inventory_id = v_stock_inventory_id
  returning ref_stock.available into v_remaining_quantity;

  insert into public.branch_inventory_ref_history (
    branch_id,
    stock_no,
    description,
    unit_of_measure,
    stock_out_qty
  )
  values (
    v_branch_id,
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    p_quantity
  );

  return query
  select v_barcode,
         v_stock_inventory_id,
         v_stock_no,
         v_item_description,
         v_unit_of_measure,
         p_quantity,
         v_remaining_quantity;
end;
$$;

drop function if exists public.branch_admin_scan_counter_inventory_in(uuid, text, numeric);

create function public.branch_admin_scan_counter_inventory_in(
  p_session_token uuid,
  p_barcode text,
  p_quantity numeric
)
returns table (
  barcode text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_in numeric,
  remaining_quantity numeric,
  main_remaining_quantity numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_barcode text := nullif(btrim(p_barcode), '');
  v_stock_inventory_id uuid;
  v_branch_inventory_id uuid;
  v_stock_no text;
  v_item_description text;
  v_unit_of_measure text;
  v_remaining_quantity numeric;
  v_main_remaining_quantity numeric;
  v_main_available numeric;
  v_usage_date date := timezone('Asia/Manila', now())::date;
  v_usage_today numeric := 0;
  v_matching_barcodes integer;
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
  if v_barcode is null then
    raise exception 'Scan or enter a barcode';
  end if;
  if length(v_barcode) > 128 then
    raise exception 'Barcode cannot exceed 128 characters';
  end if;
  if p_quantity is null or p_quantity <= 0 or p_quantity <> trunc(p_quantity)
    or p_quantity::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'Enter a whole-number quantity greater than zero';
  end if;

  perform pg_advisory_xact_lock(hashtext(v_branch_id::text), hashtext(v_barcode));

  select count(*)::integer
  into v_matching_barcodes
  from public.branch_inventory_ref as branch_stock
  where branch_stock.branch_id = v_branch_id
    and branch_stock.barcode = v_barcode;

  if v_matching_barcodes = 0 then
    raise exception 'This barcode is not assigned to an item in this branch''s Ref Inventory';
  end if;
  if v_matching_barcodes > 1 then
    raise exception 'This barcode is assigned to multiple items in this branch''s Ref Inventory';
  end if;

  select branch_stock.stock_inventory_id
  into v_stock_inventory_id
  from public.branch_inventory_ref as branch_stock
  where branch_stock.branch_id = v_branch_id
    and branch_stock.barcode = v_barcode
  for update;

  select stock.stock_no, stock.item_description, stock.unit_of_measure
  into v_stock_no, v_item_description, v_unit_of_measure
  from public.tafi_stock_inventory as stock
  where stock.id = v_stock_inventory_id;

  if not found then
    raise exception 'The scanned item could not be found';
  end if;

  select inventory_stock.id, inventory_stock.available
  into v_branch_inventory_id, v_main_available
  from public.branch_inventory as inventory_stock
  where inventory_stock.branch_id = v_branch_id
    and inventory_stock.stock_inventory_id = v_stock_inventory_id
  for update;

  if not found then
    raise exception 'The scanned item is not in this branch''s Main Inventory';
  end if;
  if p_quantity > v_main_available then
    raise exception 'Stock-in quantity exceeds the Main Inventory available quantity';
  end if;

  select coalesce(daily_log.usage_quantity, 0)
  into v_usage_today
  from public.branch_inventory_daily_log as daily_log
  where daily_log.branch_inventory_id = v_branch_inventory_id
    and daily_log.usage_date = v_usage_date
  for update;

  if not found then
    v_usage_today := 0;
  end if;

  perform public.branch_admin_record_inventory_daily_usage(
    p_session_token,
    v_branch_inventory_id,
    v_usage_today + p_quantity
  );

  update public.branch_inventory_ref as ref_stock
  set available = ref_stock.available + p_quantity
  where ref_stock.branch_id = v_branch_id
    and ref_stock.stock_inventory_id = v_stock_inventory_id
  returning ref_stock.available into v_remaining_quantity;

  insert into public.branch_inventory_ref_stock_in_history (
    branch_id,
    stock_no,
    description,
    unit_of_measure,
    stock_in_qty
  )
  values (
    v_branch_id,
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    p_quantity
  );

  select inventory_stock.available
  into v_main_remaining_quantity
  from public.branch_inventory as inventory_stock
  where inventory_stock.id = v_branch_inventory_id;

  return query
  select v_barcode,
         v_stock_inventory_id,
         v_stock_no,
         v_item_description,
         v_unit_of_measure,
         p_quantity,
         v_remaining_quantity,
         v_main_remaining_quantity;
end;
$$;

revoke all on function public.branch_admin_list_inventory_ref(uuid) from public;
revoke all on function public.branch_admin_list_inventory_ref_history(uuid, integer, integer, date)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_inventory_ref_stock_out_totals(uuid, date)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_inventory_ref_stock_out_monthly_totals(uuid, date)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_inventory_ref_stock_in_history(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.branch_admin_add_inventory_ref_item(uuid, uuid) from public;
revoke all on function public.branch_admin_delete_inventory_ref_item(uuid, uuid) from public;
revoke all on function public.branch_admin_update_inventory_ref_barcode(uuid, uuid, text) from public;
revoke all on function public.branch_admin_scan_counter_inventory_out(uuid, text, numeric)
  from public, anon, authenticated;
revoke all on function public.branch_admin_scan_counter_inventory_in(uuid, text, numeric)
  from public, anon, authenticated;
grant execute on function public.branch_admin_list_inventory_ref(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_ref_history(uuid, integer, integer, date)
  to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_ref_stock_out_totals(uuid, date)
  to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_ref_stock_out_monthly_totals(uuid, date)
  to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_ref_stock_in_history(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.branch_admin_add_inventory_ref_item(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_delete_inventory_ref_item(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_update_inventory_ref_barcode(uuid, uuid, text) to anon, authenticated;
grant execute on function public.branch_admin_scan_counter_inventory_out(uuid, text, numeric)
  to anon, authenticated;
grant execute on function public.branch_admin_scan_counter_inventory_in(uuid, text, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: branch_request_tafi_stock_availability.sql =====
-- Run after branch_inventory.sql and tafi_admin_stock_in_scans.sql.
begin;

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

revoke all on function public.branch_admin_list_tafi_stock_items(uuid) from public;
grant execute on function public.branch_admin_list_tafi_stock_items(uuid) to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: branch_sales_inventory.sql =====
-- Run after branch_management.sql and branch_inventory.sql.
begin;

create table if not exists public.branch_sales_ingredients (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  branch_inventory_id uuid not null references public.branch_inventory(id) on delete cascade,
  quantity numeric(18, 6) not null check (quantity > 0),
  unit text not null check (nullif(btrim(unit), '') is not null),
  created_at timestamptz not null default now(),
  unique (branch_id, branch_inventory_id),
  unique (id, branch_id)
);

create table if not exists public.branch_sales_recipes (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  name text not null check (nullif(btrim(name), '') is not null),
  value numeric(18, 6) not null check (value > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, branch_id)
);

create unique index if not exists branch_sales_recipes_branch_name_uidx
  on public.branch_sales_recipes (branch_id, lower(name));

create table if not exists public.branch_sales_recipe_ingredients (
  branch_id uuid not null references public.branch(id) on delete cascade,
  recipe_id uuid not null,
  ingredient_id uuid not null,
  quantity numeric(18, 6) not null check (quantity > 0),
  primary key (recipe_id, ingredient_id),
  foreign key (recipe_id, branch_id)
    references public.branch_sales_recipes(id, branch_id) on delete cascade,
  foreign key (ingredient_id, branch_id)
    references public.branch_sales_ingredients(id, branch_id) on delete restrict
);

create table if not exists public.branch_sales_daily_dish_sales (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  recipe_id uuid not null,
  sale_date date not null,
  sales_count integer not null check (sales_count > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, recipe_id, sale_date),
  foreign key (recipe_id, branch_id)
    references public.branch_sales_recipes(id, branch_id) on delete restrict
);

create index if not exists branch_sales_ingredients_branch_idx
  on public.branch_sales_ingredients (branch_id);

create index if not exists branch_sales_recipes_branch_idx
  on public.branch_sales_recipes (branch_id, name);

create index if not exists branch_sales_daily_dish_sales_date_idx
  on public.branch_sales_daily_dish_sales (branch_id, sale_date desc);

update public.branch_sales_ingredients
set unit = 'g'
where unit is distinct from 'g';

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.branch_sales_ingredients'::regclass
      and conname = 'branch_sales_ingredients_grams_check'
  ) then
    alter table public.branch_sales_ingredients
      add constraint branch_sales_ingredients_grams_check
      check (unit = 'g');
  end if;
end;
$$;

alter table public.branch_sales_ingredients enable row level security;
alter table public.branch_sales_recipes enable row level security;
alter table public.branch_sales_recipe_ingredients enable row level security;
alter table public.branch_sales_daily_dish_sales enable row level security;

revoke all on table public.branch_sales_ingredients from public, anon, authenticated;
revoke all on table public.branch_sales_recipes from public, anon, authenticated;
revoke all on table public.branch_sales_recipe_ingredients from public, anon, authenticated;
revoke all on table public.branch_sales_daily_dish_sales from public, anon, authenticated;

create or replace function public.branch_admin_list_sales_ingredients(
  p_session_token uuid
)
returns table (
  ingredient_id uuid,
  branch_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity numeric,
  unit text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select ingredient.id,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         ingredient.quantity,
         ingredient.unit,
         ingredient.created_at
  from public.branch_sales_ingredients as ingredient
  join public.branch_inventory as branch_stock
    on branch_stock.id = ingredient.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where ingredient.branch_id = v_branch_id
  order by coalesce(stock.item_description, branch_stock.local_item_description);
end;
$$;

create or replace function public.branch_admin_create_sales_ingredient(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_quantity numeric,
  p_unit text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_ingredient_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Ingredient quantity must be greater than zero';
  end if;
  if p_unit is null or lower(btrim(p_unit)) not in ('g', 'gram', 'grams') then
    raise exception 'Ingredient amounts must be entered in grams';
  end if;
  if not exists (
    select 1
    from public.branch_inventory as branch_stock
    where branch_stock.id = p_branch_inventory_id
      and branch_stock.branch_id = v_branch_id
  ) then
    raise exception 'Select an item from this branch inventory';
  end if;

  insert into public.branch_sales_ingredients (
    branch_id, branch_inventory_id, quantity, unit
  )
  values (
    v_branch_id, p_branch_inventory_id, p_quantity, 'g'
  )
  returning id into v_ingredient_id;

  return v_ingredient_id;
end;
$$;

create or replace function public.branch_admin_update_sales_ingredient(
  p_session_token uuid,
  p_ingredient_id uuid,
  p_branch_inventory_id uuid,
  p_quantity numeric,
  p_unit text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Ingredient quantity must be greater than zero';
  end if;
  if p_unit is null or lower(btrim(p_unit)) not in ('g', 'gram', 'grams') then
    raise exception 'Ingredient amounts must be entered in grams';
  end if;
  if not exists (
    select 1
    from public.branch_inventory as branch_stock
    where branch_stock.id = p_branch_inventory_id
      and branch_stock.branch_id = v_branch_id
  ) then
    raise exception 'Select an item from this branch inventory';
  end if;

  update public.branch_sales_ingredients
  set branch_inventory_id = p_branch_inventory_id,
      quantity = p_quantity,
      unit = 'g'
  where id = p_ingredient_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Ingredient was not found for this branch';
  end if;

  return p_ingredient_id;
end;
$$;

create or replace function public.branch_admin_delete_sales_ingredient(
  p_session_token uuid,
  p_ingredient_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if exists (
    select 1
    from public.branch_sales_recipe_ingredients as recipe_ingredient
    where recipe_ingredient.ingredient_id = p_ingredient_id
      and recipe_ingredient.branch_id = v_branch_id
  ) then
    raise exception 'Remove this ingredient from its recipes before deleting it';
  end if;

  delete from public.branch_sales_ingredients
  where id = p_ingredient_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Ingredient was not found for this branch';
  end if;
end;
$$;

create or replace function public.branch_admin_list_sales_recipes(
  p_session_token uuid
)
returns table (
  recipe_id uuid,
  name text,
  value numeric,
  ingredients jsonb,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select recipe.id,
         recipe.name,
         recipe.value,
         coalesce(
           jsonb_agg(
             jsonb_build_object(
               'ingredient_id', ingredient.id,
               'branch_inventory_id', branch_stock.id,
               'stock_no', coalesce(stock.stock_no, branch_stock.local_stock_no),
               'item_description', coalesce(stock.item_description, branch_stock.local_item_description),
               'quantity', recipe_ingredient.quantity,
               'unit', ingredient.unit
             )
             order by coalesce(stock.item_description, branch_stock.local_item_description)
           ) filter (where ingredient.id is not null),
           '[]'::jsonb
         ),
         recipe.created_at,
         recipe.updated_at
  from public.branch_sales_recipes as recipe
  left join public.branch_sales_recipe_ingredients as recipe_ingredient
    on recipe_ingredient.recipe_id = recipe.id
   and recipe_ingredient.branch_id = recipe.branch_id
  left join public.branch_sales_ingredients as ingredient
    on ingredient.id = recipe_ingredient.ingredient_id
   and ingredient.branch_id = recipe.branch_id
  left join public.branch_inventory as branch_stock
    on branch_stock.id = ingredient.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where recipe.branch_id = v_branch_id
  group by recipe.id, recipe.name, recipe.value, recipe.created_at, recipe.updated_at
  order by recipe.name;
end;
$$;

create or replace function public.branch_admin_save_sales_recipe(
  p_session_token uuid,
  p_recipe_id uuid,
  p_name text,
  p_value numeric,
  p_ingredients jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_recipe_id uuid;
  v_ingredient_count integer;
  v_distinct_ingredient_count integer;
  v_owned_ingredient_count integer;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'Recipe name is required';
  end if;
  if p_value is null or p_value <= 0 then
    raise exception 'Recipe value must be greater than zero';
  end if;
  if p_ingredients is null
    or jsonb_typeof(p_ingredients) is distinct from 'array' then
    raise exception 'Select at least one ingredient for this recipe';
  end if;
  if jsonb_array_length(p_ingredients) = 0 then
    raise exception 'Select at least one ingredient for this recipe';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric)
    where selected.ingredient_id is null
      or selected.quantity is null
      or selected.quantity <= 0
  ) then
    raise exception 'Each recipe ingredient must have a valid quantity greater than zero';
  end if;

  select count(*), count(distinct selected.ingredient_id)
  into v_ingredient_count, v_distinct_ingredient_count
  from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric);

  if v_ingredient_count <> v_distinct_ingredient_count then
    raise exception 'An ingredient can only be added once to each recipe';
  end if;

  select count(*)
  into v_owned_ingredient_count
  from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric)
  join public.branch_sales_ingredients as ingredient
    on ingredient.id = selected.ingredient_id
   and ingredient.branch_id = v_branch_id;

  if v_owned_ingredient_count <> v_ingredient_count then
    raise exception 'One or more selected ingredients do not belong to this branch';
  end if;

  if p_recipe_id is null then
    insert into public.branch_sales_recipes (branch_id, name, value)
    values (v_branch_id, btrim(p_name), p_value)
    returning id into v_recipe_id;
  else
    update public.branch_sales_recipes
    set name = btrim(p_name),
        value = p_value,
        updated_at = now()
    where id = p_recipe_id
      and branch_id = v_branch_id
    returning id into v_recipe_id;

    if not found then
      raise exception 'Recipe was not found for this branch';
    end if;

    delete from public.branch_sales_recipe_ingredients
    where recipe_id = v_recipe_id
      and branch_id = v_branch_id;
  end if;

  insert into public.branch_sales_recipe_ingredients (
    branch_id, recipe_id, ingredient_id, quantity
  )
  select v_branch_id, v_recipe_id, selected.ingredient_id, selected.quantity
  from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric);

  return v_recipe_id;
end;
$$;

create or replace function public.branch_admin_delete_sales_recipe(
  p_session_token uuid,
  p_recipe_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if exists (
    select 1
    from public.branch_sales_daily_dish_sales as daily_sale
    where daily_sale.recipe_id = p_recipe_id
      and daily_sale.branch_id = v_branch_id
  ) then
    raise exception 'Delete this recipe''s daily sales records before deleting the recipe';
  end if;

  delete from public.branch_sales_recipes
  where id = p_recipe_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Recipe was not found for this branch';
  end if;
end;
$$;

create or replace function public.branch_admin_list_daily_dish_sales(
  p_session_token uuid,
  p_sale_date date
)
returns table (
  sale_id uuid,
  recipe_id uuid,
  recipe_name text,
  sales_count integer,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_sale_date is null then
    raise exception 'Sales date is required';
  end if;

  return query
  select daily_sale.id,
         recipe.id,
         recipe.name,
         daily_sale.sales_count,
         daily_sale.updated_at
  from public.branch_sales_daily_dish_sales as daily_sale
  join public.branch_sales_recipes as recipe
    on recipe.id = daily_sale.recipe_id
   and recipe.branch_id = daily_sale.branch_id
  where daily_sale.branch_id = v_branch_id
    and daily_sale.sale_date = p_sale_date
  order by recipe.name;
end;
$$;

create or replace function public.branch_admin_list_daily_ingredient_usage(
  p_session_token uuid,
  p_sale_date date
)
returns table (
  ingredient_id uuid,
  stock_no text,
  item_description text,
  stock_quantity_grams numeric,
  used_quantity_grams numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_sale_date is null then
    raise exception 'Sales date is required';
  end if;

  return query
  select ingredient.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         ingredient.quantity,
         coalesce(sum(recipe_ingredient.quantity * daily_sale.sales_count), 0::numeric)
  from public.branch_sales_ingredients as ingredient
  join public.branch_inventory as branch_stock
    on branch_stock.id = ingredient.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.branch_sales_recipe_ingredients as recipe_ingredient
    on recipe_ingredient.ingredient_id = ingredient.id
   and recipe_ingredient.branch_id = ingredient.branch_id
  left join public.branch_sales_daily_dish_sales as daily_sale
    on daily_sale.recipe_id = recipe_ingredient.recipe_id
   and daily_sale.branch_id = recipe_ingredient.branch_id
   and daily_sale.sale_date = p_sale_date
  where ingredient.branch_id = v_branch_id
  group by ingredient.id,
           stock.stock_no,
           branch_stock.local_stock_no,
           stock.item_description,
           branch_stock.local_item_description,
           ingredient.quantity
  order by coalesce(stock.item_description, branch_stock.local_item_description);
end;
$$;

create or replace function public.branch_admin_save_daily_dish_sales(
  p_session_token uuid,
  p_sale_date date,
  p_recipe_id uuid,
  p_sales_count integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_sale_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_sale_date is null then
    raise exception 'Sales date is required';
  end if;
  if p_sales_count is null or p_sales_count < 1 then
    raise exception 'Dish sales count must be a whole number greater than zero';
  end if;
  if not exists (
    select 1
    from public.branch_sales_recipes as recipe
    where recipe.id = p_recipe_id
      and recipe.branch_id = v_branch_id
  ) then
    raise exception 'Select a recipe belonging to this branch';
  end if;

  insert into public.branch_sales_daily_dish_sales (
    branch_id, recipe_id, sale_date, sales_count
  )
  values (
    v_branch_id, p_recipe_id, p_sale_date, p_sales_count
  )
  on conflict (branch_id, recipe_id, sale_date)
  do update set sales_count = excluded.sales_count,
                updated_at = now()
  returning id into v_sale_id;

  return v_sale_id;
end;
$$;

create or replace function public.branch_admin_delete_daily_dish_sales(
  p_session_token uuid,
  p_sale_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  delete from public.branch_sales_daily_dish_sales
  where id = p_sale_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Daily dish sales record was not found for this branch';
  end if;
end;
$$;

revoke all on function public.branch_admin_list_sales_ingredients(uuid) from public;
revoke all on function public.branch_admin_create_sales_ingredient(uuid, uuid, numeric, text) from public;
revoke all on function public.branch_admin_update_sales_ingredient(uuid, uuid, uuid, numeric, text) from public;
revoke all on function public.branch_admin_delete_sales_ingredient(uuid, uuid) from public;
revoke all on function public.branch_admin_list_sales_recipes(uuid) from public;
revoke all on function public.branch_admin_save_sales_recipe(uuid, uuid, text, numeric, jsonb) from public;
revoke all on function public.branch_admin_delete_sales_recipe(uuid, uuid) from public;
revoke all on function public.branch_admin_list_daily_dish_sales(uuid, date) from public;
revoke all on function public.branch_admin_list_daily_ingredient_usage(uuid, date) from public;
revoke all on function public.branch_admin_save_daily_dish_sales(uuid, date, uuid, integer) from public;
revoke all on function public.branch_admin_delete_daily_dish_sales(uuid, uuid) from public;

grant execute on function public.branch_admin_list_sales_ingredients(uuid) to anon, authenticated;
grant execute on function public.branch_admin_create_sales_ingredient(uuid, uuid, numeric, text) to anon, authenticated;
grant execute on function public.branch_admin_update_sales_ingredient(uuid, uuid, uuid, numeric, text) to anon, authenticated;
grant execute on function public.branch_admin_delete_sales_ingredient(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_sales_recipes(uuid) to anon, authenticated;
grant execute on function public.branch_admin_save_sales_recipe(uuid, uuid, text, numeric, jsonb) to anon, authenticated;
grant execute on function public.branch_admin_delete_sales_recipe(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_daily_dish_sales(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_list_daily_ingredient_usage(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_save_daily_dish_sales(uuid, date, uuid, integer) to anon, authenticated;
grant execute on function public.branch_admin_delete_daily_dish_sales(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: branch_stock_requests.sql =====
-- Run after branch_management.sql, tafi_stock_inventory.sql, and branch_inventory.sql.
begin;

create table if not exists public.branch_stock_requests (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete restrict,
  stock_inventory_id uuid not null
    references public.tafi_stock_inventory(id) on delete restrict,
  quantity_requested numeric(14, 3) not null check (quantity_requested > 0),
  created_at timestamptz not null default now()
);

create index if not exists branch_stock_requests_branch_created_idx
  on public.branch_stock_requests (branch_id, created_at desc);

alter table public.branch_stock_requests enable row level security;
revoke all on table public.branch_stock_requests from public, anon, authenticated;

create or replace function public.branch_admin_list_stock_requests(
  p_session_token uuid
)
returns table (
  request_id uuid,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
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
  select request.id,
         stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         request.quantity_requested,
         request.created_at
  from public.branch_stock_requests as request
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  where request.branch_id = v_branch_id
  order by request.created_at desc;
end;
$$;

create or replace function public.branch_admin_create_stock_request(
  p_session_token uuid,
  p_stock_inventory_id uuid,
  p_quantity_requested numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_request_id uuid;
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

  if p_quantity_requested is null
    or p_quantity_requested <= 0
    or p_quantity_requested <> trunc(p_quantity_requested) then
    raise exception 'Requested quantity must be a whole number greater than zero';
  end if;

  insert into public.branch_stock_requests (
    branch_id,
    stock_inventory_id,
    quantity_requested
  )
  values (
    v_branch_id,
    p_stock_inventory_id,
    p_quantity_requested
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

create or replace function public.tafi_admin_list_stock_requests(
  p_session_token uuid
)
returns table (
  request_id uuid,
  branch_name text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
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
  select request.id,
         branch.name,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         request.quantity_requested,
         request.created_at
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  order by request.created_at desc;
end;
$$;

revoke all on function public.branch_admin_list_stock_requests(uuid) from public;
revoke all on function public.branch_admin_create_stock_request(uuid, uuid, numeric) from public;
revoke all on function public.tafi_admin_list_stock_requests(uuid) from public;

grant execute on function public.branch_admin_list_stock_requests(uuid) to anon, authenticated;
grant execute on function public.branch_admin_create_stock_request(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_requests(uuid) to anon, authenticated;

commit;
