-- Run after branch_inventory.sql and tafi_admin_management.sql.
begin;

create table if not exists public.tafi_admin_branch_inventory_adjustment_history (
  id uuid primary key default gen_random_uuid(),
  branch_inventory_id uuid not null,
  branch_id uuid not null,
  branch_name text not null,
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  previous_available numeric(14, 3) not null check (previous_available >= 0),
  new_available numeric(14, 3) not null check (new_available >= 0),
  adjusted_by_tafi_admin_id uuid not null,
  adjusted_at timestamptz not null default now()
);

create index if not exists tafi_admin_branch_inventory_adjustment_history_branch_time_idx
  on public.tafi_admin_branch_inventory_adjustment_history (branch_id, adjusted_at desc);

alter table public.tafi_admin_branch_inventory_adjustment_history enable row level security;
revoke all on table public.tafi_admin_branch_inventory_adjustment_history
  from public, anon, authenticated;

create or replace function public.tafi_admin_set_branch_inventory_available(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_available numeric
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tafi_admin_id uuid;
  v_branch_id uuid;
  v_branch_name text;
  v_stock_no text;
  v_item_description text;
  v_unit_of_measure text;
  v_previous_available numeric(14, 3);
  v_new_available numeric(14, 3);
begin
  select admin_session.tafi_admin_id
  into v_tafi_admin_id
  from public.tafi_admin_session as admin_session
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_branch_inventory_id is null then
    raise exception 'A branch inventory item is required';
  end if;

  if p_available is null
    or p_available < 0
    or p_available > 99999999999.999
    or p_available <> round(p_available, 3) then
    raise exception 'Available quantity must be zero or greater and have at most three decimal places';
  end if;

  v_new_available := p_available;

  select branch_stock.available,
         branch_stock.branch_id,
         branch.name,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure)
  into v_previous_available,
       v_branch_id,
       v_branch_name,
       v_stock_no,
       v_item_description,
       v_unit_of_measure
  from public.branch_inventory as branch_stock
  join public.branch as branch
    on branch.id = branch_stock.branch_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where branch_stock.id = p_branch_inventory_id
  for update of branch_stock;

  if not found then
    raise exception 'The selected branch inventory item was not found';
  end if;

  if v_previous_available = v_new_available then
    return true;
  end if;

  update public.branch_inventory
  set available = v_new_available
  where id = p_branch_inventory_id;

  insert into public.tafi_admin_branch_inventory_adjustment_history (
    branch_inventory_id,
    branch_id,
    branch_name,
    stock_no,
    item_description,
    unit_of_measure,
    previous_available,
    new_available,
    adjusted_by_tafi_admin_id
  )
  values (
    p_branch_inventory_id,
    v_branch_id,
    v_branch_name,
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    v_previous_available,
    v_new_available,
    v_tafi_admin_id
  );

  return true;
end;
$$;

revoke all on function public.tafi_admin_set_branch_inventory_available(uuid, uuid, numeric)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_set_branch_inventory_available(uuid, uuid, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
