-- TAFI SYSTEM SUPABASE SCHEMA - PART 25 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: accountant_tafi_stock_request_preparation_history.sql =====
-- Run after accountant_management.sql and tafi_stock_request_preparation.sql.
begin;

do $$
begin
  if to_regclass('public.accountant_session') is null
    or to_regclass('public.tafi_stock_request_preparations') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.branch') is null then
    raise exception 'Install the Accountant and TAFI stock request preparation migrations first.';
  end if;
end;
$$;

create or replace function public.accountant_list_tafi_stock_request_preparation_history(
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
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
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

revoke all on function public.accountant_list_tafi_stock_request_preparation_history(uuid) from public;
grant execute on function public.accountant_list_tafi_stock_request_preparation_history(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_stock_request_prices.sql =====
-- Run after branch_stock_request_batches.sql and tafi_stock_request_preparation.sql.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch_stock_receipt_history') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.branch_admin_session') is null
    or to_regclass('public.branch_admin') is null
    or to_regprocedure('public.branch_admin_list_stock_requests(uuid)') is null
    or to_regprocedure('public.branch_admin_list_stock_receipt_history(uuid)') is null then
    raise exception 'Install branch request, receipt history, and stock preparation migrations first.';
  end if;
end;
$$;

drop function public.branch_admin_list_stock_requests(uuid);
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
  unit_price numeric,
  total_price numeric,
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
         delivered_price.unit_price,
         delivered_price.total_price,
         request.created_at
  from public.branch_stock_requests as request
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  left join lateral (
    select case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
               / nullif(sum(item.quantity), 0)
             else null::numeric
           end as unit_price,
           case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
             else null::numeric
           end as total_price
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = request.preparation_id
      and item.stock_inventory_id = request.stock_inventory_id
  ) as delivered_price on true
  where request.branch_id = v_branch_id
  order by request.created_at desc, request.request_group_id;
end;
$$;

drop function public.branch_admin_list_stock_receipt_history(uuid);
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
  unit_price numeric,
  total_price numeric,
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
         delivered_price.unit_price,
         delivered_price.total_price,
         history.received_at
  from public.branch_stock_receipt_history as history
  join public.branch_stock_requests as request
    on request.id = history.request_id
  join public.tafi_stock_inventory as stock
    on stock.id = history.stock_inventory_id
  left join lateral (
    select case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
               / nullif(sum(item.quantity), 0)
             else null::numeric
           end as unit_price,
           case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
             else null::numeric
           end as total_price
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = request.preparation_id
      and item.stock_inventory_id = history.stock_inventory_id
  ) as delivered_price on true
  where history.branch_id = v_branch_id
  order by history.received_at desc;
end;
$$;

revoke all on function public.branch_admin_list_stock_requests(uuid)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_stock_receipt_history(uuid)
  from public, anon, authenticated;

grant execute on function public.branch_admin_list_stock_requests(uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_list_stock_receipt_history(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: stock_out_records_branch.sql =====
-- Run after tafi_stock_request_preparation.sql and tafi_stock_records_total_price.sql.
begin;

do $$
begin
  if to_regclass('public.stock_out_records') is null
    or to_regprocedure('public.tafi_admin_complete_stock_request_preparation(uuid, uuid)') is null
    or to_regprocedure('public.tafi_admin_list_stock_out_records(uuid, date, date)') is null
    or to_regprocedure('public.accountant_list_tafi_stock_out_records(uuid, date, date)') is null then
    raise exception 'Install TAFI stock-out, stock-request preparation, and stock-record price migrations first.';
  end if;
end;
$$;

alter table public.stock_out_records
  add column if not exists branch text not null default '';

alter table public.stock_out_records
  drop constraint if exists stock_out_records_pkey;
alter table public.stock_out_records
  add constraint stock_out_records_pkey primary key (barcode, date, branch);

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
  v_branch_name text;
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

  select branch.name
  into v_branch_name
  from public.branch as branch
  where branch.id = v_preparation.branch_id;

  if not found or nullif(btrim(v_branch_name), '') is null then
    raise exception 'The requesting branch could not be found.';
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
      date,
      branch
    )
    values (
      v_item.barcode,
      v_item.stock_no,
      v_item.item_description,
      v_item.unit_of_measure,
      v_item.quantity,
      v_delivery_date,
      btrim(v_branch_name)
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

drop function public.tafi_admin_list_stock_out_records(uuid, date, date);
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
  branch text,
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
         saved.branch,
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
  order by saved.date desc, saved.stock_no, saved.barcode, saved.branch;
end;
$$;

drop function public.accountant_list_tafi_stock_out_records(uuid, date, date);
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
         saved.branch,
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
  order by saved.date desc, saved.stock_no, saved.barcode, saved.branch;
end;
$$;

revoke all on function public.tafi_admin_complete_stock_request_preparation(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  from public, anon, authenticated;
revoke all on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_complete_stock_request_preparation(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_out_records(uuid, date, date)
  to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_out_records(uuid, date, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_hoitf_numbering.sql =====
-- Run after tafi_stock_request_preparation.sql and the TAFI Admin session migration.
begin;

do $$
begin
  if to_regclass('public.tafi_stock_request_preparations') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.tafi_admin_session') is null then
    raise exception
      'Install stock request preparation, branch, and TAFI Admin session migrations first.';
  end if;
end;
$$;

create table if not exists public.tafi_admin_hoitf_number_sequence (
  singleton boolean primary key default true check (singleton),
  next_year integer,
  next_sequence bigint,
  check (
    (next_year is null and next_sequence is null)
    or (
      next_year between 1000 and 9999
      and next_sequence > 0
    )
  )
);

insert into public.tafi_admin_hoitf_number_sequence (singleton)
values (true)
on conflict (singleton) do nothing;

create table if not exists public.tafi_admin_hoitf_numbers (
  preparation_id uuid primary key
    references public.tafi_stock_request_preparations(id) on delete cascade,
  hoitf_year integer not null check (hoitf_year between 1000 and 9999),
  hoitf_sequence bigint not null check (hoitf_sequence > 0),
  assigned_at timestamptz not null default now(),
  unique (hoitf_year, hoitf_sequence)
);

create index if not exists tafi_admin_hoitf_numbers_assigned_at_idx
  on public.tafi_admin_hoitf_numbers (assigned_at, hoitf_year, hoitf_sequence);

alter table public.tafi_admin_hoitf_number_sequence enable row level security;
alter table public.tafi_admin_hoitf_numbers enable row level security;
revoke all on table public.tafi_admin_hoitf_number_sequence from public, anon, authenticated;
revoke all on table public.tafi_admin_hoitf_numbers from public, anon, authenticated;

create or replace function public.tafi_admin_allocate_hoitf_number(
  p_preparation_id uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing record;
  v_next_year integer;
  v_next_sequence bigint;
begin
  if p_preparation_id is null then
    raise exception 'A stock request preparation is required.';
  end if;

  select number.hoitf_year, number.hoitf_sequence
  into v_existing
  from public.tafi_admin_hoitf_numbers as number
  where number.preparation_id = p_preparation_id;
  if found then
    return format('%s-%s', v_existing.hoitf_year, v_existing.hoitf_sequence);
  end if;

  select numbering.next_year, numbering.next_sequence
  into v_next_year, v_next_sequence
  from public.tafi_admin_hoitf_number_sequence as numbering
  where numbering.singleton
  for update;
  if not found or v_next_year is null or v_next_sequence is null then
    raise exception 'Set the next HOITF No. before starting an inventory transfer.';
  end if;
  if v_next_sequence = 9223372036854775807 then
    raise exception 'The HOITF number sequence is at its maximum. Set a new sequence.';
  end if;

  insert into public.tafi_admin_hoitf_numbers (
    preparation_id,
    hoitf_year,
    hoitf_sequence
  )
  values (p_preparation_id, v_next_year, v_next_sequence);

  update public.tafi_admin_hoitf_number_sequence as numbering
  set next_sequence = v_next_sequence + 1
  where numbering.singleton;

  return format('%s-%s', v_next_year, v_next_sequence);
end;
$$;

create or replace function public.tafi_admin_assign_hoitf_number_on_preparation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_allocate_hoitf_number(new.id);
  return new;
end;
$$;

drop trigger if exists tafi_admin_hoitf_number_on_preparation
  on public.tafi_stock_request_preparations;
create trigger tafi_admin_hoitf_number_on_preparation
after insert on public.tafi_stock_request_preparations
for each row execute function public.tafi_admin_assign_hoitf_number_on_preparation();

create or replace function public.tafi_admin_get_next_hoitf_number(
  p_session_token uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_next_year integer;
  v_next_sequence bigint;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  select numbering.next_year, numbering.next_sequence
  into v_next_year, v_next_sequence
  from public.tafi_admin_hoitf_number_sequence as numbering
  where numbering.singleton;

  if v_next_year is null or v_next_sequence is null then
    return null;
  end if;
  return format('%s-%s', v_next_year, v_next_sequence);
end;
$$;

create or replace function public.tafi_admin_set_next_hoitf_number(
  p_session_token uuid,
  p_hoitf_year integer,
  p_hoitf_sequence bigint
)
returns text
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

  if p_hoitf_year is null or p_hoitf_year < 1000 or p_hoitf_year > 9999
    or p_hoitf_sequence is null or p_hoitf_sequence < 1 then
    raise exception 'Enter a HOITF No. in the format YYYY-number, such as 2026-40.';
  end if;

  perform 1
  from public.tafi_admin_hoitf_number_sequence as numbering
  where numbering.singleton
  for update;
  if not found then
    raise exception 'The HOITF number sequence is unavailable.';
  end if;

  if exists (
    select 1
    from public.tafi_admin_hoitf_numbers as number
    where number.hoitf_year = p_hoitf_year
      and number.hoitf_sequence >= p_hoitf_sequence
  ) then
    raise exception 'The next HOITF No. must be higher than all numbers already assigned for that year.';
  end if;

  update public.tafi_admin_hoitf_number_sequence as numbering
  set next_year = p_hoitf_year,
      next_sequence = p_hoitf_sequence
  where numbering.singleton;

  return format('%s-%s', p_hoitf_year, p_hoitf_sequence);
end;
$$;

create or replace function public.tafi_admin_get_or_assign_hoitf_number(
  p_session_token uuid,
  p_preparation_id uuid
)
returns text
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

  perform preparation.id
  from public.tafi_stock_request_preparations as preparation
  where preparation.id = p_preparation_id
  for update;
  if not found then
    raise exception 'The stock request preparation was not found.';
  end if;

  return public.tafi_admin_allocate_hoitf_number(p_preparation_id);
end;
$$;

create or replace function public.tafi_admin_list_hoitf_numbers(
  p_session_token uuid
)
returns table (
  preparation_id uuid,
  hoitf_number text,
  branch_name text,
  request_date date,
  status text,
  assigned_at timestamptz,
  stock_no text,
  category text,
  item_description text,
  unit_of_measure text,
  quantity bigint,
  unit_price numeric,
  barcode text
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
  select number.preparation_id,
         format('%s-%s', number.hoitf_year, number.hoitf_sequence),
         branch.name,
         preparation.request_date,
         preparation.status,
         number.assigned_at,
         item.stock_no,
         item.category,
         item.item_description,
         item.unit_of_measure,
         item.quantity,
         item.unit_price,
         item.barcode
  from public.tafi_admin_hoitf_numbers as number
  join public.tafi_stock_request_preparations as preparation
    on preparation.id = number.preparation_id
  join public.branch as branch
    on branch.id = preparation.branch_id
  left join public.tafi_stock_request_preparation_items as item
    on item.preparation_id = number.preparation_id
  order by number.assigned_at, number.hoitf_year, number.hoitf_sequence,
           item.stock_no, item.barcode;
end;
$$;

revoke all on function public.tafi_admin_allocate_hoitf_number(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_assign_hoitf_number_on_preparation()
  from public, anon, authenticated;
revoke all on function public.tafi_admin_get_next_hoitf_number(uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_set_next_hoitf_number(uuid, integer, bigint)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_get_or_assign_hoitf_number(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_hoitf_numbers(uuid)
  from public, anon, authenticated;

grant execute on function public.tafi_admin_get_next_hoitf_number(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_next_hoitf_number(uuid, integer, bigint)
  to anon, authenticated;
grant execute on function public.tafi_admin_get_or_assign_hoitf_number(uuid, uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_hoitf_numbers(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_remove_stock_request_preparation_item.sql =====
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
-- ===== SOURCE MIGRATION: tafi_summary_stock_record_ending_inventory.sql =====
-- Run after tafi_summary_stock_record.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_summary_stock_record') is null
    or to_regprocedure('public.tafi_admin_list_summary_stock_records(uuid, date)') is null then
    raise exception 'Install tafi_summary_stock_record.sql first.';
  end if;
end;
$$;

alter table public.tafi_summary_stock_record
  add column if not exists ending_inventory_quantity numeric
  generated always as (stock_in_quantity - stock_out_quantity) stored;

alter table public.tafi_summary_stock_record
  add column if not exists ending_inventory_total numeric
  generated always as (stock_in_total - stock_out_total) stored;

drop function public.tafi_admin_list_summary_stock_records(uuid, date);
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

revoke all on function public.tafi_admin_list_summary_stock_records(uuid, date)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_list_summary_stock_records(uuid, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_stock_in_records.sql =====
-- Run after branch_stock_request_batches.sql, tafi_stock_inventory_barcode_balance.sql,
-- tafi_stock_request_preparation.sql, and branch_stock_request_prices.sql.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch_stock_receipt_history') is null
    or to_regclass('public.tafi_stock_request_preparations') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.branch_admin_session') is null
    or to_regclass('public.branch_admin') is null
    or to_regprocedure('public.branch_admin_receive_stock_request(uuid, uuid, numeric)') is null then
    raise exception 'Install branch request, receipt, stock preparation, and inventory migrations first.';
  end if;
end;
$$;

create table if not exists public.branch_stock_in_record (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique
    references public.branch_stock_requests(id) on delete restrict,
  branch_id uuid not null references public.branch(id) on delete restrict,
  stock_inventory_id uuid not null
    references public.tafi_stock_inventory(id) on delete restrict,
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  stock_in_count numeric(14, 3) not null check (stock_in_count >= 0),
  per_item_price numeric check (per_item_price is null or per_item_price >= 0),
  total_price numeric check (total_price is null or total_price >= 0),
  date date not null,
  created_at timestamptz not null default now()
);

create index if not exists branch_stock_in_record_branch_date_idx
  on public.branch_stock_in_record (branch_id, date desc, created_at desc);

alter table public.branch_stock_in_record enable row level security;
revoke all on table public.branch_stock_in_record from public, anon, authenticated;

insert into public.branch_stock_in_record (
  request_id,
  branch_id,
  stock_inventory_id,
  stock_no,
  item_description,
  unit_of_measure,
  stock_in_count,
  per_item_price,
  total_price,
  date
)
select history.request_id,
       history.branch_id,
       history.stock_inventory_id,
       stock.stock_no,
       stock.item_description,
       stock.unit_of_measure,
       history.quantity_received,
       price_data.per_item_price,
       case
         when price_data.total_price is null then null
         when history.quantity_received = history.quantity_delivered
           then price_data.total_price
         else round(price_data.per_item_price * history.quantity_received, 2)
       end,
       (history.received_at at time zone 'Asia/Manila')::date
from public.branch_stock_receipt_history as history
join public.branch_stock_requests as request
  on request.id = history.request_id
join public.tafi_stock_inventory as stock
  on stock.id = history.stock_inventory_id
left join lateral (
  select case
           when count(item.id) > 0
             and count(item.unit_price) = count(item.id)
           then sum(item.quantity * item.unit_price)
             / nullif(sum(item.quantity), 0)
           else null::numeric
         end as per_item_price,
         case
           when count(item.id) > 0
             and count(item.unit_price) = count(item.id)
           then sum(item.quantity * item.unit_price)
           else null::numeric
         end as total_price
  from public.tafi_stock_request_preparation_items as item
  where item.preparation_id = request.preparation_id
    and item.stock_inventory_id = history.stock_inventory_id
) as price_data on true
on conflict (request_id) do nothing;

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
  v_preparation_id uuid;
  v_stock_no text;
  v_item_description text;
  v_unit_of_measure text;
  v_quantity_requested numeric(14, 3);
  v_quantity_delivered numeric(14, 3);
  v_status text;
  v_total_price numeric;
  v_per_item_price numeric;
  v_record_total_price numeric;
  v_record_date date := (now() at time zone 'Asia/Manila')::date;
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
    raise exception 'Received quantity must be a whole number zero or greater';
  end if;

  select request.stock_inventory_id,
         request.preparation_id,
         request.quantity_requested,
         request.quantity_delivered,
         request.status
  into v_stock_inventory_id,
       v_preparation_id,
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
    raise exception 'Received quantity cannot exceed the delivered quantity';
  end if;

  select stock.stock_no, stock.item_description, stock.unit_of_measure
  into v_stock_no, v_item_description, v_unit_of_measure
  from public.tafi_stock_inventory as stock
  where stock.id = v_stock_inventory_id;

  if not found then
    raise exception 'The delivered stock item could not be found';
  end if;

  select case
           when count(item.id) > 0
             and count(item.unit_price) = count(item.id)
           then sum(item.quantity * item.unit_price)
           else null::numeric
         end
  into v_total_price
  from public.tafi_stock_request_preparation_items as item
  where item.preparation_id = v_preparation_id
    and item.stock_inventory_id = v_stock_inventory_id;

  v_per_item_price := v_total_price / nullif(v_quantity_delivered, 0);
  v_record_total_price := case
    when v_total_price is null then null
    when p_quantity_received = v_quantity_delivered then v_total_price
    else round(v_per_item_price * p_quantity_received, 2)
  end;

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

  insert into public.branch_stock_in_record (
    request_id,
    branch_id,
    stock_inventory_id,
    stock_no,
    item_description,
    unit_of_measure,
    stock_in_count,
    per_item_price,
    total_price,
    date
  )
  values (
    p_request_id,
    v_branch_id,
    v_stock_inventory_id,
    v_stock_no,
    v_item_description,
    v_unit_of_measure,
    p_quantity_received,
    v_per_item_price,
    v_record_total_price,
    v_record_date
  );

  update public.branch_stock_requests
  set status = 'received',
      quantity_received = p_quantity_received,
      received_at = now(),
      received_by_branch_admin_id = v_branch_admin_id
  where id = p_request_id;

  return v_receipt_id;
end;
$$;

create or replace function public.branch_admin_list_stock_in_records(
  p_session_token uuid
)
returns table (
  record_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  stock_in_count numeric,
  per_item_price numeric,
  total_price numeric,
  date date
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
  select saved.id,
         saved.stock_no,
         saved.item_description,
         saved.unit_of_measure,
         saved.stock_in_count,
         saved.per_item_price,
         saved.total_price,
         saved.date
  from public.branch_stock_in_record as saved
  where saved.branch_id = v_branch_id
  order by saved.date desc, saved.created_at desc, saved.stock_no;
end;
$$;

revoke all on function public.branch_admin_receive_stock_request(uuid, uuid, numeric)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_stock_in_records(uuid)
  from public, anon, authenticated;

grant execute on function public.branch_admin_receive_stock_request(uuid, uuid, numeric)
  to anon, authenticated;
grant execute on function public.branch_admin_list_stock_in_records(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_stock_request_buffer.sql =====
-- Run after branch_stock_request_prices.sql and all stock request migrations.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch_stock_receipt_history') is null
    or to_regclass('public.branch_inventory') is null
    or to_regclass('public.tafi_stock_request_preparation_items') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regprocedure('public.branch_admin_list_stock_requests(uuid)') is null
    or to_regprocedure('public.branch_admin_list_stock_receipt_history(uuid)') is null then
    raise exception 'Install branch stock request, receipt, and price migrations first.';
  end if;
end;
$$;

alter table public.branch_stock_requests
  add column if not exists quantity_requested_base numeric(14, 3),
  add column if not exists quantity_buffer numeric(14, 3) not null default 0,
  add column if not exists branch_current_stock numeric(14, 3);

update public.branch_stock_requests
set quantity_requested_base = quantity_requested,
    quantity_buffer = 0
where quantity_requested_base is null;

alter table public.branch_stock_requests
  alter column quantity_requested_base set not null;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'branch_stock_requests_quantity_breakdown_check'
      and conrelid = 'public.branch_stock_requests'::regclass
  ) then
    alter table public.branch_stock_requests
      add constraint branch_stock_requests_quantity_breakdown_check
      check (
        quantity_requested_base > 0
        and quantity_requested_base = trunc(quantity_requested_base)
        and quantity_buffer >= 0
        and quantity_buffer = trunc(quantity_buffer)
        and quantity_requested = quantity_requested_base + quantity_buffer
      );
  end if;
end;
$$;

drop function public.branch_admin_list_stock_requests(uuid);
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
  quantity_requested_base numeric,
  quantity_buffer numeric,
  quantity_requested numeric,
  branch_current_stock numeric,
  status text,
  quantity_delivered numeric,
  unit_price numeric,
  total_price numeric,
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
         request.quantity_requested_base,
         request.quantity_buffer,
         request.quantity_requested,
         request.branch_current_stock,
         request.status,
         request.quantity_delivered,
         delivered_price.unit_price,
         delivered_price.total_price,
         request.created_at
  from public.branch_stock_requests as request
  join public.tafi_stock_inventory as stock
    on stock.id = request.stock_inventory_id
  left join lateral (
    select case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
               / nullif(sum(item.quantity), 0)
             else null::numeric
           end as unit_price,
           case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
             else null::numeric
           end as total_price
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = request.preparation_id
      and item.stock_inventory_id = request.stock_inventory_id
  ) as delivered_price on true
  where request.branch_id = v_branch_id
  order by request.created_at desc, request.request_group_id;
end;
$$;

drop function public.branch_admin_list_stock_receipt_history(uuid);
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
  quantity_requested_base numeric,
  quantity_buffer numeric,
  quantity_requested numeric,
  branch_current_stock numeric,
  quantity_delivered numeric,
  quantity_received numeric,
  unit_price numeric,
  total_price numeric,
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
         request.quantity_requested_base,
         request.quantity_buffer,
         history.quantity_requested,
         request.branch_current_stock,
         history.quantity_delivered,
         history.quantity_received,
         delivered_price.unit_price,
         delivered_price.total_price,
         history.received_at
  from public.branch_stock_receipt_history as history
  join public.branch_stock_requests as request
    on request.id = history.request_id
  join public.tafi_stock_inventory as stock
    on stock.id = history.stock_inventory_id
  left join lateral (
    select case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
               / nullif(sum(item.quantity), 0)
             else null::numeric
           end as unit_price,
           case
             when count(item.id) > 0
               and count(item.unit_price) = count(item.id)
             then sum(item.quantity * item.unit_price)
             else null::numeric
           end as total_price
    from public.tafi_stock_request_preparation_items as item
    where item.preparation_id = request.preparation_id
      and item.stock_inventory_id = history.stock_inventory_id
  ) as delivered_price on true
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
         request.quantity_requested_base,
         request.quantity_buffer,
         request.quantity_requested,
         request.branch_current_stock,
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
    branch_id,
    stock_inventory_id,
    quantity_requested_base,
    quantity_buffer,
    quantity_requested,
    branch_current_stock
  )
  values (
    v_branch_id,
    p_stock_inventory_id,
    p_quantity_requested,
    0,
    p_quantity_requested,
    coalesce((
      select branch_stock.available
      from public.branch_inventory as branch_stock
      where branch_stock.branch_id = v_branch_id
        and branch_stock.stock_inventory_id = p_stock_inventory_id
    ), 0)
  )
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
    from jsonb_to_recordset(p_items) as item(
      stock_inventory_id uuid,
      quantity_requested numeric,
      quantity_buffer numeric
    )
    where item.stock_inventory_id is null
      or item.quantity_requested is null
      or item.quantity_requested <= 0
      or item.quantity_requested <> trunc(item.quantity_requested)
      or coalesce(item.quantity_buffer, 0) < 0
      or coalesce(item.quantity_buffer, 0) <> trunc(coalesce(item.quantity_buffer, 0))
  ) then
    raise exception 'Each request item needs a stock item, a positive whole-number requested quantity, and a nonnegative whole-number buffer';
  end if;

  if exists (
    select item.stock_inventory_id
    from jsonb_to_recordset(p_items) as item(
      stock_inventory_id uuid,
      quantity_requested numeric,
      quantity_buffer numeric
    )
    group by item.stock_inventory_id
    having count(*) > 1
  ) then
    raise exception 'A stock item can only appear once in each request';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as item(
      stock_inventory_id uuid,
      quantity_requested numeric,
      quantity_buffer numeric
    )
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
    quantity_requested_base,
    quantity_buffer,
    quantity_requested,
    branch_current_stock
  )
  select v_request_group_id,
         v_branch_id,
         item.stock_inventory_id,
         item.quantity_requested,
         coalesce(item.quantity_buffer, 0),
         item.quantity_requested + coalesce(item.quantity_buffer, 0),
         coalesce(branch_stock.available, 0)
  from jsonb_to_recordset(p_items) as item(
    stock_inventory_id uuid,
    quantity_requested numeric,
    quantity_buffer numeric
  )
  left join public.branch_inventory as branch_stock
    on branch_stock.branch_id = v_branch_id
    and branch_stock.stock_inventory_id = item.stock_inventory_id;

  return v_request_group_id;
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
  order by inventory.category, stock.stock_no;
end;
$$;

revoke all on function public.branch_admin_list_stock_requests(uuid)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_stock_receipt_history(uuid)
  from public, anon, authenticated;
revoke all on function public.branch_admin_create_stock_request(uuid, uuid, numeric)
  from public;
revoke all on function public.branch_admin_create_stock_request_batch(uuid, jsonb)
  from public;
revoke all on function public.branch_admin_list_tafi_stock_items(uuid)
  from public;
revoke all on function public.tafi_admin_list_stock_requests(uuid)
  from public, anon, authenticated;

grant execute on function public.branch_admin_list_stock_requests(uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_list_stock_receipt_history(uuid)
  to anon, authenticated;
grant execute on function public.branch_admin_create_stock_request(uuid, uuid, numeric)
  to anon, authenticated;
grant execute on function public.branch_admin_create_stock_request_batch(uuid, jsonb)
  to anon, authenticated;
grant execute on function public.branch_admin_list_tafi_stock_items(uuid)
  to anon, authenticated;
grant execute on function public.tafi_admin_list_stock_requests(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
