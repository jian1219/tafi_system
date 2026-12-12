-- Run after branch_stock_request_buffer.sql and tafi_stock_request_preparation.sql.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_stock_request_preparations') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Install stock request, branch inventory, preparation, and TAFI Admin session migrations first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'branch_stock_requests'
      and column_name = 'request_group_id'
  ) or not exists (
    select 1
    from information_schema.columns
    
    where table_schema = 'public'
      and table_name = 'branch_stock_requests'
      and column_name = 'quantity_requested_base'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'branch_stock_requests'
      and column_name = 'quantity_buffer'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'branch_stock_requests'
      and column_name = 'branch_current_stock'
  ) then
    raise exception
      'Run branch_stock_request_batches.sql and branch_stock_request_buffer.sql before this migration.';
  end if;
end;
$$;

create or replace function public.tafi_admin_add_stock_request_preparation_item(
  p_session_token uuid,
  p_preparation_id uuid,
  p_stock_inventory_id uuid,
  p_quantity_requested numeric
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
  quantity_requested_base numeric,
  quantity_buffer numeric,
  quantity_requested numeric,
  branch_current_stock numeric,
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
declare
  v_preparation record;
  v_stock record;
  v_request_id uuid;
  v_request_group_id uuid := gen_random_uuid();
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
    raise exception 'Select a stock item to add.';
  end if;
  if p_quantity_requested is null
    or p_quantity_requested <= 0
    or p_quantity_requested <> trunc(p_quantity_requested)
    or p_quantity_requested > 99999999999 then
    raise exception 'Requested quantity must be a whole number from 1 to 99,999,999,999.';
  end if;

  select preparation.branch_id, preparation.status
  into v_preparation
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
  for update;
  if not found or v_preparation.status <> 'preparing' then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  select stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         stock.available
  into v_stock
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id;
  if not found then
    raise exception 'The selected TAFI stock item was not found.';
  end if;

  if exists (
    select 1
    from public.branch_stock_requests as request
    where request.preparation_id = p_preparation_id
      and request.stock_inventory_id = p_stock_inventory_id
  ) then
    raise exception 'This stock item is already included in the preparation.';
  end if;
  if exists (
    select 1
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = p_preparation_id
      and item.stock_inventory_id = p_stock_inventory_id
  ) then
    raise exception 'Prepared barcode lines already exist for this stock item.';
  end if;

  insert into public.branch_stock_requests (
    request_group_id,
    branch_id,
    stock_inventory_id,
    quantity_requested_base,
    quantity_buffer,
    quantity_requested,
    branch_current_stock,
    status,
    preparation_id
  )
  values (
    v_request_group_id,
    v_preparation.branch_id,
    p_stock_inventory_id,
    p_quantity_requested,
    0,
    p_quantity_requested,
    coalesce((
      select branch_stock.available
      from public.branch_inventory as branch_stock
      where branch_stock.branch_id = v_preparation.branch_id
        and branch_stock.stock_inventory_id = p_stock_inventory_id
    ), 0),
    'preparing',
    p_preparation_id
  )
  returning id into v_request_id;

  return query
  select request.id,
         request.request_group_id,
         request.branch_id,
         branch.name,
         request.stock_inventory_id,
         v_stock.stock_no,
         v_stock.item_description,
         v_stock.unit_of_measure,
         request.quantity_requested_base,
         request.quantity_buffer,
         request.quantity_requested,
         request.branch_current_stock,
         v_stock.available,
         request.status,
         request.quantity_delivered,
         request.quantity_received,
         request.received_at,
         request.created_at,
         request.preparation_id
  from public.branch_stock_requests as request
  join public.branch as branch
    on branch.id = request.branch_id
  where request.id = v_request_id;
end;
$$;

revoke all on function public.tafi_admin_add_stock_request_preparation_item(
  uuid, uuid, uuid, numeric
) from public;
grant execute on function public.tafi_admin_add_stock_request_preparation_item(
  uuid, uuid, uuid, numeric
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
