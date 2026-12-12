-- Run after tafi_admin_inventory.sql, tafi_stock_inventory.sql,
-- branch_inventory.sql, branch_inventory_ref.sql, and
-- branch_stock_request_buffer.sql.
begin;

do $$
begin
  if to_regclass('public.inventory_information') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.branch_inventory_ref') is null
    or to_regclass('public.branch_admin_session') is null
    or to_regclass('public.tafi_admin_session') is null
    or to_regprocedure('public.branch_admin_list_tafi_stock_items(uuid)') is null
    or to_regprocedure('public.branch_admin_list_inventory(uuid)') is null
    or to_regprocedure('public.branch_admin_list_inventory_ref(uuid)') is null
    or to_regprocedure('public.branch_admin_list_inventory_daily_log(uuid)') is null then
    raise exception 'Install TAFI inventory and Branch Admin inventory migrations first.';
  end if;
end;
$$;

alter table public.inventory_information
  add column if not exists is_visible_to_branches boolean not null default true;

create or replace function public.tafi_admin_list_inventory_information_with_visibility(
  p_session_token uuid
)
returns table (
  inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  supplier text,
  created_at timestamptz,
  is_visible_to_branches boolean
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
  select inventory.id,
         inventory.stock_no,
         inventory.category,
         inventory.item_description,
         inventory.unit_of_measure,
         inventory.supplier,
         inventory.created_at,
         inventory.is_visible_to_branches
  from public.inventory_information as inventory
  order by inventory.stock_no, inventory.created_at desc;
end;
$$;

create or replace function public.tafi_admin_set_inventory_branch_visibility(
  p_session_token uuid,
  p_inventory_id uuid,
  p_is_visible_to_branches boolean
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

  if p_inventory_id is null or p_is_visible_to_branches is null then
    raise exception 'An inventory item and visibility setting are required';
  end if;

  update public.inventory_information as inventory
  set is_visible_to_branches = p_is_visible_to_branches
  where inventory.id = p_inventory_id;

  if not found then
    raise exception 'The inventory item does not exist.';
  end if;

  return true;
end;
$$;

create or replace function public.branch_admin_list_inventory(
  p_session_token uuid
)
returns table (
  branch_inventory_id uuid,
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
  select branch_stock.id,
         stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(inventory.category, branch_stock.local_category),
         branch_stock.available,
         branch_stock.created_at
  from public.branch_inventory as branch_stock
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where branch_stock.branch_id = v_branch_id
    and (branch_stock.stock_inventory_id is null or inventory.is_visible_to_branches)
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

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
    and inventory.is_visible_to_branches
  order by inventory.category, stock.stock_no;
end;
$$;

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
  available numeric,
  branch_current_stock numeric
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
  select stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         inventory.category,
         stock.available,
         coalesce(branch_stock.available, 0)
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join public.branch_inventory as branch_stock
    on branch_stock.branch_id = v_branch_id
    and branch_stock.stock_inventory_id = stock.id
  where inventory.is_visible_to_branches
  order by inventory.category, stock.stock_no;
end;
$$;

create or replace function public.branch_admin_list_inventory_daily_log(
  p_session_token uuid
)
returns table (
  usage_date date,
  branch_inventory_id uuid,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  beginning_stock numeric,
  usage_quantity numeric,
  ending_stock numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_usage_date date := timezone('Asia/Manila', now())::date;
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
  select v_usage_date,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(inventory.category, branch_stock.local_category),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         coalesce(today_log.beginning_stock, previous_log.ending_stock, branch_stock.available),
         coalesce(today_log.usage_quantity, 0),
         coalesce(
           today_log.ending_stock,
           today_log.beginning_stock,
           previous_log.ending_stock,
           branch_stock.available
         )
  from public.branch_inventory as branch_stock
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  left join lateral (
    select daily_log.ending_stock
    from public.branch_inventory_daily_log as daily_log
    where daily_log.branch_inventory_id = branch_stock.id
      and daily_log.usage_date < v_usage_date
    order by daily_log.usage_date desc
    limit 1
  ) as previous_log on true
  left join public.branch_inventory_daily_log as today_log
    on today_log.branch_inventory_id = branch_stock.id
    and today_log.usage_date = v_usage_date
  where branch_stock.branch_id = v_branch_id
    and (branch_stock.stock_inventory_id is null or inventory.is_visible_to_branches)
  order by coalesce(inventory.category, branch_stock.local_category),
           coalesce(stock.stock_no, branch_stock.local_stock_no);
end;
$$;

revoke all on function public.tafi_admin_list_inventory_information_with_visibility(uuid)
  from public;
revoke all on function public.tafi_admin_set_inventory_branch_visibility(uuid, uuid, boolean)
  from public;
revoke all on function public.branch_admin_list_inventory(uuid)
  from public;
revoke all on function public.branch_admin_list_inventory_ref(uuid)
  from public;
revoke all on function public.branch_admin_list_tafi_stock_items(uuid)
  from public;
revoke all on function public.branch_admin_list_inventory_daily_log(uuid)
  from public;

grant execute on function public.tafi_admin_list_inventory_information_with_visibility(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_inventory_branch_visibility(uuid, uuid, boolean)
  to anon, authenticated;
grant execute on function public.branch_admin_list_inventory(uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_ref(uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_list_tafi_stock_items(uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_list_inventory_daily_log(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
