-- Run after branch_cdj.sql, branch_daily_summary_cdj.sql, branch_inventory.sql,
-- branch_management.sql, and accountant_management.sql.
begin;

create or replace function public.accountant_list_branch_cdj_entries(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
  branch_id uuid,
  "date" date,
  ref_no text,
  disbursement_voucher_no text,
  description text,
  account_titles text,
  payee_supplier text,
  tin text,
  cash numeric,
  bank_transfer numeric,
  gcash numeric,
  cwt numeric,
  total numeric,
  created_at timestamptz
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

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Disbursement Journal page range';
  end if;

  return query
  select entry.id,
         entry.branch_id,
         entry."date",
         entry.ref_no,
         entry.disbursement_voucher_no,
         entry.description,
         entry.account_titles,
         entry.payee_supplier,
         entry.tin,
         entry.cash,
         entry.bank_transfer,
         entry.gcash,
         entry.cwt,
         entry.total,
         entry.created_at
  from public.branch_cdj as entry
  where entry.branch_id = p_branch_id
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.accountant_list_branch_daily_summary_cdj(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer,
  p_limit integer
)
returns setof public.branch_daily_summary_cdj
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

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid daily summary page range';
  end if;

  return query
  select summary.*
  from public.branch_daily_summary_cdj as summary
  where summary.branch_id = p_branch_id
  order by summary."date" desc
  limit p_limit
  offset p_offset;
end;
$$;

create or replace function public.accountant_update_branch_cdj_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid,
  p_date date,
  p_ref_no text,
  p_disbursement_voucher_no text,
  p_description text,
  p_account_titles text,
  p_payee_supplier text,
  p_tin text,
  p_cash numeric,
  p_bank_transfer numeric,
  p_gcash numeric,
  p_cwt numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_entry_id is null or p_date is null then
    raise exception 'A Cash Disbursement Journal entry and date are required';
  end if;
  if nullif(btrim(coalesce(p_description, '')), '') is null
    or nullif(btrim(coalesce(p_payee_supplier, '')), '') is null then
    raise exception 'Description and payee / supplier are required';
  end if;
  if btrim(coalesce(p_account_titles, '')) not in (
    'Accounts Receivable',
    'Advances to Employees',
    'Accounts Payable',
    'Accrued Expenses',
    'Lease Liability',
    'Franchise Payable',
    'VAT/WHHT PAYABLE',
    'Inventory - Tuna',
    'Inventory - Produce',
    'Inventory - Dry Goods',
    'Inventory - Dairy and Chilled Items',
    'Inventory - Packaging Materials',
    'Inventory - Beverages',
    'Inventory - Kitchen Supplies',
    'Inventory - Dining Supplies',
    'Admin Supplies',
    'Counter Supplies',
    'Cleaning Supplies',
    'Kitchen Equipment',
    'Dining Equipment',
    'Office Equipment',
    'Kitchen Furnitures & Fixtures',
    'Office Furnitures & Fixtures',
    'Wages - Service Crews',
    'Franchise Royalty Fees',
    'Advertising Expense',
    'Salaries Expense',
    'Employee Benefit Expense',
    'Travel and Accommodation Expense',
    'Performance Bonus Expense',
    'Human Resource Expense',
    'Professional Fees',
    'SSS Expense',
    'PhilHealth Expense',
    'Pag-Ibig Expense',
    'Rent Expense',
    'Insurance Expense',
    'Utilities Expense',
    'Communication Expenses',
    'Parking Attendant Fee',
    'Garbage Fee',
    'Transportation Expense',
    'Repairs and Maintenance',
    'Bank Charges',
    'Miscellaneous Expenses',
    'Taxes and Licenses',
    'Interest Expense',
    'Income Tax Expense'
  ) then
    raise exception 'Select a valid account title';
  end if;
  if v_cash < 0 or v_bank_transfer < 0 or v_gcash < 0 or v_cwt < 0
    or v_cash::text in ('NaN', 'Infinity', '-Infinity')
    or v_bank_transfer::text in ('NaN', 'Infinity', '-Infinity')
    or v_gcash::text in ('NaN', 'Infinity', '-Infinity')
    or v_cwt::text in ('NaN', 'Infinity', '-Infinity') then
    raise exception 'Payment amounts must be finite values of zero or greater';
  end if;
  if v_cash <> round(v_cash, 2)
    or v_bank_transfer <> round(v_bank_transfer, 2)
    or v_gcash <> round(v_gcash, 2)
    or v_cwt <> round(v_cwt, 2) then
    raise exception 'Payment amounts can have up to two decimal places';
  end if;
  if v_cash + v_bank_transfer + v_gcash + v_cwt <= 0 then
    raise exception 'Enter an amount greater than zero';
  end if;

  update public.branch_cdj as entry
  set "date" = p_date,
      ref_no = nullif(btrim(coalesce(p_ref_no, '')), ''),
      disbursement_voucher_no = nullif(btrim(coalesce(p_disbursement_voucher_no, '')), ''),
      description = btrim(p_description),
      account_titles = btrim(p_account_titles),
      payee_supplier = btrim(p_payee_supplier),
      tin = nullif(btrim(coalesce(p_tin, '')), ''),
      cash = v_cash,
      bank_transfer = v_bank_transfer,
      gcash = v_gcash,
      cwt = v_cwt
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id;

  if not found then
    raise exception 'Cash Disbursement Journal entry was not found for the selected branch';
  end if;

  return p_entry_id;
end;
$$;

create or replace function public.accountant_delete_branch_cdj_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid
)
returns boolean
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

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;

  if p_entry_id is null then
    raise exception 'A Cash Disbursement Journal entry is required';
  end if;

  delete from public.branch_cdj as entry
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id;

  if not found then
    raise exception 'Cash Disbursement Journal entry was not found for the selected branch';
  end if;

  return true;
end;
$$;

revoke all on function public.accountant_list_branch_cdj_entries(uuid, uuid, integer, integer)
  from public;
grant execute on function public.accountant_list_branch_cdj_entries(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.accountant_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  from public;
grant execute on function public.accountant_list_branch_daily_summary_cdj(uuid, uuid, integer, integer)
  to anon, authenticated;
revoke all on function public.accountant_update_branch_cdj_entry(
  uuid, uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public;
grant execute on function public.accountant_update_branch_cdj_entry(
  uuid, uuid, uuid, date, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.accountant_delete_branch_cdj_entry(uuid, uuid, uuid)
  from public;
grant execute on function public.accountant_delete_branch_cdj_entry(uuid, uuid, uuid)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
