-- Run after cash_receipts_journal.sql, accountant_management.sql, and daily_summary_crj.sql.
begin;

create or replace function public.accountant_update_branch_cash_receipts_journal_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid,
  p_si_no text,
  p_date date,
  p_total_sales numeric,
  p_consigment_sales numeric,
  p_discount numeric,
  p_returns numeric,
  p_food_panda numeric,
  p_gcash numeric,
  p_creditable_withholding_tax numeric,
  p_cash_float numeric,
  p_expense numeric,
  p_cash_count numeric
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_si_no text := nullif(btrim(coalesce(p_si_no, '')), '');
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
    raise exception 'Select a Cash Receipts Journal entry to update';
  end if;
  if p_date is null then
    raise exception 'Select a Cash Receipts Journal date';
  end if;
  if v_si_no is null then
    raise exception 'Enter an SI No.';
  end if;
  if length(v_si_no) > 64 then
    raise exception 'SI No. must be 64 characters or fewer';
  end if;

  if p_total_sales is null or p_total_sales < 0 or p_total_sales <> round(p_total_sales, 2)
    or p_consigment_sales is null or p_consigment_sales < 0
      or p_consigment_sales <> round(p_consigment_sales, 2)
    or p_discount is null or p_discount < 0 or p_discount <> round(p_discount, 2)
    or p_returns is null or p_returns < 0 or p_returns <> round(p_returns, 2)
    or p_food_panda is null or p_food_panda < 0 or p_food_panda <> round(p_food_panda, 2)
    or p_gcash is null or p_gcash < 0 or p_gcash <> round(p_gcash, 2)
    or p_creditable_withholding_tax is null or p_creditable_withholding_tax < 0
      or p_creditable_withholding_tax <> round(p_creditable_withholding_tax, 2)
    or p_cash_float is null or p_cash_float < 0 or p_cash_float <> round(p_cash_float, 2)
    or p_expense is null or p_expense < 0 or p_expense <> round(p_expense, 2)
    or p_cash_count is null or p_cash_count < 0 or p_cash_count <> round(p_cash_count, 2) then
    raise exception 'Enter valid amounts of zero or greater with up to two decimal places';
  end if;

  perform pg_advisory_xact_lock(
    hashtext(p_branch_id::text),
    hashtext('cash_receipts_journal_si_no')
  );
  if exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = p_branch_id
      and entry.si_no = v_si_no
      and entry.id <> p_entry_id
  ) then
    raise exception 'SI No. already exists in this branch';
  end if;

  update public.cash_receipts_journal as entry
  set si_no = v_si_no,
      "date" = p_date,
      total_sales = p_total_sales,
      consigment_sales = p_consigment_sales,
      discount = p_discount,
      returns = p_returns,
      food_panda = p_food_panda,
      gcash = p_gcash,
      creditable_withholding_tax = p_creditable_withholding_tax,
      cash_float = p_cash_float,
      expense = p_expense,
      cash_count = p_cash_count
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in the selected branch';
  end if;

  return v_si_no;
end;
$$;

create or replace function public.accountant_delete_branch_cash_receipts_journal_entry(
  p_session_token uuid,
  p_branch_id uuid,
  p_entry_id uuid
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_si_no text;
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
    raise exception 'Select a Cash Receipts Journal entry to delete';
  end if;

  delete from public.cash_receipts_journal as entry
  where entry.id = p_entry_id
    and entry.branch_id = p_branch_id
  returning entry.si_no into v_si_no;

  if not found then
    raise exception 'Cash Receipts Journal entry was not found in the selected branch';
  end if;

  return v_si_no;
end;
$$;

revoke all on function public.accountant_update_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid, text, date, numeric, numeric, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric
) from public, anon, authenticated;
grant execute on function public.accountant_update_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid, text, date, numeric, numeric, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.accountant_delete_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid
) from public, anon, authenticated;
grant execute on function public.accountant_delete_branch_cash_receipts_journal_entry(
  uuid, uuid, uuid
) to anon, authenticated;

notify pgrst, 'reload schema';
commit;
