-- Run after tafi_admin_stock_in_scans.sql and the latest barcode inventory migrations.
begin;

do $$
begin
  if to_regclass('public.tafi_admin_stock_in_scans') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Install TAFI Admin barcode inventory, TAFI stock inventory, and session migrations first.';
  end if;
end;
$$;

create or replace function public.tafi_admin_add_manual_barcode_inventory(
  p_session_token uuid,
  p_barcode text,
  p_stock_inventory_id uuid,
  p_quantity bigint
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
set search_path = ''
as $$
declare
  v_barcode text := nullif(btrim(p_barcode), '');
  v_stock record;
  v_saved public.tafi_admin_stock_in_scans%rowtype;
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
  if p_quantity is null or p_quantity < 1 or p_quantity > 99999999999 then
    raise exception 'Quantity must be a whole number from 1 to 99,999,999,999.';
  end if;
  if p_stock_inventory_id is null then
    raise exception 'Select an inventory item.';
  end if;

  select stock.stock_no, stock.item_description, stock.unit_of_measure
  into v_stock
  from public.tafi_stock_inventory as stock
  where stock.id = p_stock_inventory_id;
  if not found then
    raise exception 'The selected inventory item was not found.';
  end if;

  insert into public.tafi_admin_stock_in_scans as saved (
    barcode,
    stock_no,
    item_description,
    unit_of_measure,
    scan_count
  )
  values (
    v_barcode,
    v_stock.stock_no,
    v_stock.item_description,
    v_stock.unit_of_measure,
    p_quantity
  )
  on conflict on constraint tafi_admin_stock_in_scans_pkey do nothing
  returning saved.* into v_saved;

  if not found then
    raise exception 'This barcode already exists in Barcode Inventory.';
  end if;

  return query
  select v_saved.barcode,
         v_saved.stock_no,
         v_saved.item_description,
         v_saved.unit_of_measure,
         v_saved.price,
         v_saved.total_price,
         v_saved.scan_count,
         false,
         v_saved.updated_at,
         v_saved.created_at;
end;
$$;

revoke all on function public.tafi_admin_add_manual_barcode_inventory(uuid, text, uuid, bigint)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_add_manual_barcode_inventory(uuid, text, uuid, bigint)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
