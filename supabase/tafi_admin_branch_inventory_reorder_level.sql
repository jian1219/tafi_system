-- Run after branch_inventory.sql and tafi_admin_management.sql.
begin;

do $$
begin
  if to_regclass('public.branch_inventory') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception 'Run branch_inventory.sql and tafi_admin_management.sql first.';
  end if;
end;
$$;

alter table public.branch_inventory
  add column if not exists branch_re_order_level numeric(14, 3) not null default 0;

do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.branch_inventory'::regclass
      and conname = 'branch_inventory_branch_re_order_level_nonnegative'
  ) then
    alter table public.branch_inventory
      add constraint branch_inventory_branch_re_order_level_nonnegative
      check (branch_re_order_level >= 0);
  end if;
end;
$$;

create or replace function public.tafi_admin_list_branch_inventory_with_reorder_level(
  p_session_token uuid
)
returns table (
  branch_inventory_id uuid,
  branch_name text,
  stock_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  category text,
  available numeric,
  branch_re_order_level numeric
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

  return query
  select branch_stock.id,
         branch.name,
         stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(inventory.category, branch_stock.local_category),
         branch_stock.available,
         branch_stock.branch_re_order_level
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by branch.name,
           coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

create or replace function public.tafi_admin_update_branch_inventory_re_order_level(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_re_order_level numeric
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_re_order_level numeric(14, 3);
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_inventory_id is null then
    raise exception 'A branch inventory item is required.';
  end if;

  if p_re_order_level is null
    or p_re_order_level < 0
    or p_re_order_level > 99999999999.999
    or p_re_order_level <> round(p_re_order_level, 3) then
    raise exception 'Re-order level must be between 0 and 99,999,999,999.999 with no more than three decimal places.';
  end if;

  update public.branch_inventory as branch_stock
  set branch_re_order_level = p_re_order_level
  where branch_stock.id = p_branch_inventory_id
  returning branch_stock.branch_re_order_level into v_re_order_level;

  if not found then
    raise exception 'The selected branch inventory item no longer exists.';
  end if;

  return v_re_order_level;
end;
$$;

revoke all on function public.tafi_admin_list_branch_inventory_with_reorder_level(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_update_branch_inventory_re_order_level(uuid, uuid, numeric)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_list_branch_inventory_with_reorder_level(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_update_branch_inventory_re_order_level(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
