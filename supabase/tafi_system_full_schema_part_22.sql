-- TAFI SYSTEM SUPABASE SCHEMA - PART 22 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: stock_request_delivery_receipt.sql =====
-- Run after branch_stock_requests.sql and branch_inventory.sql.
begin;

alter table public.branch_stock_requests
  add column if not exists status text not null default 'pending',
  add column if not exists quantity_delivered numeric(14, 3),
  add column if not exists delivered_at timestamptz,
  add column if not exists delivered_by_tafi_admin_id uuid
    references public.tafi_admin(id) on delete restrict,
  add column if not exists quantity_received numeric(14, 3),
  add column if not exists received_at timestamptz,
  add column if not exists received_by_branch_admin_id uuid
    references public.branch_admin(id) on delete restrict;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'branch_stock_requests_status_check'
      and conrelid = 'public.branch_stock_requests'::regclass
  ) then
    alter table public.branch_stock_requests
      add constraint branch_stock_requests_status_check
      check (status in ('pending', 'delivered', 'received'));
  end if;

  if not exists (
    select 1
    from pg_constraint
    where conname = 'branch_stock_requests_delivery_receipt_check'
      and conrelid = 'public.branch_stock_requests'::regclass
  ) then
    alter table public.branch_stock_requests
      add constraint branch_stock_requests_delivery_receipt_check
      check (
        (status = 'pending'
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
  end if;
end;
$$;

create table if not exists public.branch_stock_receipt_history (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique
    references public.branch_stock_requests(id) on delete restrict,
  branch_id uuid not null references public.branch(id) on delete restrict,
  stock_inventory_id uuid not null
    references public.tafi_stock_inventory(id) on delete restrict,
  quantity_requested numeric(14, 3) not null check (quantity_requested > 0),
  quantity_delivered numeric(14, 3) not null check (quantity_delivered > 0),
  quantity_received numeric(14, 3) not null
    check (quantity_received >= 0 and quantity_received <= quantity_delivered),
  received_by_branch_admin_id uuid not null
    references public.branch_admin(id) on delete restrict,
  received_at timestamptz not null default now()
);

create index if not exists branch_stock_receipt_history_branch_received_idx
  on public.branch_stock_receipt_history (branch_id, received_at desc);

alter table public.branch_stock_receipt_history enable row level security;
revoke all on table public.branch_stock_receipt_history from public, anon, authenticated;

drop function if exists public.branch_admin_list_stock_requests(uuid);
create function public.branch_admin_list_stock_requests(
  p_session_token uuid
)
returns table (
  request_id uuid,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
  status text,
  quantity_delivered numeric,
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
         request.status,
         request.quantity_delivered,
         request.created_at
  from public.branch_stock_requests as request
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  where request.branch_id = v_branch_id
  order by request.created_at desc;
end;
$$;

drop function if exists public.branch_admin_list_stock_receipt_history(uuid);

create function public.branch_admin_list_stock_receipt_history(
  p_session_token uuid
)
returns table (
  receipt_id uuid,
  request_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
  quantity_delivered numeric,
  quantity_received numeric,
  received_at timestamptz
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
  select history.id,
         history.request_id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         history.quantity_requested,
         history.quantity_delivered,
         history.quantity_received,
         history.received_at
  from public.branch_stock_receipt_history as history
  join public.tafi_stock_inventory as stock
    on stock.id = history.stock_inventory_id
  where history.branch_id = v_branch_id
  order by history.received_at desc;
end;
$$;

create or replace function public.branch_admin_receive_stock_request(
  p_session_token uuid,
  p_request_id uuid,
  p_quantity_received numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_branch_admin_id uuid;
  v_stock_inventory_id uuid;
  v_quantity_requested numeric(14, 3);
  v_quantity_delivered numeric(14, 3);
  v_status text;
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

  if p_quantity_received is null
    or p_quantity_received < 0
    or p_quantity_received <> trunc(p_quantity_received) then
    raise exception 'Counted quantity must be a whole number zero or greater';
  end if;

  select request.stock_inventory_id,
         request.quantity_requested,
         request.quantity_delivered,
         request.status
  into v_stock_inventory_id,
       v_quantity_requested,
       v_quantity_delivered,
       v_status
  from public.branch_stock_requests as request
  where request.id = p_request_id
    and request.branch_id = v_branch_id
  for update;

  if not found then
    raise exception 'Stock request was not found for this branch';
  end if;

  if v_status <> 'delivered' then
    raise exception 'Only delivered stock requests can be received';
  end if;

  if p_quantity_received > v_quantity_delivered then
    raise exception 'Counted quantity cannot exceed the delivered quantity';
  end if;

  insert into public.branch_inventory (branch_id, stock_inventory_id, available)
  values (v_branch_id, v_stock_inventory_id, p_quantity_received)
  on conflict (branch_id, stock_inventory_id)
  do update set available = public.branch_inventory.available + excluded.available;

  insert into public.branch_stock_receipt_history (
    request_id,
    branch_id,
    stock_inventory_id,
    quantity_requested,
    quantity_delivered,
    quantity_received,
    received_by_branch_admin_id
  )
  values (
    p_request_id,
    v_branch_id,
    v_stock_inventory_id,
    v_quantity_requested,
    v_quantity_delivered,
    p_quantity_received,
    v_branch_admin_id
  )
  returning id into v_receipt_id;

  update public.branch_stock_requests
  set status = 'received',
      quantity_received = p_quantity_received,
      received_at = now(),
      received_by_branch_admin_id = v_branch_admin_id
  where id = p_request_id;

  return v_receipt_id;
end;
$$;

drop function if exists public.tafi_admin_list_stock_requests(uuid);
create function public.tafi_admin_list_stock_requests(
  p_session_token uuid
)
returns table (
  request_id uuid,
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
         request.created_at
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  order by request.created_at desc;
end;
$$;

create or replace function public.tafi_admin_deliver_stock_request(
  p_session_token uuid,
  p_request_id uuid,
  p_quantity_delivered numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_stock_inventory_id uuid;
  v_quantity_requested numeric(14, 3);
  v_status text;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_quantity_delivered is null
    or p_quantity_delivered <= 0
    or p_quantity_delivered <> trunc(p_quantity_delivered) then
    raise exception 'Delivered quantity must be a whole number greater than zero';
  end if;

  select request.stock_inventory_id, request.quantity_requested, request.status
  into v_stock_inventory_id, v_quantity_requested, v_status
  from public.branch_stock_requests as request
  where request.id = p_request_id
  for update;

  if not found then
    raise exception 'Stock request was not found';
  end if;

  if v_status <> 'pending' then
    raise exception 'Only pending stock requests can be marked delivered';
  end if;

  if v_quantity_requested is null
    or v_quantity_requested <= 0
    or v_quantity_requested <> trunc(v_quantity_requested) then
    raise exception 'Requested quantity must be a whole number greater than zero';
  end if;

  if p_quantity_delivered > v_quantity_requested then
    raise exception 'Delivered quantity cannot exceed the requested quantity';
  end if;

  perform public.tafi_admin_deduct_stock_inventory(
    v_stock_inventory_id,
    p_quantity_delivered
  );

  update public.branch_stock_requests
  set status = 'delivered',
      quantity_delivered = p_quantity_delivered,
      delivered_at = now(),
      delivered_by_tafi_admin_id = v_tafi_admin_id
  where id = p_request_id;

  return p_request_id;
end;
$$;

revoke all on function public.branch_admin_list_stock_requests(uuid) from public;
revoke all on function public.branch_admin_list_stock_receipt_history(uuid) from public;
revoke all on function public.branch_admin_receive_stock_request(uuid, uuid, numeric) from public;
revoke all on function public.tafi_admin_list_stock_requests(uuid) from public;
revoke all on function public.tafi_admin_deliver_stock_request(uuid, uuid, numeric) from public;

grant execute on function public.branch_admin_list_stock_requests(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_stock_receipt_history(uuid) to anon, authenticated;
grant execute on function public.branch_admin_receive_stock_request(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_requests(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_deliver_stock_request(uuid, uuid, numeric) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_admin_stock_in_scan_total_price.sql =====
-- Run after tafi_admin_stock_in_scan_price.sql and
-- accountant_tafi_barcode_records.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.accountant_session') is null then
    raise exception 'Install TAFI barcode inventory and Accountant session migrations first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_admin_stock_in_scans'
      and column_name = 'price'
  ) then
    raise exception 'Run tafi_admin_stock_in_scan_price.sql before this migration.';
  end if;
end;
$$;

alter table public.tafi_admin_stock_in_scans
  add column if not exists total_price numeric
  generated always as (price * scan_count) stored;

drop function if exists public.tafi_admin_list_stock_in_scans(uuid);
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

drop function if exists public.accountant_list_tafi_barcode_inventory(uuid);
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

drop function if exists public.tafi_admin_update_stock_in_scan_price(uuid, text, numeric);
create function public.tafi_admin_update_stock_in_scan_price(
  p_session_token uuid,
  p_barcode text,
  p_price numeric
)
returns table (
  barcode text,
  price numeric,
  total_price numeric
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_barcode_result text;
  v_price_result numeric;
  v_total_price_result numeric;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  if v_barcode is null then
    raise exception 'A barcode is required.';
  end if;

  if p_price is not null and (
    p_price < 0
    or p_price > 9999999999.99
    or p_price <> round(p_price, 2)
  ) then
    raise exception 'Price must be zero or greater and have no more than two decimal places.';
  end if;

  update public.tafi_admin_stock_in_scans as saved
  set price = p_price,
      updated_at = now()
  where saved.barcode = v_barcode
  returning saved.barcode, saved.price, saved.total_price
  into v_barcode_result, v_price_result, v_total_price_result;

  if not found then
    raise exception 'The barcode was not found in Barcode Inventory.';
  end if;

  return query
  select v_barcode_result, v_price_result, v_total_price_result;
end;
$$;

revoke all on function public.tafi_admin_list_stock_in_scans(uuid)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_barcode_inventory(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_stock_in_scan_price(uuid, text, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_stock_in_scans(uuid)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_barcode_inventory(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_stock_in_scan_price(uuid, text, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_stock_records_price.sql =====
-- Run after tafi_admin_stock_in_scan_price.sql,
-- tafi_admin_stock_in_records.sql, tafi_admin_stock_out_records.sql,
-- and accountant_tafi_barcode_records.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null
    or to_regclass('public.accountant_session') is null then
    raise exception 'Install barcode inventory, stock record, and Accountant session migrations first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_admin_stock_in_scans'
      and column_name = 'price'
  ) then
    raise exception 'Run tafi_admin_stock_in_scan_price.sql before this migration.';
  end if;
end;
$$;

alter table public.stock_in_records
  add column if not exists price numeric(12, 2);
alter table public.stock_out_records
  add column if not exists price numeric(12, 2);

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.stock_in_records'::regclass
      and conname = 'stock_in_records_price_nonnegative'
  ) then
    alter table public.stock_in_records
      add constraint stock_in_records_price_nonnegative
      check (price is null or price >= 0);
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.stock_out_records'::regclass
      and conname = 'stock_out_records_price_nonnegative'
  ) then
    alter table public.stock_out_records
      add constraint stock_out_records_price_nonnegative
      check (price is null or price >= 0);
  end if;
end;
$$;

create or replace function public.tafi_set_stock_record_price()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select scan.price
  into new.price
  from public.tafi_admin_stock_in_scans as scan
  where scan.barcode = new.barcode;

  return new;
end;
$$;

drop trigger if exists stock_in_records_set_price on public.stock_in_records;
create trigger stock_in_records_set_price
before insert or update on public.stock_in_records
for each row
execute function public.tafi_set_stock_record_price();

drop trigger if exists stock_out_records_set_price on public.stock_out_records;
create trigger stock_out_records_set_price
before insert or update on public.stock_out_records
for each row
execute function public.tafi_set_stock_record_price();

drop function if exists public.tafi_admin_list_stock_in_records(uuid, date, date);
create function public.tafi_admin_list_stock_in_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_in_count bigint,
  price numeric,
  date date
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
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_in_count,
         saved.price,
         saved.date
  from public.stock_in_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

drop function if exists public.tafi_admin_list_stock_out_records(uuid, date, date);
create function public.tafi_admin_list_stock_out_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_out_count bigint,
  price numeric,
  date date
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
  select saved.barcode,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_out_count,
         saved.price,
         saved.date
  from public.stock_out_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

drop function if exists public.accountant_list_tafi_stock_in_records(uuid, date, date);
create function public.accountant_list_tafi_stock_in_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_in_count bigint,
  price numeric,
  date date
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
         saved.stock_in_count,
         saved.price,
         saved.date
  from public.stock_in_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

drop function if exists public.accountant_list_tafi_stock_out_records(uuid, date, date);
create function public.accountant_list_tafi_stock_out_records(
  p_session_token uuid,
  p_month date default null,
  p_date date default null
)
returns table (
  barcode text,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_out_count bigint,
  price numeric,
  date date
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
         saved.stock_out_count,
         saved.price,
         saved.date
  from public.stock_out_records as saved
  where (p_date is not null and saved.date = p_date)
    or (
      p_date is null
      and (
        p_month is null
        or (
          saved.date >= date_trunc('month', p_month::timestamp)::date
          and saved.date < (
            date_trunc('month', p_month::timestamp) + interval '1 month'
          )::date
        )
      )
    )
  order by saved.date desc, saved.stock_no, saved.barcode;
end;
$$;

revoke all on function public.tafi_set_stock_record_price()
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_stock_in_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_stock_in_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_stock_request_batches.sql =====
-- Run after stock_request_delivery_receipt.sql.
begin;

alter table public.branch_stock_requests
  add column if not exists request_group_id uuid;

update public.branch_stock_requests
set request_group_id = gen_random_uuid()
where request_group_id is null;

alter table public.branch_stock_requests
  alter column request_group_id set default gen_random_uuid(),
  alter column request_group_id set not null;

create unique index if not exists branch_stock_requests_group_stock_idx
  on public.branch_stock_requests (request_group_id, stock_inventory_id);

create index if not exists branch_stock_requests_group_idx
  on public.branch_stock_requests (request_group_id);

drop function if exists public.branch_admin_list_stock_requests(uuid);
create function public.branch_admin_list_stock_requests(
  p_session_token uuid
)
returns table (
  request_id uuid,
  request_group_id uuid,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
  status text,
  quantity_delivered numeric,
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
         request.request_group_id,
         stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         request.quantity_requested,
         request.status,
         request.quantity_delivered,
         request.created_at
  from public.branch_stock_requests as request
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  where request.branch_id = v_branch_id
  order by request.created_at desc, request.request_group_id;
end;
$$;

drop function if exists public.branch_admin_list_stock_receipt_history(uuid);
create function public.branch_admin_list_stock_receipt_history(
  p_session_token uuid
)
returns table (
  receipt_id uuid,
  request_id uuid,
  request_group_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity_requested numeric,
  quantity_delivered numeric,
  quantity_received numeric,
  received_at timestamptz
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
  select history.id,
         history.request_id,
         request.request_group_id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         history.quantity_requested,
         history.quantity_delivered,
         history.quantity_received,
         history.received_at
  from public.branch_stock_receipt_history as history
  join public.branch_stock_requests as request
    on request.id = history.request_id
  join public.tafi_stock_inventory as stock
    on stock.id = history.stock_inventory_id
  where history.branch_id = v_branch_id
  order by history.received_at desc;
end;
$$;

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
         request.created_at
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  order by request.created_at desc, request.request_group_id;
end;
$$;

create or replace function public.branch_admin_create_stock_request_batch(
  p_session_token uuid,
  p_items jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_request_group_id uuid;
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

  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'At least one stock request item is required';
  end if;

  if jsonb_array_length(p_items) = 0 then
    raise exception 'At least one stock request item is required';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as item(stock_inventory_id uuid, quantity_requested numeric)
    where item.stock_inventory_id is null
      or item.quantity_requested is null
      or item.quantity_requested <= 0
      or item.quantity_requested <> trunc(item.quantity_requested)
  ) then
    raise exception 'Each request item needs a stock item and a whole-number quantity greater than zero';
  end if;

  if exists (
    select item.stock_inventory_id
    from jsonb_to_recordset(p_items) as item(stock_inventory_id uuid, quantity_requested numeric)
    group by item.stock_inventory_id
    having count(*) > 1
  ) then
    raise exception 'A stock item can only appear once in each request';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as item(stock_inventory_id uuid, quantity_requested numeric)
    left join public.tafi_stock_inventory as stock
      on stock.id = item.stock_inventory_id
    where stock.id is null
  ) then
    raise exception 'A selected TAFI stock item no longer exists';
  end if;

  v_request_group_id := gen_random_uuid();

  insert into public.branch_stock_requests (
    request_group_id,
    branch_id,
    stock_inventory_id,
    quantity_requested
  )
  select v_request_group_id,
         v_branch_id,
         item.stock_inventory_id,
         item.quantity_requested
  from jsonb_to_recordset(p_items) as item(stock_inventory_id uuid, quantity_requested numeric);

  return v_request_group_id;
end;
$$;

revoke all on function public.branch_admin_list_stock_requests(uuid) from public;
revoke all on function public.branch_admin_list_stock_receipt_history(uuid) from public;
revoke all on function public.tafi_admin_list_stock_requests(uuid) from public;
revoke all on function public.branch_admin_create_stock_request_batch(uuid, jsonb) from public;

grant execute on function public.branch_admin_list_stock_requests(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_stock_receipt_history(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_requests(uuid) to anon, authenticated;
grant execute on function public.branch_admin_create_stock_request_batch(uuid, jsonb) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_admin_pending_stock_request_branches.sql =====
-- Run after tafi_admin_management.sql, branch_stock_requests.sql, and
-- stock_request_delivery_receipt.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_session') is null
    or to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch') is null then
    raise exception 'Install the TAFI Admin and stock request migrations first.';
  end if;
end;
$$;

create or replace function public.tafi_admin_list_pending_stock_request_branches(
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
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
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

revoke all on function public.tafi_admin_list_pending_stock_request_branches(uuid) from public;
grant execute on function public.tafi_admin_list_pending_stock_request_branches(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_stock_in_scan_total_price_editable.sql =====
-- Run after tafi_admin_stock_in_scan_total_price.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null
    or to_regprocedure('public.accountant_list_tafi_barcode_inventory(uuid)') is null then
    raise exception 'Run TAFI barcode inventory and Accountant barcode inventory migrations first.';
  end if;
end;
$$;

drop function if exists public.tafi_admin_list_stock_in_scans(uuid);
drop function if exists public.accountant_list_tafi_barcode_inventory(uuid);
drop function if exists public.tafi_admin_update_stock_in_scan_price(uuid, text, numeric);

alter table public.tafi_admin_stock_in_scans
  add column total_price_migration numeric(31, 2);

update public.tafi_admin_stock_in_scans
set total_price_migration = total_price;

alter table public.tafi_admin_stock_in_scans
  drop constraint if exists tafi_admin_stock_in_scans_price_nonnegative;

alter table public.tafi_admin_stock_in_scans
  drop column total_price;

alter table public.tafi_admin_stock_in_scans
  drop column price;

alter table public.tafi_admin_stock_in_scans
  rename column total_price_migration to total_price;

alter table public.tafi_admin_stock_in_scans
  add constraint tafi_admin_stock_in_scans_total_price_nonnegative
  check (total_price is null or total_price >= 0);

alter table public.tafi_admin_stock_in_scans
  add column price numeric
  generated always as (total_price / nullif(scan_count, 0)) stored;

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
    or p_total_price > 999999999999999999999999999.99
    or p_total_price <> round(p_total_price, 2)
  ) then
    raise exception 'Total price must be zero or greater and have no more than two decimal places.';
  end if;

  update public.tafi_admin_stock_in_scans as saved
  set total_price = p_total_price,
      updated_at = now()
  where saved.barcode = v_barcode
  returning saved.barcode, saved.total_price, saved.price
  into v_barcode_result, v_total_price_result, v_price_result;

  if not found then
    raise exception 'The barcode was not found in Barcode Inventory.';
  end if;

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
-- ===== SOURCE MIGRATION: tafi_admin_deliver_stock_request_group.sql =====
-- Run after stock_request_delivery_receipt.sql and branch_stock_request_batches.sql.
-- Delivers every item in an order together; if any item cannot be fulfilled,
-- the database rolls back the whole order.
begin;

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
  v_tafi_admin_id uuid;
  v_request record;
  v_found_request boolean := false;
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_request_group_id is null then
    raise exception 'A stock request group is required';
  end if;

  for v_request in
    select request.id, request.stock_inventory_id,
      request.quantity_requested, request.status
    from public.branch_stock_requests as request
    where request.request_group_id = p_request_group_id
    order by request.stock_inventory_id, request.id
    for update
  loop
    v_found_request := true;

    if v_request.status <> 'pending' then
      raise exception 'Only orders with pending items can be marked delivered';
    end if;
    if v_request.quantity_requested is null
      or v_request.quantity_requested <= 0
      or v_request.quantity_requested <> trunc(v_request.quantity_requested) then
      raise exception 'Requested quantity must be a whole number greater than zero';
    end if;

    perform public.tafi_admin_deduct_stock_inventory(
      v_request.stock_inventory_id,
      v_request.quantity_requested
    );

    update public.branch_stock_requests
    set status = 'delivered',
        quantity_delivered = v_request.quantity_requested,
        delivered_at = now(),
        delivered_by_tafi_admin_id = v_tafi_admin_id
    where id = v_request.id;
  end loop;

  if not v_found_request then
    raise exception 'Stock request order was not found';
  end if;

  return p_request_group_id;
end;
$$;

revoke all on function public.tafi_admin_deliver_stock_request_group(uuid, uuid) from public;
grant execute on function public.tafi_admin_deliver_stock_request_group(uuid, uuid) to anon, authenticated;

commit;
-- ===== SOURCE MIGRATION: tafi_admin_deliver_stock_requests_by_branch_date.sql =====
-- Run after stock_request_delivery_receipt.sql and branch_stock_request_batches.sql.
-- Delivers all selected pending requests for one branch and Manila request date
-- in a single transaction. If any line cannot be fulfilled, all changes roll back.
begin;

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
         request.created_at
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  order by request.created_at desc, request.request_group_id;
end;
$$;

revoke all on function public.tafi_admin_list_stock_requests(uuid) from public;
grant execute on function public.tafi_admin_list_stock_requests(uuid) to anon, authenticated;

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
  v_tafi_admin_id uuid;
  v_request record;
  v_request_count integer;
  v_branch_count integer;
  v_request_date_count integer;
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

  select count(*)::integer,
    count(distinct request.branch_id)::integer,
    count(distinct (request.created_at at time zone 'Asia/Manila')::date)::integer
  into v_request_count, v_branch_count, v_request_date_count
  from public.branch_stock_requests as request
  where request.id = any(p_request_ids);

  if v_request_count <> cardinality(p_request_ids) then
    raise exception 'One or more stock requests are missing or duplicated';
  end if;
  if v_branch_count <> 1 or v_request_date_count <> 1 then
    raise exception 'Requests must belong to the same branch and request date';
  end if;

  for v_request in
    select request.id, request.stock_inventory_id,
      request.quantity_requested, request.status
    from public.branch_stock_requests as request
    where request.id = any(p_request_ids)
    order by request.stock_inventory_id, request.id
    for update
  loop
    if v_request.status <> 'pending' then
      raise exception 'Only pending stock requests can be marked delivered';
    end if;
    if v_request.quantity_requested is null
      or v_request.quantity_requested <= 0
      or v_request.quantity_requested <> trunc(v_request.quantity_requested) then
      raise exception 'Requested quantity must be a whole number greater than zero';
    end if;

    perform public.tafi_admin_deduct_stock_inventory(
      v_request.stock_inventory_id,
      v_request.quantity_requested
    );

    update public.branch_stock_requests
    set status = 'delivered',
        quantity_delivered = v_request.quantity_requested,
        delivered_at = now(),
        delivered_by_tafi_admin_id = v_tafi_admin_id
    where id = v_request.id;
  end loop;

  return v_request_count;
end;
$$;

revoke all on function public.tafi_admin_deliver_stock_requests(uuid, uuid[]) from public;
grant execute on function public.tafi_admin_deliver_stock_requests(uuid, uuid[]) to anon, authenticated;

commit;
