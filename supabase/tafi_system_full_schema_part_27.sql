-- Super Admin monthly and current employee-data SQL export.
-- Run after all preceding schema installation parts.
begin;

create or replace function public.super_admin_export_data(
  p_super_admin_email text,
  p_super_admin_password text,
  p_module text,
  p_month_start date default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_table_config record;
  v_rows jsonb;
  v_columns text[];
  v_export_tables jsonb := '[]'::jsonb;
  v_next_month date;
  v_excluded_columns text[] := array[
    'password_hash',
    'session_token',
    'token_hash',
    'image_data',
    'file_data',
    'document_data',
    'receipt_data',
    'face_template',
    'face_embedding'
  ];
  v_query text;
begin
  if not exists (
    select 1
    from public.super_admin as account
    where lower(account.email) = lower(trim(p_super_admin_email))
      and account.password_hash = extensions.crypt(
        p_super_admin_password,
        account.password_hash
      )
  ) then
    raise exception 'Invalid Super Admin credentials' using errcode = '28000';
  end if;

  if p_module not in (
    'employee-management',
    'payroll-finance',
    'sales',
    'expense',
    'inventory'
  ) then
    raise exception 'Invalid export section';
  end if;

  if p_module = 'employee-management' then
    if p_month_start is not null then
      raise exception 'Employee information is exported without a month filter';
    end if;
  elsif p_month_start is null
    or p_month_start <> date_trunc('month', p_month_start::timestamp)::date then
    raise exception 'Choose the first day of a month for this export';
  end if;

  if p_month_start is not null then
    v_next_month := (p_month_start + interval '1 month')::date;
  end if;

  for v_table_config in
    select configured.table_name,
      configured.filter_mode,
      configured.start_column,
      configured.end_column
    from (values
      ('employee-management', 'branch', 'all', '', ''),
      ('employee-management', 'branch_admin', 'all', '', ''),
      ('employee-management', 'accountant', 'all', '', ''),
      ('employee-management', 'tafi_admin', 'all', '', ''),
      ('employee-management', 'employee', 'all', '', ''),
      ('employee-management', 'employee_account', 'all', '', ''),

      ('payroll-finance', 'employee_attendance', 'single', 'attendance_date', ''),
      ('payroll-finance', 'branch_employee_attendance_submission', 'single', 'attendance_date', ''),
      ('payroll-finance', 'employee_attendance_period_control', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'employee_attendance_period_unlock_request', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_facial_attendance_log', 'single', 'attendance_date', ''),
      ('payroll-finance', 'branch_facial_attendance_scan_state', 'single', 'attendance_date', ''),
      ('payroll-finance', 'branch_facial_attendance_punch', 'single', 'attendance_date', ''),
      ('payroll-finance', 'payroll_run', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'payroll_item', 'single', 'created_at', ''),
      ('payroll-finance', 'branch_employee_contribution', 'all', '', ''),
      ('payroll-finance', 'branch_employee_cash_advance', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_employee_cash_advance_loan', 'all', '', ''),
      ('payroll-finance', 'branch_employee_cash_advance_payment', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_employee_hdmf_loan', 'all', '', ''),
      ('payroll-finance', 'branch_employee_hdmf_payment', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_employee_undertime_deduction', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_employee_payroll_addition', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_weekly_payroll_snapshot', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_weekly_payroll_snapshot_item', 'single', 'period_start', ''),
      ('payroll-finance', 'branch_employee_leave_request', 'overlap', 'start_date', 'end_date'),
      ('payroll-finance', 'branch_employee_leave_credit_adjustment', 'single', 'created_at', ''),
      ('payroll-finance', 'branch_employee_other_deduction', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_employee_overtime_hours', 'single', 'overtime_date', ''),
      ('payroll-finance', 'branch_employee_holiday_pay', 'single', 'holiday_date', ''),
      ('payroll-finance', 'branch_employee_holiday_pay_base', 'overlap', 'period_start', 'period_end'),
      ('payroll-finance', 'branch_employee_holiday_pay_rule', 'single', 'holiday_date', ''),
      ('payroll-finance', 'employee_app_cash_advance_request', 'single', 'advance_date', ''),

      ('sales', 'cash_receipts_journal', 'single', 'date', ''),
      ('sales', 'targets', 'single', 'date', ''),
      ('sales', 'deposit', 'single', 'date_deposit', ''),
      ('sales', 'gcash_transaction', 'single', 'date', ''),
      ('sales', 'food_panda_transaction', 'single', 'date', ''),
      ('sales', 'sales_discounts', 'single', 'date', ''),
      ('sales', 'refund_summary', 'single', 'date', ''),
      ('sales', 'branch_sales_ingredients', 'all', '', ''),
      ('sales', 'branch_sales_recipes', 'all', '', ''),
      ('sales', 'branch_sales_recipe_ingredients', 'all', '', ''),
      ('sales', 'branch_sales_daily_dish_sales', 'single', 'sale_date', ''),

      ('expense', 'branch_cdj', 'single', 'date', ''),
      ('expense', 'tafi_cdj', 'single', 'date', ''),
      ('expense', 'tafi_ap_subsidiary_ledger', 'single', 'delivery_date', ''),
      ('expense', 'tafi_ap_supplier_masterlist', 'all', '', ''),

      ('inventory', 'inventory_information', 'all', '', ''),
      ('inventory', 'tafi_stock_inventory', 'all', '', ''),
      ('inventory', 'branch_inventory', 'all', '', ''),
      ('inventory', 'branch_inventory_daily_log', 'single', 'usage_date', ''),
      ('inventory', 'tafi_admin_stock_in_scans', 'all', '', ''),
      ('inventory', 'branch_inventory_ref', 'all', '', ''),
      ('inventory', 'branch_inventory_ref_history', 'single', 'stock_out_at', ''),
      ('inventory', 'branch_inventory_ref_stock_in_history', 'single', 'stock_in_at', ''),
      ('inventory', 'branch_stock_requests', 'all', '', ''),
      ('inventory', 'branch_stock_receipt_history', 'single', 'received_at', ''),
      ('inventory', 'branch_stock_in_record', 'single', 'date', ''),
      ('inventory', 'stock_in_records', 'single', 'date', ''),
      ('inventory', 'stock_out_records', 'single', 'date', ''),
      ('inventory', 'inventory_add_manually_history', 'single', 'date', ''),
      ('inventory', 'tafi_admin_branch_inventory_adjustment_history', 'single', 'adjusted_at', ''),
      ('inventory', 'accountant_inventory_stock_card', 'single', 'date', ''),
      ('inventory', 'branch_stock_card', 'single_unlinked', 'date', ''),
      ('inventory', 'tafi_summary_stock_record', 'single', 'summary_month', ''),
      ('inventory', 'tafi_stock_request_preparations', 'all', '', ''),
      ('inventory', 'tafi_stock_request_preparation_items', 'single', 'created_at', '')
    ) as configured(module_name, table_name, filter_mode, start_column, end_column)
    where configured.module_name = p_module
    order by configured.table_name
  loop
    if pg_catalog.to_regclass(pg_catalog.format('public.%I', v_table_config.table_name)) is null then
      raise exception 'The export table public.% is missing; apply the related schema migrations first',
        v_table_config.table_name;
    end if;

    select coalesce(
        array_agg(attribute.attname::text order by attribute.attnum),
        array[]::text[]
      )
    into v_columns
    from pg_catalog.pg_attribute as attribute
    where attribute.attrelid = pg_catalog.to_regclass(
        pg_catalog.format('public.%I', v_table_config.table_name)
      )
      and attribute.attnum > 0
      and not attribute.attisdropped
      and attribute.attgenerated = ''
      and not (attribute.attname = any(v_excluded_columns));

    if v_table_config.filter_mode = 'all' then
      v_query := pg_catalog.format(
        'select coalesce(jsonb_agg(to_jsonb(row_data) - $1::text[]), ''[]''::jsonb) from public.%I as row_data',
        v_table_config.table_name
      );
      execute v_query into v_rows using v_excluded_columns;
    elsif v_table_config.filter_mode = 'single' then
      v_query := pg_catalog.format(
        'select coalesce(jsonb_agg(to_jsonb(row_data) - $1::text[]), ''[]''::jsonb) from public.%I as row_data where row_data.%I >= $2 and row_data.%I < $3',
        v_table_config.table_name,
        v_table_config.start_column,
        v_table_config.start_column
      );
      execute v_query into v_rows using v_excluded_columns, p_month_start, v_next_month;
    elsif v_table_config.filter_mode = 'single_unlinked' then
      v_query := pg_catalog.format(
        'select coalesce(jsonb_agg(to_jsonb(row_data) - $1::text[]), ''[]''::jsonb) from public.%I as row_data where row_data.%I >= $2 and row_data.%I < $3 and row_data.stock_in_record_id is null',
        v_table_config.table_name,
        v_table_config.start_column,
        v_table_config.start_column
      );
      execute v_query into v_rows using v_excluded_columns, p_month_start, v_next_month;
    elsif v_table_config.filter_mode = 'overlap' then
      v_query := pg_catalog.format(
        'select coalesce(jsonb_agg(to_jsonb(row_data) - $1::text[]), ''[]''::jsonb) from public.%I as row_data where row_data.%I < $2 and row_data.%I >= $3',
        v_table_config.table_name,
        v_table_config.start_column,
        v_table_config.end_column
      );
      execute v_query into v_rows using v_excluded_columns, v_next_month, p_month_start;
    else
      raise exception 'Invalid filter configuration for public.%', v_table_config.table_name;
    end if;

    v_export_tables := v_export_tables || pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object(
        'name', v_table_config.table_name,
        'columns', pg_catalog.to_jsonb(v_columns),
        'rows', v_rows
      )
    );
  end loop;

  return pg_catalog.jsonb_build_object(
    'module', p_module,
    'month', p_month_start,
    'tables', v_export_tables
  );
end;
$$;

revoke all on function public.super_admin_export_data(text, text, text, date) from public;
grant execute on function public.super_admin_export_data(text, text, text, date) to anon, authenticated;

commit;
