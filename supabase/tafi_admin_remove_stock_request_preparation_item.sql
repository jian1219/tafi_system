-- Run after branch_stock_request_batches.sql and tafi_stock_request_preparation.sql.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.tafi_stock_request_preparations') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Install the stock request, preparation, and TAFI Admin session migrations first.';
  end if;
end;
$$;

create or replace function public.tafi_admin_remove_stock_request_preparation_item(
  p_session_token uuid,
  p_preparation_id uuid,
  p_stock_inventory_id uuid
)
returns table (
  removed_request_count integer,
  preparation_closed boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_preparation_status text;
  v_removed_request_count integer;
  v_preparation_closed boolean := false;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_preparation_id is null or p_stock_inventory_id is null then
    raise exception 'Select an item from the active stock request.';
  end if;

  select preparation.status
  into v_preparation_status
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
  for update;
  if not found or v_preparation_status <> 'preparing' then
    raise exception 'This stock request is no longer being prepared.';
  end if;

  if not exists (
    select 1
    from public.branch_stock_requests as request
    where request.preparation_id = p_preparation_id
      and request.stock_inventory_id = p_stock_inventory_id
      and request.status = 'preparing'
  ) then
    raise exception 'The requested stock item was not found in this preparation.';
  end if;

  if exists (
    select 1
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = p_preparation_id
      and item.stock_inventory_id = p_stock_inventory_id
  ) then
    raise exception 'This item cannot be removed after a barcode has been scanned.';
  end if;

  delete from public.branch_stock_requests as request
  where request.preparation_id = p_preparation_id
    and request.stock_inventory_id = p_stock_inventory_id
    and request.status = 'preparing';
  get diagnostics v_removed_request_count = row_count;

  if v_removed_request_count = 0 then
    raise exception 'The requested stock item could not be removed.';
  end if;

  if not exists (
    select 1
    from public.branch_stock_requests as request
    where request.preparation_id = p_preparation_id
  ) then
    if exists (
      select 1
      from public.tafi_stock_request_preparation_items as item
      where item.preparation_id = p_preparation_id
    ) then
      raise exception 'Cannot close this preparation while barcode items are still prepared.';
    end if;

    delete from public.tafi_stock_request_preparations as preparation
    where preparation.id = p_preparation_id
      and preparation.status = 'preparing';
    if not found then
      raise exception 'This stock request is no longer being prepared.';
    end if;
    v_preparation_closed := true;
  else
    update public.tafi_stock_request_preparations as preparation
    set updated_at = now()
    where preparation.id = p_preparation_id;
  end if;

  return query
  select v_removed_request_count, v_preparation_closed;
end;
$$;

revoke all on function public.tafi_admin_remove_stock_request_preparation_item(
  uuid, uuid, uuid
) from public;
grant execute on function public.tafi_admin_remove_stock_request_preparation_item(
  uuid, uuid, uuid
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
