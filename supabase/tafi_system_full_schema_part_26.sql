-- TAFI SYSTEM SUPABASE SCHEMA - PART 26 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: tafi_summary_stock_record_beginning_inventory.sql =====
-- Run after tafi_summary_stock_record_ending_inventory.sql.
begin;

do $$
begin
  if to_regclass('public.tafi_summary_stock_record') is null
    or to_regprocedure('public.tafi_admin_list_summary_stock_records(uuid, date)') is null then
    raise exception 'Install TAFI Summary Stock Record migrations first.';
  end if;
end;
$$;

drop function public.tafi_admin_list_summary_stock_records(uuid, date);

alter table public.tafi_summary_stock_record
  add column if not exists beginning_inventory_quantity numeric not null default 0;
alter table public.tafi_summary_stock_record
  add column if not exists beginning_inventory_total numeric default 0;

alter table public.tafi_summary_stock_record
  drop column if exists ending_inventory_quantity;
alter table public.tafi_summary_stock_record
  drop column if exists ending_inventory_total;

alter table public.tafi_summary_stock_record
  add column ending_inventory_quantity numeric not null default 0;
alter table public.tafi_summary_stock_record
  add column ending_inventory_total numeric;

do $$
declare
  v_stock_number text;
  v_row record;
  v_beginning_quantity numeric;
  v_beginning_total numeric;
  v_ending_total numeric;
begin
  for v_stock_number in
    select distinct summary.stock_no
    from public.tafi_summary_stock_record as summary
    order by summary.stock_no
  loop
    v_beginning_quantity := 0;
    v_beginning_total := 0;

    for v_row in
      select summary.summary_month,
             summary.stock_in_quantity,
             summary.stock_in_total,
             summary.stock_out_quantity,
             summary.stock_out_total
      from public.tafi_summary_stock_record as summary
      where summary.stock_no = v_stock_number
      order by summary.summary_month
    loop
      if v_beginning_total is null
        or v_row.stock_in_total is null
        or v_row.stock_out_total is null then
        v_ending_total := null;
      else
        v_ending_total := v_beginning_total
          + v_row.stock_in_total
          - v_row.stock_out_total;
      end if;

      update public.tafi_summary_stock_record as summary
      set beginning_inventory_quantity = v_beginning_quantity,
          beginning_inventory_total = v_beginning_total,
          ending_inventory_quantity = v_beginning_quantity
            + v_row.stock_in_quantity
            - v_row.stock_out_quantity,
          ending_inventory_total = v_ending_total
      where summary.stock_no = v_stock_number
        and summary.summary_month = v_row.summary_month;

      v_beginning_quantity := v_beginning_quantity
        + v_row.stock_in_quantity
        - v_row.stock_out_quantity;
      v_beginning_total := v_ending_total;
    end loop;
  end loop;
end;
$$;

create or replace function public.tafi_rebuild_summary_stock_record_row(
  p_stock_no text,
  p_summary_month date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_month date := date_trunc('month', p_summary_month::timestamp)::date;
  v_item_description text;
  v_unit_of_measure text;
  v_stock_in_rows bigint;
  v_stock_in_quantity numeric;
  v_stock_in_total numeric;
  v_stock_out_rows bigint;
  v_stock_out_quantity numeric;
  v_stock_out_total numeric;
  v_beginning_quantity numeric := 0;
  v_beginning_total numeric := 0;
  v_ending_total numeric;
begin
  if p_stock_no is null or p_summary_month is null then
    raise exception 'A stock number and summary month are required.';
  end if;

  select count(*),
         coalesce(sum(stock_record.stock_in_count), 0),
         case
           when count(*) filter (where stock_record.total_price is null) > 0 then null
           else coalesce(sum(stock_record.total_price), 0)
         end
  into v_stock_in_rows, v_stock_in_quantity, v_stock_in_total
  from public.stock_in_records as stock_record
  where stock_record.stock_no = p_stock_no
    and stock_record.date >= v_month
    and stock_record.date < (v_month + interval '1 month')::date;

  select count(*),
         coalesce(sum(stock_record.stock_out_count), 0),
         case
           when count(*) filter (where stock_record.total_price is null) > 0 then null
           else coalesce(sum(stock_record.total_price), 0)
         end
  into v_stock_out_rows, v_stock_out_quantity, v_stock_out_total
  from public.stock_out_records as stock_record
  where stock_record.stock_no = p_stock_no
    and stock_record.date >= v_month
    and stock_record.date < (v_month + interval '1 month')::date;

  if v_stock_in_rows = 0 and v_stock_out_rows = 0 then
    delete from public.tafi_summary_stock_record as summary
    where summary.summary_month = v_month
      and summary.stock_no = p_stock_no;
    return;
  end if;

  select max(records.item_description), max(records.unit_of_measure)
  into v_item_description, v_unit_of_measure
  from (
    select stock_record.item_description, stock_record.unit_of_measure
    from public.stock_in_records as stock_record
    where stock_record.stock_no = p_stock_no
      and stock_record.date >= v_month
      and stock_record.date < (v_month + interval '1 month')::date
    union all
    select stock_record.item_description, stock_record.unit_of_measure
    from public.stock_out_records as stock_record
    where stock_record.stock_no = p_stock_no
      and stock_record.date >= v_month
      and stock_record.date < (v_month + interval '1 month')::date
  ) as records;

  select summary.ending_inventory_quantity,
         summary.ending_inventory_total
  into v_beginning_quantity, v_beginning_total
  from public.tafi_summary_stock_record as summary
  where summary.stock_no = p_stock_no
    and summary.summary_month < v_month
  order by summary.summary_month desc
  limit 1;

  if not found then
    v_beginning_quantity := 0;
    v_beginning_total := 0;
  end if;

  if v_beginning_total is null
    or v_stock_in_total is null
    or v_stock_out_total is null then
    v_ending_total := null;
  else
    v_ending_total := v_beginning_total + v_stock_in_total - v_stock_out_total;
  end if;

  insert into public.tafi_summary_stock_record as summary (
    summary_month,
    stock_no,
    item_description,
    unit_of_measure,
    beginning_inventory_quantity,
    beginning_inventory_total,
    stock_in_quantity,
    stock_in_total,
    stock_out_quantity,
    stock_out_total,
    ending_inventory_quantity,
    ending_inventory_total
  )
  values (
    v_month,
    p_stock_no,
    v_item_description,
    v_unit_of_measure,
    v_beginning_quantity,
    v_beginning_total,
    v_stock_in_quantity,
    v_stock_in_total,
    v_stock_out_quantity,
    v_stock_out_total,
    v_beginning_quantity + v_stock_in_quantity - v_stock_out_quantity,
    v_ending_total
  )
  on conflict (summary_month, stock_no) do update
  set item_description = excluded.item_description,
      unit_of_measure = excluded.unit_of_measure,
      beginning_inventory_quantity = excluded.beginning_inventory_quantity,
      beginning_inventory_total = excluded.beginning_inventory_total,
      stock_in_quantity = excluded.stock_in_quantity,
      stock_in_total = excluded.stock_in_total,
      stock_out_quantity = excluded.stock_out_quantity,
      stock_out_total = excluded.stock_out_total,
      ending_inventory_quantity = excluded.ending_inventory_quantity,
      ending_inventory_total = excluded.ending_inventory_total;
end;
$$;

create or replace function public.tafi_refresh_summary_stock_record(
  p_stock_no text,
  p_summary_month date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_month date := date_trunc('month', p_summary_month::timestamp)::date;
  v_future_month date;
begin
  if p_stock_no is null or p_summary_month is null then
    raise exception 'A stock number and summary month are required.';
  end if;

  perform public.tafi_rebuild_summary_stock_record_row(p_stock_no, v_month);

  for v_future_month in
    select summary.summary_month
    from public.tafi_summary_stock_record as summary
    where summary.stock_no = p_stock_no
      and summary.summary_month > v_month
    order by summary.summary_month
  loop
    perform public.tafi_rebuild_summary_stock_record_row(p_stock_no, v_future_month);
  end loop;
end;
$$;

create function public.tafi_admin_list_summary_stock_records(
  p_session_token uuid,
  p_month date
)
returns table (
  stock_no text,
  item_description text,
  unit_of_measure text,
  beginning_inventory_quantity numeric,
  beginning_inventory_total numeric,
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
declare
  v_month date := date_trunc('month', coalesce(p_month, current_date)::timestamp)::date;
begin
  if p_session_token is null then
    raise exception 'A valid TAFI Admin session is required.';
  end if;

  perform 1
  from public.tafi_admin_list_inventory_information(p_session_token);

  return query
  with current_summary as (
    select summary.*
    from public.tafi_summary_stock_record as summary
    where summary.summary_month = v_month
  ),
  prior_summary as (
    select distinct on (summary.stock_no)
           summary.stock_no,
           summary.item_description,
           summary.unit_of_measure,
           summary.ending_inventory_quantity,
           summary.ending_inventory_total
    from public.tafi_summary_stock_record as summary
    where summary.summary_month < v_month
    order by summary.stock_no, summary.summary_month desc
  )
  select coalesce(current_month.stock_no, prior_month.stock_no),
         coalesce(current_month.item_description, prior_month.item_description),
         coalesce(current_month.unit_of_measure, prior_month.unit_of_measure),
         case
           when prior_month.stock_no is null then 0
           else prior_month.ending_inventory_quantity
         end,
         case
           when prior_month.stock_no is null then 0
           else prior_month.ending_inventory_total
         end,
         case when current_month.stock_no is null then 0 else current_month.stock_in_quantity end,
         case when current_month.stock_no is null then 0 else current_month.stock_in_total end,
         case when current_month.stock_no is null then 0 else current_month.stock_out_quantity end,
         case when current_month.stock_no is null then 0 else current_month.stock_out_total end,
         case
           when current_month.stock_no is null then
             case
               when prior_month.stock_no is null then 0
               else prior_month.ending_inventory_quantity
             end
           else current_month.ending_inventory_quantity
         end,
         case
           when current_month.stock_no is null then
             case
               when prior_month.stock_no is null then 0
               else prior_month.ending_inventory_total
             end
           else current_month.ending_inventory_total
         end
  from current_summary as current_month
  full outer join prior_summary as prior_month
    on prior_month.stock_no = current_month.stock_no
  order by coalesce(current_month.stock_no, prior_month.stock_no);
end;
$$;

revoke all on function public.tafi_rebuild_summary_stock_record_row(text, date)
  from public, anon, authenticated;
revoke all on function public.tafi_refresh_summary_stock_record(text, date)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_list_summary_stock_records(uuid, date)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_list_summary_stock_records(uuid, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: accountant_tafi_summary_stock_records.sql =====
-- Run after the Accountant session and TAFI summary stock record migrations,
-- including tafi_summary_stock_record_beginning_inventory.sql.
begin;

do $$
begin
  if to_regclass('public.accountant_session') is null
    or to_regclass('public.tafi_summary_stock_record') is null then
    raise exception 'Install Accountant sessions and TAFI summary stock record migrations first.';
  end if;

  if not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_summary_stock_record'
      and column_name = 'beginning_inventory_quantity'
  ) or not exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'tafi_summary_stock_record'
      and column_name = 'ending_inventory_quantity'
  ) then
    raise exception 'Run tafi_summary_stock_record_beginning_inventory.sql first.';
  end if;
end;
$$;

create or replace function public.accountant_list_tafi_summary_stock_records(
  p_session_token uuid,
  p_month date default null
)
returns table (
  stock_no text,
  item_description text,
  unit_of_measure text,
  beginning_inventory_quantity numeric,
  beginning_inventory_total numeric,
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
declare
  v_month date := date_trunc('month', coalesce(p_month, current_date)::timestamp)::date;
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
  with current_summary as (
    select summary.*
    from public.tafi_summary_stock_record as summary
    where summary.summary_month = v_month
  ),
  prior_summary as (
    select distinct on (summary.stock_no)
           summary.stock_no,
           summary.item_description,
           summary.unit_of_measure,
           summary.ending_inventory_quantity,
           summary.ending_inventory_total
    from public.tafi_summary_stock_record as summary
    where summary.summary_month < v_month
    order by summary.stock_no, summary.summary_month desc
  )
  select coalesce(current_month.stock_no, prior_month.stock_no),
         coalesce(current_month.item_description, prior_month.item_description),
         coalesce(current_month.unit_of_measure, prior_month.unit_of_measure),
         case
           when prior_month.stock_no is null then 0
           else prior_month.ending_inventory_quantity
         end,
         case
           when prior_month.stock_no is null then 0
           else prior_month.ending_inventory_total
         end,
         case when current_month.stock_no is null then 0 else current_month.stock_in_quantity end,
         case when current_month.stock_no is null then 0 else current_month.stock_in_total end,
         case when current_month.stock_no is null then 0 else current_month.stock_out_quantity end,
         case when current_month.stock_no is null then 0 else current_month.stock_out_total end,
         case
           when current_month.stock_no is null then
             case
               when prior_month.stock_no is null then 0
               else prior_month.ending_inventory_quantity
             end
           else current_month.ending_inventory_quantity
         end,
         case
           when current_month.stock_no is null then
             case
               when prior_month.stock_no is null then 0
               else prior_month.ending_inventory_total
             end
           else current_month.ending_inventory_total
         end
  from current_summary as current_month
  full outer join prior_summary as prior_month
    on prior_month.stock_no = current_month.stock_no
  order by coalesce(current_month.stock_no, prior_month.stock_no);
end;
$$;

revoke all on function public.accountant_list_tafi_summary_stock_records(uuid, date)
  from public, anon, authenticated;
grant execute on function public.accountant_list_tafi_summary_stock_records(uuid, date)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: branch_admin_receive_stock_requests_batch.sql =====
-- Run after branch_stock_in_records.sql.
-- Adds atomic receipt confirmation for all delivered items from one Manila request date.
begin;

do $$
begin
  if to_regclass('public.branch_stock_requests') is null
    or to_regclass('public.branch_admin_session') is null
    or to_regprocedure('public.branch_admin_receive_stock_request(uuid, uuid, numeric)') is null then
    raise exception 'Install the Branch Admin stock request and receipt migrations first.';
  end if;
end;
$$;

create or replace function public.branch_admin_receive_stock_requests_batch(
  p_session_token uuid,
  p_request_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_request record;
  v_request_date date;
  v_received_count integer := 0;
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

  if p_request_ids is null or cardinality(p_request_ids) = 0 then
    raise exception 'Select at least one delivered stock request';
  end if;

  for v_request in
    select request.id,
           request.branch_id,
           request.status,
           request.created_at,
           request.quantity_delivered
    from public.branch_stock_requests as request
    where request.id = any(p_request_ids)
    order by request.id
    for update
  loop
    if v_request.branch_id <> v_branch_id then
      raise exception 'All selected stock requests must belong to this branch';
    end if;
    if v_request.status <> 'delivered' then
      raise exception 'All selected stock requests must still be delivered';
    end if;

    if v_request_date is null then
      v_request_date := (v_request.created_at at time zone 'Asia/Manila')::date;
    elsif v_request_date <> (v_request.created_at at time zone 'Asia/Manila')::date then
      raise exception 'All selected stock requests must be from the same Manila date';
    end if;

    perform public.branch_admin_receive_stock_request(
      p_session_token,
      v_request.id,
      v_request.quantity_delivered
    );
    v_received_count := v_received_count + 1;
  end loop;

  if v_received_count <> cardinality(p_request_ids) then
    raise exception 'One or more selected stock requests were missing or duplicated';
  end if;

  return v_received_count;
end;
$$;

revoke all on function public.branch_admin_receive_stock_requests_batch(uuid, uuid[])
  from public, anon, authenticated;
grant execute on function public.branch_admin_receive_stock_requests_batch(uuid, uuid[])
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: branch_stock_card.sql =====
-- Run after branch_management.sql, accountant_management.sql, and branch_stock_in_records.sql.
begin;

do $$
begin
  if to_regclass('public.branch') is null
    or to_regclass('public.branch_admin') is null
    or to_regclass('public.branch_admin_session') is null
    or to_regclass('public.accountant_session') is null
    or to_regclass('public.branch_stock_in_record') is null
    or to_regclass('public.tafi_stock_inventory') is null
    or to_regclass('public.inventory_information') is null then
    raise exception 'Install Branch Admin management, Accountant sessions, and branch stock-in records before the Branch Stock Card migration.';
  end if;
end;
$$;

create table if not exists public.branch_stock_card (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  stock_in_record_id uuid references public.branch_stock_in_record(id) on delete cascade,
  stock_no text not null,
  item_description text not null,
  category text,
  unit_of_measure text not null,
  date date not null,
  reference text,
  description text,
  in_qty numeric(14, 3),
  in_unit_cost numeric(14, 2),
  in_total numeric(14, 2),
  out_qty numeric(14, 3),
  out_unit_cost numeric(14, 2),
  out_total numeric(14, 2),
  balance_qty numeric(14, 3),
  balance_unit_cost numeric(14, 2),
  running_balance numeric(14, 2),
  created_at timestamptz not null default now()
);

alter table public.branch_stock_card
  add column if not exists stock_in_record_id uuid
  references public.branch_stock_in_record(id) on delete cascade;

alter table public.branch_stock_card enable row level security;
revoke all on table public.branch_stock_card from public, anon, authenticated;

create index if not exists branch_stock_card_branch_stock_date_idx
  on public.branch_stock_card (branch_id, stock_no, date, created_at, id);

create unique index if not exists branch_stock_card_stock_in_record_uidx
  on public.branch_stock_card (stock_in_record_id)
  where stock_in_record_id is not null;

insert into public.branch_stock_card (
  stock_in_record_id,
  branch_id,
  stock_no,
  item_description,
  category,
  unit_of_measure,
  date,
  reference,
  description,
  in_qty,
  in_unit_cost,
  in_total,
  created_at
)
select saved.id,
       saved.branch_id,
       saved.stock_no,
       saved.item_description,
       inventory.category,
       saved.unit_of_measure,
       saved.date,
       saved.request_id::text,
       'Received from purchase order',
       saved.stock_in_count,
       saved.per_item_price,
       saved.total_price,
       saved.created_at
from public.branch_stock_in_record as saved
left join public.tafi_stock_inventory as stock
  on stock.id = saved.stock_inventory_id
left join public.inventory_information as inventory
  on inventory.id = stock.inventory_id
on conflict (stock_in_record_id) where stock_in_record_id is not null
do update set
  branch_id = excluded.branch_id,
  stock_no = excluded.stock_no,
  item_description = excluded.item_description,
  category = excluded.category,
  unit_of_measure = excluded.unit_of_measure,
  date = excluded.date,
  reference = excluded.reference,
  description = excluded.description,
  in_qty = excluded.in_qty,
  in_unit_cost = excluded.in_unit_cost,
  in_total = excluded.in_total,
  created_at = excluded.created_at;

create or replace function public.branch_stock_card_sync_stock_in()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.branch_stock_card (
    stock_in_record_id,
    branch_id,
    stock_no,
    item_description,
    category,
    unit_of_measure,
    date,
    reference,
    description,
    in_qty,
    in_unit_cost,
    in_total,
    created_at
  )
  select new.id,
         new.branch_id,
         new.stock_no,
         new.item_description,
         inventory.category,
         new.unit_of_measure,
         new.date,
         new.request_id::text,
         'Received from purchase order',
         new.stock_in_count,
         new.per_item_price,
         new.total_price,
         new.created_at
  from public.tafi_stock_inventory as stock
  left join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  where stock.id = new.stock_inventory_id
  on conflict (stock_in_record_id) where stock_in_record_id is not null
  do update set
    branch_id = excluded.branch_id,
    stock_no = excluded.stock_no,
    item_description = excluded.item_description,
    category = excluded.category,
    unit_of_measure = excluded.unit_of_measure,
    date = excluded.date,
    reference = excluded.reference,
    description = excluded.description,
    in_qty = excluded.in_qty,
    in_unit_cost = excluded.in_unit_cost,
    in_total = excluded.in_total,
    created_at = excluded.created_at;

  return new;
end;
$$;

revoke all on function public.branch_stock_card_sync_stock_in()
  from public, anon, authenticated;

drop trigger if exists branch_stock_card_sync_stock_in_trigger
  on public.branch_stock_in_record;
create trigger branch_stock_card_sync_stock_in_trigger
after insert or update on public.branch_stock_in_record
for each row
execute function public.branch_stock_card_sync_stock_in();

create or replace function public.branch_admin_list_stock_card_records(
  p_session_token uuid
)
returns table (
  id uuid,
  stock_no text,
  item_description text,
  category text,
  unit_of_measure text,
  date date,
  reference text,
  description text,
  in_qty numeric,
  in_unit_cost numeric,
  in_total numeric,
  out_qty numeric,
  out_unit_cost numeric,
  out_total numeric,
  balance_qty numeric,
  balance_unit_cost numeric,
  running_balance numeric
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
  with stock_card_entries as (
    select record.id,
           record.stock_no,
           record.item_description,
           record.category,
           record.unit_of_measure,
           record.date,
           record.reference,
           record.description,
           record.in_qty,
           record.in_unit_cost,
           record.in_total,
           record.created_at
    from public.branch_stock_card as record
    where record.branch_id = v_branch_id
      and record.stock_in_record_id is not null
  ),
  balanced_stock_card_entries as (
    select entry.*,
           sum(coalesce(entry.in_qty, 0)) over stock_history as balance_qty,
           case
             when count(entry.in_total) over stock_history
               = count(*) over stock_history
             then sum(entry.in_total) over stock_history
             else null::numeric
           end as running_balance
    from stock_card_entries as entry
    window stock_history as (
      partition by entry.stock_no
      order by entry.date, entry.created_at, entry.id
      rows between unbounded preceding and current row
    )
  )
  select record.id,
         record.stock_no,
         record.item_description,
         record.category,
         record.unit_of_measure,
         record.date,
         record.reference,
         record.description,
         record.in_qty,
         record.in_unit_cost,
         record.in_total,
         null::numeric,
         null::numeric,
         null::numeric,
         record.balance_qty,
         case
           when record.running_balance is not null
             and record.balance_qty > 0
           then record.running_balance / record.balance_qty
           else null::numeric
         end,
         record.running_balance
  from balanced_stock_card_entries as record
  order by record.stock_no, record.date, record.created_at, record.id;
end;
$$;

revoke all on function public.branch_admin_list_stock_card_records(uuid)
  from public, anon, authenticated;
grant execute on function public.branch_admin_list_stock_card_records(uuid)
  to anon, authenticated;

create or replace function public.accountant_list_branch_stock_card_records(
  p_session_token uuid
)
returns table (
  branch_id uuid,
  branch_name text,
  id uuid,
  stock_no text,
  item_description text,
  category text,
  unit_of_measure text,
  date date,
  reference text,
  description text,
  in_qty numeric,
  in_unit_cost numeric,
  in_total numeric,
  out_qty numeric,
  out_unit_cost numeric,
  out_total numeric,
  balance_qty numeric,
  balance_unit_cost numeric,
  running_balance numeric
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
  with stock_card_entries as (
    select stock_card.branch_id,
           branch.name as branch_name,
           stock_card.id,
           stock_card.stock_no,
           stock_card.item_description,
           stock_card.category,
           stock_card.unit_of_measure,
           stock_card.date,
           stock_card.reference,
           stock_card.description,
           stock_card.in_qty,
           stock_card.in_unit_cost,
           stock_card.in_total,
           stock_card.created_at
    from public.branch_stock_card as stock_card
    join public.branch as branch
      on branch.id = stock_card.branch_id
    where stock_card.stock_in_record_id is not null
  ),
  balanced_stock_card_entries as (
    select entry.*,
           sum(coalesce(entry.in_qty, 0)) over stock_history as balance_qty,
           case
             when count(entry.in_total) over stock_history
               = count(*) over stock_history
             then sum(entry.in_total) over stock_history
             else null::numeric
           end as running_balance
    from stock_card_entries as entry
    window stock_history as (
      partition by entry.branch_id, entry.stock_no
      order by entry.date, entry.created_at, entry.id
      rows between unbounded preceding and current row
    )
  )
  select record.branch_id,
         record.branch_name,
         record.id,
         record.stock_no,
         record.item_description,
         record.category,
         record.unit_of_measure,
         record.date,
         record.reference,
         record.description,
         record.in_qty,
         record.in_unit_cost,
         record.in_total,
         null::numeric,
         null::numeric,
         null::numeric,
         record.balance_qty,
         case
           when record.running_balance is not null
             and record.balance_qty > 0
           then record.running_balance / record.balance_qty
           else null::numeric
         end,
         record.running_balance
  from balanced_stock_card_entries as record
  order by record.branch_name, record.stock_no, record.date, record.created_at, record.id;
end;
$$;

revoke all on function public.accountant_list_branch_stock_card_records(uuid)
  from public, anon, authenticated;
grant execute on function public.accountant_list_branch_stock_card_records(uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_add_stock_request_preparation_item.sql =====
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
-- ===== SOURCE MIGRATION: tafi_admin_edit_stock_request_preparation_quantity.sql =====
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
-- ===== SOURCE MIGRATION: tafi_admin_shared_inventory_branch_visibility.sql =====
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
-- ===== SOURCE MIGRATION: tafi_employee_identity_updates.sql =====
begin;

-- Run after all employee-related schema and feature SQL files. These
-- employee-code relationships must cascade so changing an employee ID keeps
-- their branch attendance/payroll records attached to the same employee.
do $$
begin
  if to_regclass('public.branch_employee_cash_advance') is not null then
    execute 'alter table public.branch_employee_cash_advance drop constraint if exists branch_employee_cash_advance_employee_fk';
    execute 'alter table public.branch_employee_cash_advance add constraint branch_employee_cash_advance_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_cash_advance_loan') is not null then
    execute 'alter table public.branch_employee_cash_advance_loan drop constraint if exists branch_employee_cash_advance_loan_employee_fk';
    execute 'alter table public.branch_employee_cash_advance_loan add constraint branch_employee_cash_advance_loan_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_cash_advance_payment') is not null then
    execute 'alter table public.branch_employee_cash_advance_payment drop constraint if exists branch_employee_cash_advance_payment_loan_fk';
    execute 'alter table public.branch_employee_cash_advance_payment add constraint branch_employee_cash_advance_payment_loan_fk foreign key (advance_id, branch_id, employee_code) references public.branch_employee_cash_advance_loan (id, branch_id, employee_code) on update cascade on delete cascade';
  end if;
  if to_regclass('public.branch_employee_hdmf_loan') is not null then
    execute 'alter table public.branch_employee_hdmf_loan drop constraint if exists branch_employee_hdmf_loan_employee_fk';
    execute 'alter table public.branch_employee_hdmf_loan add constraint branch_employee_hdmf_loan_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_hdmf_payment') is not null then
    execute 'alter table public.branch_employee_hdmf_payment drop constraint if exists branch_employee_hdmf_payment_loan_fk';
    execute 'alter table public.branch_employee_hdmf_payment add constraint branch_employee_hdmf_payment_loan_fk foreign key (loan_id, branch_id, employee_code) references public.branch_employee_hdmf_loan (id, branch_id, employee_code) on update cascade on delete cascade';
  end if;
  if to_regclass('public.branch_employee_undertime_deduction') is not null then
    execute 'alter table public.branch_employee_undertime_deduction drop constraint if exists branch_employee_undertime_deduction_employee_fk';
    execute 'alter table public.branch_employee_undertime_deduction add constraint branch_employee_undertime_deduction_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_payroll_addition') is not null then
    execute 'alter table public.branch_employee_payroll_addition drop constraint if exists branch_employee_payroll_addition_employee_fk';
    execute 'alter table public.branch_employee_payroll_addition add constraint branch_employee_payroll_addition_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_other_deduction') is not null then
    execute 'alter table public.branch_employee_other_deduction drop constraint if exists branch_employee_other_deduction_employee_fk';
    execute 'alter table public.branch_employee_other_deduction add constraint branch_employee_other_deduction_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_leave_request') is not null then
    execute 'alter table public.branch_employee_leave_request drop constraint if exists branch_employee_leave_request_employee_fk';
    execute 'alter table public.branch_employee_leave_request add constraint branch_employee_leave_request_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_overtime_hours') is not null then
    execute 'alter table public.branch_employee_overtime_hours drop constraint if exists branch_employee_overtime_hours_employee_fk';
    execute 'alter table public.branch_employee_overtime_hours add constraint branch_employee_overtime_hours_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_holiday_pay') is not null then
    execute 'alter table public.branch_employee_holiday_pay drop constraint if exists branch_employee_holiday_pay_employee_fk';
    execute 'alter table public.branch_employee_holiday_pay add constraint branch_employee_holiday_pay_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
  if to_regclass('public.branch_employee_holiday_pay_base') is not null then
    execute 'alter table public.branch_employee_holiday_pay_base drop constraint if exists branch_employee_holiday_pay_base_employee_fk';
    execute 'alter table public.branch_employee_holiday_pay_base add constraint branch_employee_holiday_pay_base_employee_fk foreign key (branch_id, employee_code) references public.employee (branch_id, employee_code) on update cascade on delete restrict';
  end if;
end;
$$;

create or replace function public.tafi_admin_update_employee_identity(
  p_session_token uuid,
  p_employee_id uuid,
  p_employee_code text,
  p_name text,
  p_position text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_old_employee_code text;
  v_new_employee_code text := nullif(trim(p_employee_code), '');
  v_name text := nullif(trim(p_name), '');
  v_position text := nullif(trim(p_position), '');
begin
  if not exists (
    select 1 from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired TAFI Admin session' using errcode = '28000';
  end if;

  if p_employee_id is null or v_new_employee_code is null
    or v_name is null or v_position is null then
    raise exception 'Employee ID, name, and position are required';
  end if;

  select employee.branch_id, employee.employee_code
  into v_branch_id, v_old_employee_code
  from public.employee as employee
  where employee.id = p_employee_id
  for update;

  if not found then
    raise exception 'Employee was not found';
  end if;

  if exists (
    select 1 from public.employee as other_employee
    where other_employee.branch_id = v_branch_id
      and other_employee.employee_code = v_new_employee_code
      and other_employee.id <> p_employee_id
  ) then
    raise exception 'That employee ID is already in use in this branch';
  end if;

  if v_new_employee_code <> v_old_employee_code and exists (
    select 1 from public.branch_weekly_payroll_snapshot_item as snapshot_item
    where snapshot_item.branch_id = v_branch_id
      and snapshot_item.employee_code = v_new_employee_code
  ) then
    raise exception 'This employee ID already exists in saved payroll history for this branch';
  end if;

  update public.employee
  set employee_code = v_new_employee_code,
    name = v_name,
    position = v_position,
    updated_at = now()
  where id = p_employee_id;

  if v_new_employee_code <> v_old_employee_code then
    update public.branch_employee_contribution
    set employee_code = v_new_employee_code,
      updated_at = now()
    where branch_id = v_branch_id
      and employee_code = v_old_employee_code;

    update public.branch_weekly_payroll_snapshot_item
    set employee_code = v_new_employee_code
    where branch_id = v_branch_id
      and employee_code = v_old_employee_code;
  end if;

  return true;
end;
$$;

revoke all on function public.tafi_admin_update_employee_identity(uuid, uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.tafi_admin_update_employee_identity(uuid, uuid, text, text, text)
  to anon, authenticated;

commit;
