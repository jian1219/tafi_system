-- TAFI SYSTEM SUPABASE SCHEMA - PART 23 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: tafi_stock_inventory_barcode_balance.sql =====
-- Run after tafi_stock_inventory.sql, tafi_admin_stock_in_scans.sql,
-- branch_inventory.sql, branch_stock_requests.sql,
-- stock_request_delivery_receipt.sql, and branch_stock_request_batches.sql.
-- Makes tafi_stock_inventory.available the stored total of barcode scan counts.
begin;

do $$
begin
  if to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.branch_stock_receipt_history') is null then
    raise exception 'Install TAFI Stock Inventory, Barcode Inventory, and Branch Stock Request migrations before this migration.';
  end if;
end;
$$;

drop function if exists public.tafi_admin_list_stock_inventory(uuid);
drop function if exists public.accountant_list_tafi_stock_inventory(uuid);
drop function if exists public.branch_admin_list_tafi_stock_items(uuid);
drop function if exists public.tafi_admin_create_stock_inventory(uuid, uuid, numeric);
drop function if exists public.tafi_admin_create_stock_inventory(uuid, uuid);

alter table public.tafi_stock_inventory
  drop column if exists available,
  drop column if exists onhand,
  drop column if exists allocated;

alter table public.tafi_stock_inventory
  add column available numeric(14, 3) not null default 0;

alter table public.tafi_stock_inventory
  drop constraint if exists tafi_stock_inventory_available_whole_check,
  add constraint tafi_stock_inventory_available_whole_check
    check (available >= 0 and available = trunc(available));

create or replace function public.tafi_sync_stock_available_for_stock_no(
  p_stock_no text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform 1
  from public.tafi_stock_inventory as stock
  where stock.stock_no = p_stock_no
  for update;

  update public.tafi_stock_inventory as stock
  set available = coalesce((
    select sum(saved.scan_count)::numeric
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = p_stock_no
  ), 0::numeric)
  where stock.stock_no = p_stock_no;
end;
$$;

create or replace function public.tafi_sync_stock_available_from_scan_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform public.tafi_sync_stock_available_for_stock_no(new.stock_no);
  elsif tg_op = 'DELETE' then
    perform public.tafi_sync_stock_available_for_stock_no(old.stock_no);
  else
    if old.stock_no is distinct from new.stock_no then
      perform public.tafi_sync_stock_available_for_stock_no(old.stock_no);
    end if;
    perform public.tafi_sync_stock_available_for_stock_no(new.stock_no);
  end if;

  return null;
end;
$$;

create or replace function public.tafi_sync_stock_available_after_stock_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_sync_stock_available_for_stock_no(new.stock_no);
  return null;
end;
$$;

drop trigger if exists tafi_stock_scan_available_sync
  on public.tafi_admin_stock_in_scans;
create trigger tafi_stock_scan_available_sync
after insert or update or delete on public.tafi_admin_stock_in_scans
for each row execute function public.tafi_sync_stock_available_from_scan_change();

drop trigger if exists tafi_stock_item_available_sync
  on public.tafi_stock_inventory;
create trigger tafi_stock_item_available_sync
after insert or update of stock_no on public.tafi_stock_inventory
for each row execute function public.tafi_sync_stock_available_after_stock_change();

update public.tafi_stock_inventory as stock
set available = coalesce((
  select sum(saved.scan_count)::numeric
  from public.tafi_admin_stock_in_scans as saved
  where saved.stock_no = stock.stock_no
), 0::numeric);

create or replace function public.tafi_admin_deduct_stock_inventory(
  p_stock_inventory_id uuid,
  p_quantity numeric
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stock_no text;
  v_available numeric;
  v_remaining bigint;
  v_deduct bigint;
  v_barcode record;
begin
  if p_quantity is null or p_quantity <= 0 or p_quantity <> trunc(p_quantity) then
    raise exception 'Delivery quantity must be a whole number greater than zero';
  end if;

  select stock.stock_no
  into v_stock_no
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id;

  if not found then
    raise exception 'TAFI stock item was not found';
  end if;

  for v_barcode in
    select saved.barcode
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock_no
      and saved.scan_count > 0
    order by saved.barcode
    for update
  loop
    null;
  end loop;

  select stock.available
  into v_available
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id
  for update;

  if v_available < p_quantity then
    raise exception 'Delivered quantity exceeds current available TAFI stock';
  end if;

  v_remaining := p_quantity::bigint;
  for v_barcode in
    select saved.barcode, saved.scan_count
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock_no
      and saved.scan_count > 0
    order by saved.barcode
    for update
  loop
    exit when v_remaining = 0;
    v_deduct := least(v_barcode.scan_count, v_remaining);

    update public.tafi_admin_stock_in_scans
    set scan_count = scan_count - v_deduct,
        updated_at = now()
    where barcode = v_barcode.barcode;

    v_remaining := v_remaining - v_deduct;
  end loop;

  if v_remaining <> 0 then
    raise exception 'Barcode Inventory does not contain enough stock to fulfill this delivery';
  end if;
end;
$$;

revoke all on function public.tafi_sync_stock_available_for_stock_no(text) from public, anon, authenticated;
revoke all on function public.tafi_sync_stock_available_from_scan_change() from public, anon, authenticated;
revoke all on function public.tafi_sync_stock_available_after_stock_change() from public, anon, authenticated;
revoke all on function public.tafi_admin_deduct_stock_inventory(uuid, numeric) from public, anon, authenticated;

create function public.tafi_admin_list_stock_inventory(p_session_token uuid)
returns table (
  stock_inventory_id uuid,
  inventory_id uuid,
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
    select 1 from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select stock.id, stock.inventory_id, stock.stock_no, stock.item_description,
         stock.unit_of_measure, inventory.category, stock.available, stock.created_at
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory on inventory.id = stock.inventory_id
  order by inventory.stock_no, stock.created_at desc;
end;
$$;

create function public.accountant_list_tafi_stock_inventory(p_session_token uuid)
returns table (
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
    select 1 from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select stock.id, stock.stock_no, stock.item_description, stock.unit_of_measure,
         inventory.category, stock.available, stock.created_at
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory on inventory.id = stock.inventory_id
  order by inventory.stock_no, stock.created_at desc;
end;
$$;

create function public.branch_admin_list_tafi_stock_items(p_session_token uuid)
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
    select 1 from public.branch_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select stock.id, stock.stock_no, stock.item_description, stock.unit_of_measure,
         inventory.category, stock.available
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory on inventory.id = stock.inventory_id
  order by inventory.category, stock.stock_no;
end;
$$;

create function public.tafi_admin_create_stock_inventory(
  p_session_token uuid,
  p_inventory_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stock_inventory_id uuid;
begin
  if not exists (
    select 1 from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_inventory_id is null then
    raise exception 'An inventory item is required';
  end if;

  insert into public.tafi_stock_inventory (
    inventory_id, stock_no, item_description, unit_of_measure
  )
  select inventory.id, inventory.stock_no, inventory.item_description,
         inventory.unit_of_measure
  from public.inventory_information as inventory
  where inventory.id = p_inventory_id
  returning id into v_stock_inventory_id;

  if not found then
    raise exception 'The selected inventory item does not exist';
  end if;
  return v_stock_inventory_id;
end;
$$;

revoke all on function public.tafi_admin_list_stock_inventory(uuid) from public;
revoke all on function public.accountant_list_tafi_stock_inventory(uuid) from public;
revoke all on function public.branch_admin_list_tafi_stock_items(uuid) from public;
revoke all on function public.tafi_admin_create_stock_inventory(uuid, uuid) from public;
grant execute on function public.tafi_admin_list_stock_inventory(uuid) to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_inventory(uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_tafi_stock_items(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_create_stock_inventory(uuid, uuid) to anon, authenticated;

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
  if p_quantity_requested is null or p_quantity_requested <= 0
    or p_quantity_requested <> trunc(p_quantity_requested) then
    raise exception 'Requested quantity must be a whole number greater than zero';
  end if;

  insert into public.branch_stock_requests (
    branch_id, stock_inventory_id, quantity_requested
  )
  values (v_branch_id, p_stock_inventory_id, p_quantity_requested)
  returning id into v_request_id;
  return v_request_id;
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
    left join public.tafi_stock_inventory as stock on stock.id = item.stock_inventory_id
    where stock.id is null
  ) then
    raise exception 'A selected TAFI stock item no longer exists';
  end if;

  v_request_group_id := gen_random_uuid();
  insert into public.branch_stock_requests (
    request_group_id, branch_id, stock_inventory_id, quantity_requested
  )
  select v_request_group_id, v_branch_id, item.stock_inventory_id, item.quantity_requested
  from jsonb_to_recordset(p_items) as item(stock_inventory_id uuid, quantity_requested numeric);
  return v_request_group_id;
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
  join public.branch_admin as branch_admin on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();
  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_quantity_received is null or p_quantity_received < 0
    or p_quantity_received <> trunc(p_quantity_received) then
    raise exception 'Counted quantity must be a whole number zero or greater';
  end if;

  select request.stock_inventory_id, request.quantity_requested,
         request.quantity_delivered, request.status
  into v_stock_inventory_id, v_quantity_requested, v_quantity_delivered, v_status
  from public.branch_stock_requests as request
  where request.id = p_request_id and request.branch_id = v_branch_id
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
    request_id, branch_id, stock_inventory_id, quantity_requested,
    quantity_delivered, quantity_received, received_by_branch_admin_id
  )
  values (
    p_request_id, v_branch_id, v_stock_inventory_id, v_quantity_requested,
    v_quantity_delivered, p_quantity_received, v_branch_admin_id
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
  select admin_session.tafi_admin_id into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();
  if not found then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_quantity_delivered is null or p_quantity_delivered <= 0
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
  if v_quantity_requested is null or v_quantity_requested <= 0
    or v_quantity_requested <> trunc(v_quantity_requested) then
    raise exception 'Requested quantity must be a whole number greater than zero';
  end if;
  if p_quantity_delivered > v_quantity_requested then
    raise exception 'Delivered quantity cannot exceed the requested quantity';
  end if;

  perform public.tafi_admin_deduct_stock_inventory(v_stock_inventory_id, p_quantity_delivered);
  update public.branch_stock_requests
  set status = 'delivered',
      quantity_delivered = p_quantity_delivered,
      delivered_at = now(),
      delivered_by_tafi_admin_id = v_tafi_admin_id
  where id = p_request_id;
  return p_request_id;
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
  v_tafi_admin_id uuid;
  v_request record;
  v_found_request boolean := false;
begin
  select admin_session.tafi_admin_id into v_tafi_admin_id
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
    if v_request.quantity_requested is null or v_request.quantity_requested <= 0
      or v_request.quantity_requested <> trunc(v_request.quantity_requested) then
      raise exception 'Requested quantity must be a whole number greater than zero';
    end if;
    perform public.tafi_admin_deduct_stock_inventory(
      v_request.stock_inventory_id, v_request.quantity_requested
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
  select admin_session.tafi_admin_id into v_tafi_admin_id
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
    if v_request.quantity_requested is null or v_request.quantity_requested <= 0
      or v_request.quantity_requested <> trunc(v_request.quantity_requested) then
      raise exception 'Requested quantity must be a whole number greater than zero';
    end if;
    perform public.tafi_admin_deduct_stock_inventory(
      v_request.stock_inventory_id, v_request.quantity_requested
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

revoke all on function public.branch_admin_create_stock_request_batch(uuid, jsonb) from public;
revoke all on function public.branch_admin_create_stock_request(uuid, uuid, numeric) from public;
revoke all on function public.branch_admin_receive_stock_request(uuid, uuid, numeric) from public;
revoke all on function public.tafi_admin_deliver_stock_request(uuid, uuid, numeric) from public;
revoke all on function public.tafi_admin_deliver_stock_request_group(uuid, uuid) from public;
revoke all on function public.tafi_admin_deliver_stock_requests(uuid, uuid[]) from public;
grant execute on function public.branch_admin_create_stock_request_batch(uuid, jsonb) to anon, authenticated;
grant execute on function public.branch_admin_create_stock_request(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.branch_admin_receive_stock_request(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.tafi_admin_deliver_stock_request(uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.tafi_admin_deliver_stock_request_group(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_deliver_stock_requests(uuid, uuid[]) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_stock_records_total_price.sql =====
-- Run after tafi_stock_records_price.sql and
-- tafi_admin_stock_in_scan_total_price_editable.sql.
begin;

do $$
begin
  if to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null
    or to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regprocedure('public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric)') is null
    or to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null
    or to_regprocedure('public.accountant_list_tafi_stock_in_records(uuid, date, date)') is null
    or to_regprocedure('public.accountant_list_tafi_stock_out_records(uuid, date, date)') is null then
    raise exception 'Install TAFI Admin barcode, stock record, and Accountant barcode migrations first.';
  end if;
end;
$$;

do $$
begin
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'stock_in_records'
      and column_name = 'price'
      and numeric_precision is not null
  ) then
    alter table public.stock_in_records
      alter column price type numeric;
  end if;

  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'stock_out_records'
      and column_name = 'price'
      and numeric_precision is not null
  ) then
    alter table public.stock_out_records
      alter column price type numeric;
  end if;
end;
$$;

alter table public.stock_in_records
  add column if not exists total_price numeric
  generated always as (round(price * stock_in_count, 2)) stored;
alter table public.stock_out_records
  add column if not exists total_price numeric
  generated always as (round(price * stock_out_count, 2)) stored;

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
  total_price numeric,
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
         saved.total_price,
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
  total_price numeric,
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
         saved.total_price,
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
  total_price numeric,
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
         saved.total_price,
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
  total_price numeric,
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
         saved.total_price,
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

create or replace function public.tafi_admin_update_stock_in_scan_total_price(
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
    or p_total_price > 99999999999999999999999999999.99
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

revoke all on function public.tafi_admin_list_stock_in_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_stock_in_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_stock_in_scan_total_price(uuid, text, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: accountant_inventory_stock_card_edit.sql =====
-- Run after accountant_inventory_stock_card.sql and tafi_stock_records_total_price.sql.
begin;

do $$
begin
  if to_regclass('public.accountant_inventory_stock_card') is null
    or to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null then
    raise exception 'Install Accountant stock card and TAFI stock-in/out tables before this migration.';
  end if;
end;
$$;

alter table public.stock_in_records
  add column if not exists reference text,
  add column if not exists description text;

alter table public.stock_out_records
  add column if not exists branch text not null default '',
  add column if not exists reference text,
  add column if not exists description text;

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
  total_price numeric,
  date date,
  reference text,
  description text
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
         saved.total_price,
         saved.date,
         saved.reference,
         saved.description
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
  branch text,
  stock_out_count bigint,
  price numeric,
  total_price numeric,
  date date,
  reference text,
  description text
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
         saved.branch,
         saved.stock_out_count,
         saved.price,
         saved.total_price,
         saved.date,
         saved.reference,
         saved.description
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

create or replace function public.accountant_update_inventory_stock_card_metadata(
  p_session_token uuid,
  p_stock_card_record_ids uuid[],
  p_stock_in_barcodes text[],
  p_stock_in_dates date[],
  p_stock_out_barcodes text[],
  p_stock_out_dates date[],
  p_reference text,
  p_description text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_requested_stock_card_count integer;
  v_updated_stock_card_count integer;
  v_requested_stock_in_count integer;
  v_updated_stock_in_count integer;
  v_requested_stock_out_count integer;
  v_updated_stock_out_count integer;
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if coalesce(cardinality(p_stock_in_barcodes), 0)
    <> coalesce(cardinality(p_stock_in_dates), 0) then
    raise exception 'Inventory record keys are invalid';
  end if;

  if coalesce(cardinality(p_stock_out_barcodes), 0)
    <> coalesce(cardinality(p_stock_out_dates), 0) then
    raise exception 'Inventory record keys are invalid';
  end if;

  select count(distinct requested.id)
  into v_requested_stock_card_count
  from unnest(coalesce(p_stock_card_record_ids, array[]::uuid[])) as requested(id)
  where requested.id is not null;

  if v_requested_stock_card_count
    <> coalesce(cardinality(p_stock_card_record_ids), 0) then
    raise exception 'Stock card record IDs are invalid or duplicated';
  end if;

  select count(*)
  into v_requested_stock_in_count
  from (
    select distinct requested.barcode, requested.stock_date
    from unnest(
      coalesce(p_stock_in_barcodes, array[]::text[]),
      coalesce(p_stock_in_dates, array[]::date[])
    ) as requested(barcode, stock_date)
    where requested.barcode is not null
      and requested.stock_date is not null
  ) as requested;

  if v_requested_stock_in_count
    <> coalesce(cardinality(p_stock_in_barcodes), 0) then
    raise exception 'Stock-in record keys are invalid or duplicated';
  end if;

  select count(*)
  into v_requested_stock_out_count
  from (
    select distinct requested.barcode, requested.stock_date
    from unnest(
      coalesce(p_stock_out_barcodes, array[]::text[]),
      coalesce(p_stock_out_dates, array[]::date[])
    ) as requested(barcode, stock_date)
    where requested.barcode is not null
      and requested.stock_date is not null
  ) as requested;

  if v_requested_stock_out_count
    <> coalesce(cardinality(p_stock_out_barcodes), 0) then
    raise exception 'Stock-out record keys are invalid or duplicated';
  end if;

  if v_requested_stock_card_count = 0
    and v_requested_stock_in_count = 0
    and v_requested_stock_out_count = 0 then
    raise exception 'No stock card records were selected';
  end if;

  if v_requested_stock_card_count > 0 then
    update public.accountant_inventory_stock_card as record
    set reference = nullif(btrim(p_reference), ''),
        description = nullif(btrim(p_description), '')
    where record.id = any(coalesce(p_stock_card_record_ids, array[]::uuid[]));

    get diagnostics v_updated_stock_card_count = row_count;
    if v_updated_stock_card_count <> v_requested_stock_card_count then
      raise exception 'One or more stock card records could not be updated';
    end if;
  end if;

  if v_requested_stock_in_count > 0 then
    update public.stock_in_records as record
    set reference = nullif(btrim(p_reference), ''),
        description = nullif(btrim(p_description), '')
    where exists (
      select 1
      from unnest(
        coalesce(p_stock_in_barcodes, array[]::text[]),
        coalesce(p_stock_in_dates, array[]::date[])
      ) as requested(barcode, stock_date)
      where requested.barcode = record.barcode
        and requested.stock_date = record.date
    );

    get diagnostics v_updated_stock_in_count = row_count;
    if v_updated_stock_in_count <> v_requested_stock_in_count then
      raise exception 'One or more stock-in records could not be updated';
    end if;
  end if;

  if v_requested_stock_out_count > 0 then
    update public.stock_out_records as record
    set reference = nullif(btrim(p_reference), ''),
        description = nullif(btrim(p_description), '')
    where exists (
      select 1
      from unnest(
        coalesce(p_stock_out_barcodes, array[]::text[]),
        coalesce(p_stock_out_dates, array[]::date[])
      ) as requested(barcode, stock_date)
      where requested.barcode = record.barcode
        and requested.stock_date = record.date
    );

    get diagnostics v_updated_stock_out_count = row_count;
    if v_updated_stock_out_count <> v_requested_stock_out_count then
      raise exception 'One or more stock-out records could not be updated';
    end if;
  end if;
end;
$$;

revoke all on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  from public, anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_in_records(uuid, date, date)
  to anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  from public, anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  to anon, authenticated;

revoke all on function public.accountant_update_inventory_stock_card_metadata(
  uuid, uuid[], text[], date[], text[], date[], text, text
) from public, anon, authenticated;
grant execute on function public.accountant_update_inventory_stock_card_metadata(
  uuid, uuid[], text[], date[], text[], date[], text, text
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_bulk_barcode_price.sql =====
-- Run after tafi_stock_records_total_price.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.stock_in_records') is null
    or to_regclass('public.stock_out_records') is null
    or to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') is null then
    raise exception 'Install TAFI Admin barcode and stock-record price migrations first.';
  end if;
end;
$$;

create or replace function public.tafi_admin_update_stock_in_scan_prices_by_stock_no(
  p_session_token uuid,
  p_stock_no text,
  p_unit_price numeric
)
returns table (updated_count integer)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_stock_no text := nullif(btrim(p_stock_no), '');
  v_updated_barcodes text[];
  v_updated_count integer;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  if v_stock_no is null then
    raise exception 'A stock number is required.';
  end if;

  if p_unit_price is null or p_unit_price < 0
    or p_unit_price > 99999999999999999999999999999.99
    or p_unit_price <> round(p_unit_price, 2) then
    raise exception 'Per item price must be zero or greater and have no more than two decimal places.';
  end if;

  perform 1
  from public.tafi_admin_stock_in_scans as saved
  where saved.stock_no = v_stock_no
  order by saved.barcode
  for update;

  if not found then
    raise exception 'No barcode items were found for this stock number.';
  end if;

  if exists (
    select 1
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock_no
      and saved.price is null
      and saved.scan_count <= 0
  ) then
    raise exception 'Every barcode for this stock number must have a positive item count before setting its per item price.';
  end if;

  if exists (
    select 1
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock_no
      and saved.price is null
      and p_unit_price * saved.scan_count
        > 99999999999999999999999999999.99
  ) then
    raise exception 'The calculated total price exceeds the supported limit.';
  end if;

  with updated_scans as (
    update public.tafi_admin_stock_in_scans as saved
    set price = p_unit_price,
        updated_at = now()
    where saved.stock_no = v_stock_no
      and saved.price is null
    returning saved.barcode
  )
  select array_agg(updated_scans.barcode), count(*)::integer
  into v_updated_barcodes, v_updated_count
  from updated_scans;

  if v_updated_count = 0 then
    raise exception 'All barcode items for this stock number already have a per item price.';
  end if;

  update public.stock_in_records as saved
  set price = p_unit_price
  where saved.barcode = any(v_updated_barcodes);

  update public.stock_out_records as saved
  set price = p_unit_price
  where saved.barcode = any(v_updated_barcodes);

  return query select v_updated_count;
end;
$$;

revoke all on function public.tafi_admin_update_stock_in_scan_prices_by_stock_no(uuid, text, numeric)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_update_stock_in_scan_prices_by_stock_no(uuid, text, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_manual_stock_inventory.sql =====
-- Run after tafi_stock_inventory_barcode_balance.sql and
-- tafi_admin_inventory_item_management.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Run the TAFI stock inventory, barcode scan, and TAFI Admin migrations first.';
  end if;

  if to_regprocedure('public.tafi_sync_stock_available_for_stock_no(text)') is null then
    raise exception 'Run tafi_stock_inventory_barcode_balance.sql before this migration.';
  end if;

  if to_regprocedure('public.tafi_admin_create_stock_inventory_for_catalog_item()') is null then
    raise exception 'Run tafi_admin_inventory_item_management.sql before this migration.';
  end if;

  if to_regprocedure('public.tafi_sync_stock_available_from_scan_change()') is null
    or to_regprocedure('public.tafi_sync_stock_available_after_stock_change()') is null
    or to_regprocedure('public.tafi_admin_deduct_stock_inventory(uuid, numeric)') is null then
    raise exception 'The stock balance synchronization or delivery function is missing.';
  end if;
end;
$$;

create table if not exists public.inventory_add_manually_history (
  id uuid primary key default gen_random_uuid(),
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  manually_add bigint not null check (manually_add > 0),
  date date not null,
  created_at timestamptz not null default now()
);

create index if not exists inventory_add_manually_history_date_idx
  on public.inventory_add_manually_history (date desc, created_at desc);

alter table public.inventory_add_manually_history enable row level security;
revoke all on table public.inventory_add_manually_history from public, anon, authenticated;

alter table public.tafi_stock_inventory
  add column if not exists manual_available numeric(14, 3) not null default 0;

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.tafi_stock_inventory'::regclass
      and conname = 'tafi_stock_inventory_manual_available_whole_check'
  ) then
    alter table public.tafi_stock_inventory
      add constraint tafi_stock_inventory_manual_available_whole_check
      check (manual_available >= 0 and manual_available = trunc(manual_available));
  end if;
end;
$$;

create or replace function public.tafi_sync_stock_available_for_stock_no(
  p_stock_no text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform 1
  from public.tafi_stock_inventory as stock
  where stock.stock_no = p_stock_no
  for update;

  update public.tafi_stock_inventory as stock
  set available = coalesce((
    select sum(saved.scan_count)::numeric
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = p_stock_no
  ), 0::numeric) + stock.manual_available
  where stock.stock_no = p_stock_no;
end;
$$;

drop trigger if exists tafi_stock_item_available_sync
  on public.tafi_stock_inventory;
create trigger tafi_stock_item_available_sync
after insert or update of stock_no, manual_available
on public.tafi_stock_inventory
for each row
execute function public.tafi_sync_stock_available_after_stock_change();

update public.tafi_stock_inventory as stock
set available = coalesce((
  select sum(saved.scan_count)::numeric
  from public.tafi_admin_stock_in_scans as saved
  where saved.stock_no = stock.stock_no
), 0::numeric) + stock.manual_available;

drop function if exists public.tafi_admin_add_manual_stock_inventory(uuid, uuid, numeric);
drop function if exists public.tafi_admin_add_manual_stock_inventory(uuid, uuid, numeric, date);

create function public.tafi_admin_add_manual_stock_inventory(
  p_session_token uuid,
  p_stock_inventory_id uuid,
  p_quantity numeric,
  p_date date default current_date
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_manual_available numeric;
  v_available numeric;
  v_stock_no text;
  v_item_description text;
  v_unit_of_measure text;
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

  if p_date is null then
    raise exception 'A manual stock addition date is required.';
  end if;

  if p_quantity is null
    or p_quantity <= 0
    or p_quantity <> trunc(p_quantity)
    or p_quantity > 99999999999 then
    raise exception 'Quantity to add must be a whole number greater than zero.';
  end if;

  select stock.manual_available,
         stock.available,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure
  into v_manual_available, v_available,
       v_stock_no, v_item_description, v_unit_of_measure
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id
  for update;

  if not found then
    raise exception 'The selected TAFI stock item no longer exists.';
  end if;

  if v_manual_available > 99999999999 - p_quantity then
    raise exception 'The manual quantity would exceed the maximum supported stock balance.';
  end if;

  if v_available > 99999999999 - p_quantity then
    raise exception 'The quantity would exceed the maximum supported stock balance.';
  end if;

  update public.tafi_stock_inventory
  set manual_available = manual_available + p_quantity
  where id = p_stock_inventory_id;

  insert into public.inventory_add_manually_history (
    stock_no,
    item_description,
    unit_of_measure,
    manually_add,
    date
  )
  values (
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    p_quantity::bigint,
    p_date
  );

  select stock.available
  into v_available
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id;

  return v_available;
end;
$$;

create or replace function public.tafi_admin_list_manual_stock_inventory_history(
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
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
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

create or replace function public.tafi_admin_deduct_stock_inventory(
  p_stock_inventory_id uuid,
  p_quantity numeric
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stock_no text;
  v_available numeric;
  v_manual_available numeric;
  v_remaining bigint;
  v_deduct bigint;
  v_barcode record;
begin
  if p_quantity is null or p_quantity <= 0 or p_quantity <> trunc(p_quantity) then
    raise exception 'Delivery quantity must be a whole number greater than zero';
  end if;

  select stock.stock_no
  into v_stock_no
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id;

  if not found then
    raise exception 'TAFI stock item was not found';
  end if;

  for v_barcode in
    select saved.barcode
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock_no
      and saved.scan_count > 0
    order by saved.barcode
    for update
  loop
    null;
  end loop;

  select stock.available, stock.manual_available
  into v_available, v_manual_available
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id
  for update;

  if v_available < p_quantity then
    raise exception 'Delivered quantity exceeds current available TAFI stock';
  end if;

  v_remaining := p_quantity::bigint;
  for v_barcode in
    select saved.barcode, saved.scan_count
    from public.tafi_admin_stock_in_scans as saved
    where saved.stock_no = v_stock_no
      and saved.scan_count > 0
    order by saved.barcode
    for update
  loop
    exit when v_remaining = 0;
    v_deduct := least(v_barcode.scan_count, v_remaining);

    update public.tafi_admin_stock_in_scans
    set scan_count = scan_count - v_deduct,
        updated_at = now()
    where barcode = v_barcode.barcode;

    v_remaining := v_remaining - v_deduct;
  end loop;

  if v_remaining > 0 then
    if v_manual_available < v_remaining then
      raise exception 'Barcode and manual stock do not contain enough quantity to fulfill this delivery';
    end if;

    update public.tafi_stock_inventory
    set manual_available = manual_available - v_remaining
    where id = p_stock_inventory_id;
  end if;
end;
$$;

revoke all on function public.tafi_sync_stock_available_for_stock_no(text)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_add_manual_stock_inventory(uuid, uuid, numeric, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_manual_stock_inventory_history(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_deduct_stock_inventory(uuid, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_add_manual_stock_inventory(uuid, uuid, numeric, date)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_manual_stock_inventory_history(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_stock_in_scan_count_edit.sql =====
-- Run after tafi_admin_stock_in_scans.sql and tafi_stock_inventory_barcode_balance.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Install TAFI Admin barcode inventory and session migrations first.';
  end if;

  if not exists (
    select 1
    from pg_trigger
    where tgrelid = 'public.tafi_admin_stock_in_scans'::regclass
      and tgname = 'tafi_stock_scan_available_sync'
      and not tgisinternal
  ) then
    raise exception 'Install tafi_stock_inventory_barcode_balance.sql before this migration.';
  end if;
end;
$$;

do $$
declare
  v_function record;
begin
  for v_function in
    select p.oid::regprocedure as signature
    from pg_proc as p
    join pg_namespace as n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = 'tafi_admin_update_stock_inventory_available'
  loop
    execute format('drop function %s', v_function.signature);
  end loop;
end;
$$;

create or replace function public.tafi_admin_update_stock_in_scan_count(
  p_session_token uuid,
  p_barcode text,
  p_scan_count bigint
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_updated_count bigint;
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

  if p_scan_count is null or p_scan_count < 0 or p_scan_count > 99999999999 then
    raise exception 'Item count must be a whole number from 0 to 99,999,999,999.';
  end if;

  update public.tafi_admin_stock_in_scans as saved
  set scan_count = p_scan_count,
      updated_at = now()
  where saved.barcode = v_barcode
  returning saved.scan_count into v_updated_count;

  if not found then
    raise exception 'The barcode was not found in Barcode Inventory.';
  end if;

  return v_updated_count;
end;
$$;

create or replace function public.tafi_admin_delete_stock_in_scan(
  p_session_token uuid,
  p_barcode text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_scan_count bigint;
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

  select saved.scan_count
  into v_scan_count
  from public.tafi_admin_stock_in_scans as saved
  where saved.barcode = v_barcode
  for update;

  if not found then
    raise exception 'The barcode was not found in Barcode Inventory.';
  end if;
  if v_scan_count <> 0 then
    raise exception 'Only barcode items with a count of zero can be deleted.';
  end if;

  delete from public.tafi_admin_stock_in_scans as saved
  where saved.barcode = v_barcode;

  return v_barcode;
end;
$$;

revoke all on function public.tafi_admin_update_stock_in_scan_count(uuid, text, bigint)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_delete_stock_in_scan(uuid, text)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_update_stock_in_scan_count(uuid, text, bigint)
  to anon, authenticated;
grant execute on function public.tafi_admin_delete_stock_in_scan(uuid, text)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
