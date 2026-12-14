-- TAFI SYSTEM SUPABASE SCHEMA - PART 24 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: tafi_admin_stock_in_scan_unit_price.sql =====
-- Run after tafi_admin_stock_in_scan_total_price_editable.sql and
-- tafi_stock_records_total_price.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null
    or to_regprocedure('public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric)') is null
    or to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null
    or to_regprocedure('public.accountant_list_tafi_barcode_inventory(uuid)') is null then
    raise exception 'Install TAFI barcode inventory and stock-record price migrations first.';
  end if;
end;
$$;

drop function if exists public.tafi_admin_list_stock_in_scans(uuid);
drop function if exists public.accountant_list_tafi_barcode_inventory(uuid);
drop function if exists public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric);

alter table public.tafi_admin_stock_in_scans
  add column price_migration numeric;

update public.tafi_admin_stock_in_scans
set price_migration = price;

alter table public.tafi_admin_stock_in_scans
  drop constraint if exists tafi_admin_stock_in_scans_total_price_nonnegative;

alter table public.tafi_admin_stock_in_scans
  drop column price;

alter table public.tafi_admin_stock_in_scans
  drop column total_price;

alter table public.tafi_admin_stock_in_scans
  rename column price_migration to price;

alter table public.tafi_admin_stock_in_scans
  add constraint tafi_admin_stock_in_scans_price_nonnegative
  check (price is null or price >= 0);

alter table public.tafi_admin_stock_in_scans
  add column total_price numeric
  generated always as (round(price * scan_count, 2)) stored;

create function public.tafi_admin_list_stock_in_scans(
  p_session_token uuid
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  price numeric,
  total_price numeric,
  scan_count bigint,
  needs_stock_selection boolean,
  updated_at timestamptz,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  return query
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.price,
         saved.total_price,
         saved.scan_count,
         false,
         saved.updated_at,
         saved.created_at
  from public.tafi_admin_stock_in_scans as saved
  order by saved.stock_no, saved.barcode;
end;
$$;

create function public.accountant_list_tafi_barcode_inventory(
  p_session_token uuid
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  price numeric,
  total_price numeric,
  scan_count bigint,
  created_at timestamptz,
  updated_at timestamptz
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
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.price,
         saved.total_price,
         saved.scan_count,
         saved.created_at,
         saved.updated_at
  from public.tafi_admin_stock_in_scans as saved
  order by saved.stock_no, saved.barcode;
end;
$$;

create function public.tafi_admin_update_stock_in_scan_total_price(
  p_session_token uuid,
  p_barcode text,
  p_total_price numeric
)
returns table (
  barcode text,
  total_price numeric,
  price numeric
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_barcode_result text;
  v_total_price_result numeric;
  v_price_result numeric;
  v_scan_count bigint;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  if v_barcode is null then
    raise exception 'A barcode is required.';
  end if;

  if p_total_price is not null and (
    p_total_price < 0
    or p_total_price > 99999999999999999999999999999.99
    or p_total_price <> round(p_total_price, 2)
  ) then
    raise exception 'Total price must be zero or greater and have no more than two decimal places.';
  end if;

  select saved.scan_count
  into v_scan_count
  from public.tafi_admin_stock_in_scans as saved
  where saved.barcode = v_barcode
  for update;

  if not found then
    raise exception 'The barcode was not found in Barcode Inventory.';
  end if;

  if p_total_price is not null and v_scan_count = 0 then
    raise exception 'Stock in at least one item before setting its total price.';
  end if;

  v_price_result := case
    when p_total_price is null then null
    else p_total_price / v_scan_count
  end;

  update public.tafi_admin_stock_in_scans as saved
  set price = v_price_result,
      updated_at = now()
  where saved.barcode = v_barcode
  returning saved.barcode, saved.total_price, saved.price
  into v_barcode_result, v_total_price_result, v_price_result;

  update public.stock_in_records as saved
  set price = v_price_result
  where saved.barcode = v_barcode_result
    and saved.price is distinct from v_price_result;

  update public.stock_out_records as saved
  set price = v_price_result
  where saved.barcode = v_barcode_result
    and saved.price is distinct from v_price_result;

  return query
  select v_barcode_result, v_total_price_result, v_price_result;
end;
$$;

revoke all on function public.tafi_admin_list_stock_in_scans(uuid)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_barcode_inventory(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_stock_in_scans(uuid)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_barcode_inventory(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_stock_inventory_reorder_level.sql =====
-- Run after tafi_stock_inventory_barcode_balance.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Run the TAFI stock inventory and TAFI Admin session migrations first.';
  end if;

  if to_regprocedure('public.tafi_admin_list_stock_inventory(uuid)') is null then
    raise exception 'Run tafi_stock_inventory_barcode_balance.sql before this migration.';
  end if;
end;
$$;

alter table public.tafi_stock_inventory
  add column if not exists re_order_level numeric(14, 3) not null default 0;

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.tafi_stock_inventory'::regclass
      and conname = 'tafi_stock_inventory_re_order_level_nonnegative'
  ) then
    alter table public.tafi_stock_inventory
      add constraint tafi_stock_inventory_re_order_level_nonnegative
      check (re_order_level >= 0);
  end if;
end;
$$;

drop function public.tafi_admin_list_stock_inventory(uuid);
create function public.tafi_admin_list_stock_inventory(p_session_token uuid)
returns table (
  stock_inventory_id uuid,
  inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric,
  re_order_level numeric,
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
  select stock.id,
         stock.inventory_id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         inventory.category,
         stock.available,
         stock.re_order_level,
         stock.created_at
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by inventory.stock_no, stock.created_at desc;
end;
$$;

create or replace function public.tafi_admin_update_stock_inventory_re_order_level(
  p_session_token uuid,
  p_stock_inventory_id uuid,
  p_re_order_level numeric
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_re_order_level numeric;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_stock_inventory_id is null then
    raise exception 'A TAFI stock item is required.';
  end if;

  if p_re_order_level is null
    or p_re_order_level < 0
    or p_re_order_level > 99999999999.999
    or p_re_order_level <> round(p_re_order_level, 3) then
    raise exception 'Re-order level must be between 0 and 99,999,999,999.999 with no more than three decimal places.';
  end if;

  update public.tafi_stock_inventory as stock
  set re_order_level = p_re_order_level
  where stock.id = p_stock_inventory_id
  returning stock.re_order_level into v_re_order_level;

  if not found then
    raise exception 'The selected TAFI stock item no longer exists.';
  end if;

  return v_re_order_level;
end;
$$;

revoke all on function public.tafi_admin_list_stock_inventory(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_stock_inventory_re_order_level(uuid, uuid, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_stock_inventory(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_stock_inventory_re_order_level(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_stock_request_preparation.sql =====
-- Run after branch_stock_requests.sql, branch_stock_request_batches.sql,
-- stock_request_delivery_receipt.sql, tafi_stock_inventory_barcode_balance.sql,
-- tafi_admin_stock_in_scan_price.sql, tafi_admin_stock_out_records.sql, and
-- the TAFI Admin session migration.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.inventory_information') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.stock_out_records') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Install the TAFI stock request, barcode inventory, stock-out, and session migrations first.';
  end if;
end;
$$;

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_attribute
    where attrelid = 'public.tafi_admin_stock_in_scans'::regclass
      and attname = 'price'
      and not attisdropped
  ) then
    raise exception 'Run tafi_admin_stock_in_scan_price.sql before this migration.';
  end if;
end;
$$;

create table if not exists public.tafi_stock_request_preparations (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete restrict,
  request_date date not null,
  status text not null default 'preparing'
    check (status in ('preparing', 'delivered')),
  started_by_tafi_admin_id uuid not null
    references public.tafi_admin(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  delivered_at timestamptz
);

alter table public.tafi_stock_request_preparations enable row level security;
revoke all on table public.tafi_stock_request_preparations from public, anon, authenticated;

alter table public.branch_stock_requests
  add column if not exists preparation_id uuid
    references public.tafi_stock_request_preparations(id) on delete restrict;

create index if not exists branch_stock_requests_preparation_idx
  on public.branch_stock_requests (preparation_id, stock_inventory_id);

create table if not exists public.tafi_stock_request_preparation_items (
  id uuid primary key default gen_random_uuid(),
  preparation_id uuid not null
    references public.tafi_stock_request_preparations(id) on delete restrict,
  stock_inventory_id uuid not null
    references public.tafi_stock_inventory(id) on delete restrict,
  barcode text not null,
  stock_no text not null,
  category text,
  item_description text not null,
  unit_of_measure text not null,
  quantity bigint not null check (quantity > 0),
  unit_price numeric(12, 2) check (unit_price is null or unit_price >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (preparation_id, barcode)
);

create index if not exists tafi_stock_request_preparation_items_prep_idx
  on public.tafi_stock_request_preparation_items
    (preparation_id, stock_inventory_id, barcode);

alter table public.tafi_stock_request_preparation_items enable row level security;
revoke all on table public.tafi_stock_request_preparation_items from public, anon, authenticated;

alter table public.branch_stock_requests
  drop constraint if exists branch_stock_requests_status_check,
  add constraint branch_stock_requests_status_check
    check (status in ('pending', 'preparing', 'delivered', 'received'));

alter table public.branch_stock_requests
  drop constraint if exists branch_stock_requests_delivery_receipt_check,
  add constraint branch_stock_requests_delivery_receipt_check
    check (
      (status = 'pending'
        and preparation_id is null
        and quantity_delivered is null
        and delivered_at is null
        and delivered_by_tafi_admin_id is null
        and quantity_received is null
        and received_at is null
        and received_by_branch_admin_id is null)
      or (status = 'preparing'
        and preparation_id is not null
        and quantity_delivered is null
        and delivered_at is null
        and delivered_by_tafi_admin_id is null
        and quantity_received is null
        and received_at is null
        and received_by_branch_admin_id is null)
      or (status = 'delivered'
        and quantity_delivered > 0
        and quantity_delivered <= quantity_requested
        and delivered_at is not null
        and delivered_by_tafi_admin_id is not null
        and quantity_received is null
        and received_at is null
        and received_by_branch_admin_id is null)
      or (status = 'received'
        and quantity_delivered > 0
        and quantity_delivered <= quantity_requested
        and delivered_at is not null
        and delivered_by_tafi_admin_id is not null
        and quantity_received >= 0
        and quantity_received <= quantity_delivered
        and received_at is not null
        and received_by_branch_admin_id is not null)
    );

drop function if exists public.tafi_admin_list_stock_requests(uuid);
create function public.tafi_admin_list_stock_requests(
  p_session_token uuid
)
returns table (
  request_id uuid,
  request_group_id uuid,
  branch_id uuid,
  branch_name text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
  current_available numeric,
  status text,
  quantity_delivered numeric,
  quantity_received numeric,
  received_at timestamptz,
  created_at timestamptz,
  preparation_id uuid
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
         request.request_group_id,
         request.branch_id,
         branch.name,
         stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         request.quantity_requested,
         stock.available,
         request.status,
         request.quantity_delivered,
         request.quantity_received,
         request.received_at,
         request.created_at,
         request.preparation_id
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  order by request.created_at desc, request.request_group_id;
end;
$$;

create or replace function public.tafi_admin_start_stock_request_preparation(
  p_session_token uuid,
  p_request_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_preparation_id uuid;
  v_request_count integer;
  v_branch_count integer;
  v_request_date_count integer;
  v_branch_id uuid;
  v_request_date date;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_request_ids is null or cardinality(p_request_ids) = 0 then
    raise exception 'At least one stock request is required';
  end if;

  perform request.id
  from public.branch_stock_requests as request
  where request.id = any(p_request_ids)
  order by request.id
  for update;

  select count(*)::integer,
         count(distinct request.branch_id)::integer,
         count(distinct (request.created_at at time zone 'Asia/Manila')::date)::integer,
         (array_agg(request.branch_id))[1],
         min((request.created_at at time zone 'Asia/Manila')::date)
  into v_request_count, v_branch_count, v_request_date_count,
       v_branch_id, v_request_date
  from public.branch_stock_requests as request
  where request.id = any(p_request_ids);

  if v_request_count <> cardinality(p_request_ids) then
    raise exception 'One or more stock requests are missing or duplicated';
  end if;
  if v_branch_count <> 1 or v_request_date_count <> 1 then
    raise exception 'Requests must belong to the same branch and request date';
  end if;
  if exists (
    select 1
    from public.branch_stock_requests as request
    where request.id = any(p_request_ids)
      and (request.status <> 'pending' or request.preparation_id is not null)
  ) then
    raise exception 'Only unprepared pending requests can be prepared';
  end if;

  insert into public.tafi_stock_request_preparations (
    branch_id,
    request_date,
    started_by_tafi_admin_id
  )
  values (v_branch_id, v_request_date, v_tafi_admin_id)
  returning id into v_preparation_id;

  update public.branch_stock_requests
  set status = 'preparing',
      preparation_id = v_preparation_id
  where id = any(p_request_ids);

  return v_preparation_id;
end;
$$;

create or replace function public.tafi_admin_lookup_stock_request_barcode(
  p_session_token uuid,
  p_preparation_id uuid,
  p_barcode text
)
returns table (
  barcode text,
  stock_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  price numeric,
  barcode_available bigint
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if v_barcode is null then
    raise exception 'A barcode is required.';
  end if;

  perform 1
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
    and preparation.status = 'preparing'
  for update;
  if not found then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  return query
  select saved.barcode,
         stock.id,
         stock.stock_no,
         inventory.category,
         stock.item_description,
         stock.unit_of_measure,
         saved.price,
         saved.scan_count
  from public.tafi_admin_stock_in_scans as saved
  join public.tafi_stock_inventory as stock
    on stock.stock_no = saved.stock_no
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where saved.barcode = v_barcode
    and saved.scan_count > 0
    and exists (
      select 1
      from public.branch_stock_requests as request
      where request.preparation_id = p_preparation_id
        and request.stock_inventory_id = stock.id
    );

  if not found then
    raise exception 'This barcode has no remaining stock or is not part of this request.';
  end if;
end;
$$;

create or replace function public.tafi_admin_save_stock_request_preparation_item(
  p_session_token uuid,
  p_preparation_id uuid,
  p_barcode text,
  p_quantity bigint,
  p_unit_price numeric default null
)
returns table (
  item_id uuid,
  barcode text,
  stock_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  quantity bigint,
  unit_price numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_scan record;
  v_requested numeric;
  v_other_prepared numeric;
  v_item_id uuid;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Prepared quantity must be a whole number greater than zero.';
  end if;
  if p_unit_price is not null and (
    p_unit_price < 0
    or p_unit_price > 9999999999.99
    or p_unit_price <> round(p_unit_price, 2)
  ) then
    raise exception 'Unit price must be zero or greater and have no more than two decimal places.';
  end if;
  if v_barcode is null then
    raise exception 'A barcode is required.';
  end if;

  perform 1
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
    and preparation.status = 'preparing'
  for update;
  if not found then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.scan_count,
         stock.id as stock_inventory_id,
         inventory.category
  into v_scan
  from public.tafi_admin_stock_in_scans as saved
  join public.tafi_stock_inventory as stock
    on stock.stock_no = saved.stock_no
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where saved.barcode = v_barcode
  for update of saved;

  if not found then
    raise exception 'This barcode is not in TAFI Barcode Inventory.';
  end if;
  if v_scan.scan_count < p_quantity then
    raise exception 'Prepared quantity exceeds the remaining quantity for this barcode.';
  end if;
  if not exists (
    select 1
    from public.branch_stock_requests as request
    where request.preparation_id = p_preparation_id
      and request.stock_inventory_id = v_scan.stock_inventory_id
  ) then
    raise exception 'This item is not part of the selected stock request.';
  end if;

  select coalesce(sum(request.quantity_requested), 0)
  into v_requested
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.stock_inventory_id = v_scan.stock_inventory_id;

  select coalesce(sum(item.quantity), 0)
  into v_other_prepared
  from public.tafi_stock_request_preparation_items as item
  where item.preparation_id = p_preparation_id
    and item.stock_inventory_id = v_scan.stock_inventory_id
    and item.barcode <> v_barcode;

  if v_other_prepared + p_quantity > v_requested then
    raise exception 'Prepared quantity cannot exceed the requested quantity for this item.';
  end if;

  insert into public.tafi_stock_request_preparation_items as item (
    preparation_id,
    stock_inventory_id,
    barcode,
    stock_no,
    category,
    item_description,
    unit_of_measure,
    quantity,
    unit_price
  )
  values (
    p_preparation_id,
    v_scan.stock_inventory_id,
    v_scan.barcode,
    v_scan.stock_no,
    v_scan.category,
    v_scan.item_description,
    v_scan.unit_of_measure,
    p_quantity,
    p_unit_price
  )
  on conflict (preparation_id, barcode) do update
  set stock_inventory_id = excluded.stock_inventory_id,
      stock_no = excluded.stock_no,
      category = excluded.category,
      item_description = excluded.item_description,
      unit_of_measure = excluded.unit_of_measure,
      quantity = excluded.quantity,
      unit_price = excluded.unit_price,
      updated_at = now()
  returning item.id into v_item_id;

  return query
  select item.id,
         item.barcode,
         item.stock_inventory_id,
         item.stock_no,
         item.category,
         item.item_description,
         item.unit_of_measure,
         item.quantity,
         item.unit_price
  from public.tafi_stock_request_preparation_items as item
  where item.id = v_item_id;
end;
$$;

create or replace function public.tafi_admin_delete_stock_request_preparation_item(
  p_session_token uuid,
  p_preparation_id uuid,
  p_item_id uuid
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
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  perform 1
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
    and preparation.status = 'preparing'
  for update;
  if not found then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  delete from public.tafi_stock_request_preparation_items as item
  where item.id = p_item_id
    and item.preparation_id = p_preparation_id;

  if not found then
    raise exception 'The prepared item was not found.';
  end if;
  return true;
end;
$$;

create or replace function public.tafi_admin_clear_stock_request_preparation_items(
  p_session_token uuid,
  p_preparation_id uuid
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deleted_count integer;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  perform 1
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
    and preparation.status = 'preparing'
  for update;
  if not found then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  delete from public.tafi_stock_request_preparation_items as item
  where item.preparation_id = p_preparation_id;
  get diagnostics v_deleted_count = row_count;

  update public.tafi_stock_request_preparations as preparation
  set updated_at = now()
  where preparation.id = p_preparation_id;

  return v_deleted_count;
end;
$$;

create or replace function public.tafi_admin_list_stock_request_preparation_items(
  p_session_token uuid,
  p_preparation_id uuid
)
returns table (
  item_id uuid,
  barcode text,
  stock_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  quantity bigint,
  unit_price numeric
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

  if not exists (
    select 1
    from public.tafi_stock_request_preparations as preparation
    where preparation.id = p_preparation_id
  ) then
    raise exception 'Stock request preparation was not found.';
  end if;

  return query
  select item.id,
         item.barcode,
         item.stock_inventory_id,
         item.stock_no,
         item.category,
         item.item_description,
         item.unit_of_measure,
         item.quantity,
         item.unit_price
  from public.tafi_stock_request_preparation_items as item
  where item.preparation_id = p_preparation_id
  order by item.stock_no, item.barcode;
end;
$$;

drop function if exists public.tafi_admin_auto_prepare_stock_request(uuid, uuid);

create or replace function public.tafi_admin_auto_prepare_stock_request(
  p_session_token uuid,
  p_preparation_id uuid,
  p_excluded_stock_inventory_ids uuid[] default array[]::uuid[]
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_preparation public.tafi_stock_request_preparations%rowtype;
  v_request_count integer;
  v_stock record;
  v_barcode record;
  v_prepared numeric;
  v_available numeric;
  v_remaining numeric;
  v_barcode_reserved bigint;
  v_barcode_available bigint;
  v_quantity bigint;
  v_shortages text := '';
  v_invalid_prepared_lines text;
  v_added_lines integer := 0;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  select preparation.*
  into v_preparation
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
  for update;
  if not found or v_preparation.status <> 'preparing' then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  perform request.id
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
  order by request.stock_inventory_id, request.id
  for update;

  select count(*)::integer
  into v_request_count
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.status = 'preparing';
  if v_request_count = 0 then
    raise exception 'There are no pending requests in this preparation.';
  end if;

  perform saved.barcode
  from public.tafi_admin_stock_in_scans as saved
  where exists (
    select 1
    from public.branch_stock_requests as request
    join public.tafi_stock_inventory as stock
      on stock.id = request.stock_inventory_id
    where request.preparation_id = p_preparation_id
      and request.status = 'preparing'
      and stock.stock_no = saved.stock_no
      and stock.item_description = saved.item_description
      and stock.unit_of_measure = saved.unit_of_measure
  )
  order by saved.stock_no, saved.barcode
  for update of saved;

  select string_agg(
    format(
      'stock no. %s, barcode %s (prepared %s, available %s)',
      item.stock_no,
      item.barcode,
      item.quantity,
      coalesce(saved.scan_count, 0)
    ),
    '; ' order by item.stock_no, item.barcode
  )
  into v_invalid_prepared_lines
  from public.tafi_stock_request_preparation_items as item
  left join public.tafi_admin_stock_in_scans as saved
    on saved.barcode = item.barcode
  left join public.tafi_stock_inventory as stock
    on stock.id = item.stock_inventory_id
  where item.preparation_id = p_preparation_id
    and (
      saved.barcode is null
      or saved.stock_no is distinct from item.stock_no
      or stock.stock_no is distinct from item.stock_no
      or stock.item_description is distinct from item.item_description
      or stock.unit_of_measure is distinct from item.unit_of_measure
      or saved.item_description is distinct from item.item_description
      or saved.unit_of_measure is distinct from item.unit_of_measure
      or saved.scan_count < item.quantity
    );

  if v_invalid_prepared_lines is not null then
    raise exception 'Prepared barcode line(s) are invalid or exceed current barcode balance: %. Remove or replace the affected line(s) before auto-preparing.', v_invalid_prepared_lines;
  end if;

  for v_stock in
    select request.stock_inventory_id,
           stock.stock_no,
           stock.item_description,
           stock.unit_of_measure,
           sum(request.quantity_requested)::numeric as requested_quantity
    from public.branch_stock_requests as request
    join public.tafi_stock_inventory as stock
      on stock.id = request.stock_inventory_id
    where request.preparation_id = p_preparation_id
      and request.status = 'preparing'
    group by request.stock_inventory_id, stock.stock_no,
             stock.item_description, stock.unit_of_measure
    order by stock.stock_no, request.stock_inventory_id
  loop
    if v_stock.stock_inventory_id = any(
      coalesce(p_excluded_stock_inventory_ids, array[]::uuid[])
    ) then
      continue;
    end if;

    if v_stock.requested_quantity <> trunc(v_stock.requested_quantity) then
      raise exception 'Requested quantity for stock no. % is not a whole number.', v_stock.stock_no;
    end if;

    select coalesce(sum(item.quantity), 0)::numeric
    into v_prepared
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = p_preparation_id
      and item.stock_inventory_id = v_stock.stock_inventory_id;

    if v_prepared > v_stock.requested_quantity then
      raise exception 'Prepared quantity already exceeds the request for stock no. %.', v_stock.stock_no;
    end if;

    v_remaining := v_stock.requested_quantity - v_prepared;
    select coalesce(sum(saved.scan_count), 0)::numeric
    into v_available
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock.stock_no
      and saved.item_description = v_stock.item_description
      and saved.unit_of_measure = v_stock.unit_of_measure;

    if v_available - v_prepared < v_remaining then
      v_shortages := concat_ws(
        '; ',
        nullif(v_shortages, ''),
        format(
          '%s (need %s more, available %s)',
          v_stock.stock_no,
          v_remaining,
          greatest(v_available - v_prepared, 0)
        )
      );
    end if;
  end loop;

  if v_shortages <> '' then
    raise exception 'Insufficient barcode inventory: %.', v_shortages;
  end if;

  update public.tafi_stock_request_preparation_items as item
  set unit_price = saved.price,
      updated_at = now()
  from public.tafi_admin_stock_in_scans as saved
  where item.preparation_id = p_preparation_id
    and item.barcode = saved.barcode
    and saved.price is not null
    and item.unit_price is distinct from saved.price;

  for v_stock in
    select request.stock_inventory_id,
           stock.stock_no,
           sum(request.quantity_requested)::numeric as requested_quantity
    from public.branch_stock_requests as request
    join public.tafi_stock_inventory as stock
      on stock.id = request.stock_inventory_id
    where request.preparation_id = p_preparation_id
      and request.status = 'preparing'
    group by request.stock_inventory_id, stock.stock_no
    order by stock.stock_no, request.stock_inventory_id
  loop
    if v_stock.stock_inventory_id = any(
      coalesce(p_excluded_stock_inventory_ids, array[]::uuid[])
    ) then
      continue;
    end if;

    select coalesce(sum(item.quantity), 0)::numeric
    into v_prepared
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = p_preparation_id
      and item.stock_inventory_id = v_stock.stock_inventory_id;
    v_remaining := v_stock.requested_quantity - v_prepared;

    if v_remaining = 0 then
      continue;
    end if;

    for v_barcode in
      select saved.barcode,
             saved.scan_count,
             saved.price,
             inventory.category,
             stock.item_description,
             stock.unit_of_measure
      from public.tafi_admin_stock_in_scans as saved
      join public.tafi_stock_inventory as stock
        on stock.id = v_stock.stock_inventory_id
        and stock.stock_no = saved.stock_no
        and stock.item_description = saved.item_description
        and stock.unit_of_measure = saved.unit_of_measure
      join public.inventory_information as inventory
        on inventory.id = stock.inventory_id
      where saved.scan_count > 0
      order by saved.barcode
      for update of saved
    loop
      select coalesce(sum(item.quantity), 0)::bigint
      into v_barcode_reserved
      from public.tafi_stock_request_preparation_items as item
      where item.preparation_id = p_preparation_id
        and item.barcode = v_barcode.barcode;

      v_barcode_available := v_barcode.scan_count - v_barcode_reserved;
      if v_barcode_available <= 0 then
        continue;
      end if;

      v_quantity := least(v_remaining, v_barcode_available)::bigint;
      insert into public.tafi_stock_request_preparation_items as item (
        preparation_id,
        stock_inventory_id,
        barcode,
        stock_no,
        category,
        item_description,
        unit_of_measure,
        quantity,
        unit_price
      )
      values (
        p_preparation_id,
        v_stock.stock_inventory_id,
        v_barcode.barcode,
        v_stock.stock_no,
        v_barcode.category,
        v_barcode.item_description,
        v_barcode.unit_of_measure,
        v_quantity,
        v_barcode.price
      )
      on conflict (preparation_id, barcode) do update
      set quantity = item.quantity + excluded.quantity,
          unit_price = coalesce(item.unit_price, excluded.unit_price),
          updated_at = now();

      v_remaining := v_remaining - v_quantity;
      v_added_lines := v_added_lines + 1;
      exit when v_remaining = 0;
    end loop;
  end loop;

  return v_added_lines;
end;
$$;

create or replace function public.tafi_admin_list_stock_request_preparation_history(
  p_session_token uuid
)
returns table (
  preparation_id uuid,
  branch_name text,
  request_date date,
  status text,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  quantity bigint,
  unit_price numeric,
  barcode text,
  delivered_at timestamptz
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
  select preparation.id,
         branch.name,
         preparation.request_date,
         preparation.status,
         item.stock_no,
         item.category,
         item.item_description,
         item.unit_of_measure,
         item.quantity,
         item.unit_price,
         item.barcode,
         preparation.delivered_at
  from public.tafi_stock_request_preparations as preparation
  join public.branch as branch
    on branch.id = preparation.branch_id
  join public.tafi_stock_request_preparation_items as item
    on item.preparation_id = preparation.id
  where preparation.status = 'delivered'
  order by preparation.created_at desc, item.stock_no, item.barcode;
end;
$$;

create or replace function public.tafi_admin_complete_stock_request_preparation(
  p_session_token uuid,
  p_preparation_id uuid
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_preparation public.tafi_stock_request_preparations%rowtype;
  v_item record;
  v_request_count integer;
  v_delivery_date date := (now() at time zone 'Asia/Manila')::date;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  select preparation.*
  into v_preparation
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
  for update;

  if not found or v_preparation.status <> 'preparing' then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  perform request.id
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
  order by request.stock_inventory_id, request.id
  for update;

  select count(*)::integer
  into v_request_count
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.status = 'preparing';

  if v_request_count = 0 then
    raise exception 'There are no pending requests in this preparation.';
  end if;

  if exists (
    select 1
    from (
      select request.stock_inventory_id,
             sum(request.quantity_requested) as requested_quantity
      from public.branch_stock_requests as request
      where request.preparation_id = p_preparation_id
      group by request.stock_inventory_id
    ) as requested
    full join (
      select item.stock_inventory_id,
             sum(item.quantity) as prepared_quantity
      from public.tafi_stock_request_preparation_items as item
      where item.preparation_id = p_preparation_id
      group by item.stock_inventory_id
    ) as prepared
      on prepared.stock_inventory_id = requested.stock_inventory_id
    where coalesce(requested.requested_quantity, 0)
      <> coalesce(prepared.prepared_quantity, 0)
  ) then
    raise exception 'Prepared quantities must exactly match all requested quantities.';
  end if;

  for v_item in
    select item.barcode,
           item.stock_inventory_id,
           item.stock_no,
           item.item_description,
           item.unit_of_measure,
           item.quantity
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = p_preparation_id
    order by item.barcode
    for update
  loop
    update public.tafi_admin_stock_in_scans as saved
    set scan_count = saved.scan_count - v_item.quantity,
        updated_at = now()
    where saved.barcode = v_item.barcode
      and saved.stock_no = v_item.stock_no
      and saved.scan_count >= v_item.quantity;

    if not found then
      raise exception 'Barcode % no longer has the prepared quantity available.', v_item.barcode;
    end if;

    insert into public.stock_out_records as saved (
      barcode,
      stock_no,
      item_description,
      unit_of_measure,
      stock_out_count,
      date
    )
    values (
      v_item.barcode,
      v_item.stock_no,
      v_item.item_description,
      v_item.unit_of_measure,
      v_item.quantity,
      v_delivery_date
    )
    on conflict on constraint stock_out_records_pkey do update
    set stock_no = excluded.stock_no,
        item_description = excluded.item_description,
        unit_of_measure = excluded.unit_of_measure,
        stock_out_count = saved.stock_out_count + excluded.stock_out_count;
  end loop;

  update public.branch_stock_requests as request
  set status = 'delivered',
      quantity_delivered = request.quantity_requested,
      delivered_at = now(),
      delivered_by_tafi_admin_id = v_tafi_admin_id
  where request.preparation_id = p_preparation_id
    and request.status = 'preparing';

  update public.tafi_stock_request_preparations
  set status = 'delivered',
      updated_at = now(),
      delivered_at = now()
  where id = p_preparation_id;

  return v_request_count;
end;
$$;

create or replace function public.tafi_admin_deliver_stock_requests(
  p_session_token uuid,
  p_request_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_preparation_id uuid;
  v_request_count integer;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_request_ids is null or cardinality(p_request_ids) = 0 then
    raise exception 'At least one stock request is required';
  end if;

  select (array_agg(request.preparation_id))[1], count(*)::integer
  into v_preparation_id, v_request_count
  from public.branch_stock_requests as request
  where request.id = any(p_request_ids)
    and request.status = 'preparing';

  if v_request_count <> cardinality(p_request_ids)
    or v_preparation_id is null
    or exists (
      select 1
      from public.branch_stock_requests as request
      where request.id = any(p_request_ids)
        and request.preparation_id <> v_preparation_id
    )
    or (
      select count(*)::integer
      from public.branch_stock_requests as request
      where request.preparation_id = v_preparation_id
        and request.status = 'preparing'
    ) <> cardinality(p_request_ids) then
    raise exception 'Requests must include every item in the same active preparation.';
  end if;

  return public.tafi_admin_complete_stock_request_preparation(
    p_session_token,
    v_preparation_id
  );
end;
$$;

create or replace function public.tafi_admin_deliver_stock_request_group(
  p_session_token uuid,
  p_request_group_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_preparation_id uuid;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  select (array_agg(request.preparation_id))[1]
  into v_preparation_id
  from public.branch_stock_requests as request
  where request.request_group_id = p_request_group_id
    and request.status = 'preparing';

  if v_preparation_id is null
    or exists (
      select 1
      from public.branch_stock_requests as request
      where request.request_group_id = p_request_group_id
        and (
          request.status <> 'preparing'
          or request.preparation_id <> v_preparation_id
        )
    ) then
    raise exception 'The request group must belong to one active preparation.';
  end if;

  perform public.tafi_admin_complete_stock_request_preparation(
    p_session_token,
    v_preparation_id
  );
  return p_request_group_id;
end;
$$;

revoke all on function public.tafi_admin_list_stock_requests(uuid) from public;
revoke all on function public.tafi_admin_start_stock_request_preparation(uuid, uuid[]) from public;
revoke all on function public.tafi_admin_lookup_stock_request_barcode(uuid, uuid, text) from public;
revoke all on function public.tafi_admin_save_stock_request_preparation_item(uuid, uuid, text, bigint, numeric) from public;
revoke all on function public.tafi_admin_delete_stock_request_preparation_item(uuid, uuid, uuid) from public;
revoke all on function public.tafi_admin_clear_stock_request_preparation_items(uuid, uuid) from public;
revoke all on function public.tafi_admin_list_stock_request_preparation_items(uuid, uuid) from public;
revoke all on function public.tafi_admin_auto_prepare_stock_request(uuid, uuid, uuid[]) from public;
revoke all on function public.tafi_admin_list_stock_request_preparation_history(uuid) from public;
revoke all on function public.tafi_admin_complete_stock_request_preparation(uuid, uuid) from public;
revoke all on function public.tafi_admin_deliver_stock_requests(uuid, uuid[]) from public;
revoke all on function public.tafi_admin_deliver_stock_request_group(uuid, uuid) from public;

grant execute on function public.tafi_admin_list_stock_requests(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_start_stock_request_preparation(uuid, uuid[]) to anon, authenticated;
grant execute on function public.tafi_admin_lookup_stock_request_barcode(uuid, uuid, text) to anon, authenticated;
grant execute on function public.tafi_admin_save_stock_request_preparation_item(uuid, uuid, text, bigint, numeric) to anon, authenticated;
grant execute on function public.tafi_admin_delete_stock_request_preparation_item(uuid, uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_clear_stock_request_preparation_items(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_request_preparation_items(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_auto_prepare_stock_request(uuid, uuid, uuid[]) to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_request_preparation_history(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_complete_stock_request_preparation(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_deliver_stock_requests(uuid, uuid[]) to anon, authenticated;
grant execute on function public.tafi_admin_deliver_stock_request_group(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_summary_stock_record.sql =====
-- Run after tafi_stock_records_total_price.sql.
begin;

do $$
begin
  if to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null
    or to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null
    or not exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name in ('stock_in_records', 'stock_out_records')
        and column_name = 'total_price'
      having count(distinct table_name) = 2
    ) then
    raise exception 'Install TAFI Admin stock-record total-price migrations first.';
  end if;
end;
$$;

create table if not exists public.tafi_summary_stock_record (
  summary_month date not null check (extract(day from summary_month) = 1),
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  stock_in_quantity numeric not null default 0 check (stock_in_quantity >= 0),
  stock_in_total numeric,
  stock_out_quantity numeric not null default 0 check (stock_out_quantity >= 0),
  stock_out_total numeric,
  ending_inventory_quantity numeric
    generated always as (stock_in_quantity - stock_out_quantity) stored,
  ending_inventory_total numeric
    generated always as (stock_in_total - stock_out_total) stored,
  primary key (summary_month, stock_no)
);

create index if not exists stock_in_records_summary_stock_date_idx
  on public.stock_in_records (stock_no, date);
create index if not exists stock_out_records_summary_stock_date_idx
  on public.stock_out_records (stock_no, date);

alter table public.tafi_summary_stock_record enable row level security;
revoke all on table public.tafi_summary_stock_record from public, anon, authenticated;

create or replace function public.tafi_refresh_summary_stock_record(
  p_stock_no text,
  p_summary_month date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_month date := date_trunc('month', p_summary_month::timestamp)::date;
  v_item_description text;
  v_unit_of_measure text;
  v_stock_in_rows bigint;
  v_stock_in_quantity numeric;
  v_stock_in_total numeric;
  v_stock_out_rows bigint;
  v_stock_out_quantity numeric;
  v_stock_out_total numeric;
begin
  if p_stock_no is null or p_summary_month is null then
    raise exception 'A stock number and summary month are required.';
  end if;

  select count(*),
         coalesce(sum(record.stock_in_count), 0),
         case
           when count(*) filter (where record.total_price is null) > 0 then null
           else coalesce(sum(record.total_price), 0)
         end
  into v_stock_in_rows, v_stock_in_quantity, v_stock_in_total
  from public.stock_in_records as record
  where record.stock_no = p_stock_no
    and record.date >= v_month
    and record.date < (v_month + interval '1 month')::date;

  select count(*),
         coalesce(sum(record.stock_out_count), 0),
         case
           when count(*) filter (where record.total_price is null) > 0 then null
           else coalesce(sum(record.total_price), 0)
         end
  into v_stock_out_rows, v_stock_out_quantity, v_stock_out_total
  from public.stock_out_records as record
  where record.stock_no = p_stock_no
    and record.date >= v_month
    and record.date < (v_month + interval '1 month')::date;

  select max(records.item_description), max(records.unit_of_measure)
  into v_item_description, v_unit_of_measure
  from (
    select record.item_description, record.unit_of_measure
    from public.stock_in_records as record
    where record.stock_no = p_stock_no
      and record.date >= v_month
      and record.date < (v_month + interval '1 month')::date
    union all
    select record.item_description, record.unit_of_measure
    from public.stock_out_records as record
    where record.stock_no = p_stock_no
      and record.date >= v_month
      and record.date < (v_month + interval '1 month')::date
  ) as records;

  if v_stock_in_rows = 0 and v_stock_out_rows = 0 then
    delete from public.tafi_summary_stock_record as summary
    where summary.summary_month = v_month
      and summary.stock_no = p_stock_no;
    return;
  end if;

  insert into public.tafi_summary_stock_record as summary (
    summary_month,
    stock_no,
    item_description,
    unit_of_measure,
    stock_in_quantity,
    stock_in_total,
    stock_out_quantity,
    stock_out_total
  )
  values (
    v_month,
    p_stock_no,
    v_item_description,
    v_unit_of_measure,
    v_stock_in_quantity,
    v_stock_in_total,
    v_stock_out_quantity,
    v_stock_out_total
  )
  on conflict (summary_month, stock_no) do update
  set item_description = excluded.item_description,
      unit_of_measure = excluded.unit_of_measure,
      stock_in_quantity = excluded.stock_in_quantity,
      stock_in_total = excluded.stock_in_total,
      stock_out_quantity = excluded.stock_out_quantity,
      stock_out_total = excluded.stock_out_total;
end;
$$;

create or replace function public.tafi_sync_summary_stock_record()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old_month date;
  v_new_month date;
begin
  if tg_op = 'INSERT' then
    perform public.tafi_refresh_summary_stock_record(
      new.stock_no,
      date_trunc('month', new.date::timestamp)::date
    );
    return new;
  elsif tg_op = 'DELETE' then
    perform public.tafi_refresh_summary_stock_record(
      old.stock_no,
      date_trunc('month', old.date::timestamp)::date
    );
    return old;
  end if;

  v_old_month := date_trunc('month', old.date::timestamp)::date;
  v_new_month := date_trunc('month', new.date::timestamp)::date;
  perform public.tafi_refresh_summary_stock_record(old.stock_no, v_old_month);

  if old.stock_no is distinct from new.stock_no or v_old_month is distinct from v_new_month then
    perform public.tafi_refresh_summary_stock_record(new.stock_no, v_new_month);
  end if;

  return new;
end;
$$;

drop trigger if exists stock_in_records_sync_summary on public.stock_in_records;
create trigger stock_in_records_sync_summary
after insert or update or delete on public.stock_in_records
for each row
execute function public.tafi_sync_summary_stock_record();

drop trigger if exists stock_out_records_sync_summary on public.stock_out_records;
create trigger stock_out_records_sync_summary
after insert or update or delete on public.stock_out_records
for each row
execute function public.tafi_sync_summary_stock_record();

delete from public.tafi_summary_stock_record;

with stock_in_summary as (
  select record.summary_month,
         record.stock_no,
         max(record.item_description) as item_description,
         max(record.unit_of_measure) as unit_of_measure,
         sum(record.stock_in_count) as stock_in_quantity,
         case
           when count(*) filter (where record.total_price is null) > 0 then null
           else coalesce(sum(record.total_price), 0)
         end as stock_in_total
  from (
    select date_trunc('month', saved.date::timestamp)::date as summary_month,
           saved.stock_no,
           saved.item_description,
           saved.unit_of_measure,
           saved.stock_in_count,
           saved.total_price
    from public.stock_in_records as saved
  ) as record
  group by record.summary_month, record.stock_no
),
stock_out_summary as (
  select record.summary_month,
         record.stock_no,
         max(record.item_description) as item_description,
         max(record.unit_of_measure) as unit_of_measure,
         sum(record.stock_out_count) as stock_out_quantity,
         case
           when count(*) filter (where record.total_price is null) > 0 then null
           else coalesce(sum(record.total_price), 0)
         end as stock_out_total
  from (
    select date_trunc('month', saved.date::timestamp)::date as summary_month,
           saved.stock_no,
           saved.item_description,
           saved.unit_of_measure,
           saved.stock_out_count,
           saved.total_price
    from public.stock_out_records as saved
  ) as record
  group by record.summary_month, record.stock_no
)
insert into public.tafi_summary_stock_record (
  summary_month,
  stock_no,
  item_description,
  unit_of_measure,
  stock_in_quantity,
  stock_in_total,
  stock_out_quantity,
  stock_out_total
)
select coalesce(stock_in.summary_month, stock_out.summary_month),
       coalesce(stock_in.stock_no, stock_out.stock_no),
       coalesce(stock_in.item_description, stock_out.item_description),
       coalesce(stock_in.unit_of_measure, stock_out.unit_of_measure),
       coalesce(stock_in.stock_in_quantity, 0),
       case when stock_in.stock_no is null then 0 else stock_in.stock_in_total end,
       coalesce(stock_out.stock_out_quantity, 0),
       case when stock_out.stock_no is null then 0 else stock_out.stock_out_total end
from stock_in_summary as stock_in
full outer join stock_out_summary as stock_out
  on stock_out.summary_month = stock_in.summary_month
  and stock_out.stock_no = stock_in.stock_no;

create function public.tafi_admin_list_summary_stock_records(
  p_session_token uuid,
  p_month date
)
returns table (
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_in_quantity numeric,
  stock_in_total numeric,
  stock_out_quantity numeric,
  stock_out_total numeric,
  ending_inventory_quantity numeric,
  ending_inventory_total numeric
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  return query
  select summary.stock_no,
         summary.item_description,
         summary.unit_of_measure,
         summary.stock_in_quantity,
         summary.stock_in_total,
         summary.stock_out_quantity,
         summary.stock_out_total,
         summary.ending_inventory_quantity,
         summary.ending_inventory_total
  from public.tafi_summary_stock_record as summary
  where p_month is null
     or summary.summary_month = date_trunc('month', p_month::timestamp)::date
  order by summary.stock_no;
end;
$$;

revoke all on function public.tafi_refresh_summary_stock_record(text, date)
  from public, anon, authenticated;
revoke all on function public.tafi_sync_summary_stock_record()
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_summary_stock_records(uuid, date)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_list_summary_stock_records(uuid, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: accountant_manual_stock_inventory_history.sql =====
-- Run after accountant_management.sql and tafi_admin_manual_stock_inventory.sql.
begin;

do $$
begin
  if to_regclass('public.accountant_session') is null
    or to_regclass('public.inventory_add_manually_history') is null then
    raise exception 'Run accountant_management.sql and tafi_admin_manual_stock_inventory.sql first.';
  end if;
end;
$$;

create or replace function public.accountant_list_manual_stock_inventory_history(
  p_session_token uuid
)
returns table (
  history_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  manually_add bigint,
  date date,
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
  select history.id,
         history.stock_no,
         history.item_description,
         history.unit_of_measure,
         history.manually_add,
         history.date,
         history.created_at
  from public.inventory_add_manually_history as history
  order by history.date desc, history.created_at desc, history.id desc;
end;
$$;

revoke all on function public.accountant_list_manual_stock_inventory_history(uuid)
  from public, anon, authenticated;
grant execute on function public.accountant_list_manual_stock_inventory_history(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: accountant_pending_stock_request_branches.sql =====
-- Run after accountant_management.sql, branch_stock_requests.sql, and
-- tafi_stock_request_preparation.sql.
begin;

do $$
begin
  if to_regclass('public.accountant_session') is null
    or to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch') is null then
    raise exception 'Install the Accountant and stock request migrations first.';
  end if;
end;
$$;

create or replace function public.accountant_list_pending_stock_request_branches(
  p_session_token uuid
)
returns table (
  branch_id uuid,
  branch_name text,
  request_count bigint,
  latest_request_at timestamptz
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
  select branch.id,
         branch.name,
         count(request.id),
         max(request.created_at)
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  where request.status = 'pending'
  group by branch.id, branch.name
  order by max(request.created_at) desc, branch.name;
end;
$$;

revoke all on function public.accountant_list_pending_stock_request_branches(uuid) from public;
grant execute on function public.accountant_list_pending_stock_request_branches(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
