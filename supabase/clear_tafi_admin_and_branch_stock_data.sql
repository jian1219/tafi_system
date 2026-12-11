-- Permanently clears TAFI Admin barcode/stock records and TAFI/Branch Admin
-- stock request and Inventory Transform data.
-- This deletes rows only. It keeps tables, master inventory, branch inventory,
-- and unrelated branch inventory history intact.
begin;

do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'tafi_admin_stock_in_scans',
    'stock_in_records',
    'stock_out_records',
    'tafi_summary_stock_record',
    'branch_stock_in_record',
    'branch_stock_receipt_history',
    'branch_stock_requests',
    'tafi_stock_request_preparation_items',
    'tafi_stock_request_preparations'
  ]
  loop
    if to_regclass(format('public.%I', table_name)) is null then
      raise exception
        'Required table public.% is missing; install its migration before running this cleanup.',
        table_name;
    end if;
  end loop;
end;
$$;

do $$
declare
  deleted_rows bigint;
begin
  delete from public.stock_in_records;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.stock_in_records.', deleted_rows;

  delete from public.stock_out_records;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.stock_out_records.', deleted_rows;

  delete from public.tafi_summary_stock_record;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.tafi_summary_stock_record (COGS).', deleted_rows;

  delete from public.tafi_admin_stock_in_scans;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.tafi_admin_stock_in_scans (Barcode Inventory).', deleted_rows;

  delete from public.branch_stock_in_record;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.branch_stock_in_record.', deleted_rows;

  delete from public.branch_stock_receipt_history;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.branch_stock_receipt_history.', deleted_rows;

  delete from public.branch_stock_requests;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.branch_stock_requests (Stock Requests and My Request Stock).', deleted_rows;

  delete from public.tafi_stock_request_preparation_items;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.tafi_stock_request_preparation_items (Inventory Transform items).', deleted_rows;

  delete from public.tafi_stock_request_preparations;
  get diagnostics deleted_rows = row_count;
  raise notice 'Deleted % rows from public.tafi_stock_request_preparations (Inventory Transform forms).', deleted_rows;
end;
$$;

commit;
