-- Run after branch_stock_request_buffer.sql and tafi_stock_request_preparation.sql.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.tafi_stock_request_preparations') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Install stock request, preparation, and TAFI Admin session migrations first.';
  end if;

  if not exists (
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
  ) then
    raise exception
      'Run branch_stock_request_buffer.sql before this migration.';
  end if;
end;
$$;

create or replace function public.tafi_admin_update_stock_request_preparation_quantity(
  p_session_token uuid,
  p_preparation_id uuid,
  p_stock_inventory_id uuid,
  p_requested_quantity numeric
)
returns table (
  request_id uuid,
  quantity_requested_base numeric,
  quantity_buffer numeric,
  quantity_requested numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request_count integer;
  v_request_index integer := 0;
  v_total_buffer numeric;
  v_remaining_base numeric;
  v_allocated_base numeric;
  v_request record;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_requested_quantity is null
    or p_requested_quantity <= 0
    or p_requested_quantity <> trunc(p_requested_quantity) then
    raise exception 'Requested quantity must be a whole number greater than zero.';
  end if;

  perform 1
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
    and preparation.status = 'preparing'
  for update;
  if not found then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  perform request.id
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.stock_inventory_id = p_stock_inventory_id
  order by request.created_at, request.id
  for update;

  select count(*)::integer, coalesce(sum(request.quantity_buffer), 0)
  into v_request_count, v_total_buffer
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.stock_inventory_id = p_stock_inventory_id;

  if v_request_count = 0 then
    raise exception 'The requested stock item was not found in this preparation.';
  end if;

  if exists (
    select 1
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = p_preparation_id
      and item.stock_inventory_id = p_stock_inventory_id
  ) then
    raise exception 'Requested quantity cannot be changed after this item has been scanned.';
  end if;

  if p_requested_quantity < v_total_buffer + v_request_count then
    raise exception
      'Requested quantity must be at least % to preserve the existing buffer and request lines.',
      v_total_buffer + v_request_count;
  end if;

  v_remaining_base := p_requested_quantity - v_total_buffer;

  -- Keep earlier request lines where possible; decreases are taken from later lines first.
  for v_request in
    select request.id,
           request.quantity_requested_base,
           request.quantity_buffer
    from public.branch_stock_requests as request
    where request.preparation_id = p_preparation_id
      and request.stock_inventory_id = p_stock_inventory_id
    order by request.created_at, request.id
  loop
    v_request_index := v_request_index + 1;
    if v_request_index < v_request_count then
      v_allocated_base := least(
        v_request.quantity_requested_base,
        v_remaining_base - (v_request_count - v_request_index)
      );
    else
      v_allocated_base := v_remaining_base;
    end if;

    if v_allocated_base < 1
      or v_allocated_base + v_request.quantity_buffer > 99999999999 then
      raise exception
        'The requested quantity cannot be distributed across the original request lines.';
    end if;

    update public.branch_stock_requests as request
    set quantity_requested_base = v_allocated_base,
        quantity_requested = v_allocated_base + request.quantity_buffer
    where request.id = v_request.id;

    v_remaining_base := v_remaining_base - v_allocated_base;
  end loop;

  update public.tafi_stock_request_preparations as preparation
  set updated_at = now()
  where preparation.id = p_preparation_id;

  return query
  select request.id,
         request.quantity_requested_base,
         request.quantity_buffer,
         request.quantity_requested
  from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.stock_inventory_id = p_stock_inventory_id
  order by request.created_at, request.id;
end;
$$;

revoke all on function public.tafi_admin_update_stock_request_preparation_quantity(
  uuid, uuid, uuid, numeric
) from public;
grant execute on function public.tafi_admin_update_stock_request_preparation_quantity(
  uuid, uuid, uuid, numeric
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
