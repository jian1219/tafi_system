-- TAFI SYSTEM SUPABASE SCHEMA - PART 16 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: guest_sales_read_only.sql =====
-- Run after super_admin_guest_accounts.sql and tafi_admin_sales.sql.
begin;

do $$
begin
  if to_regclass('public.guest_session') is null
    or to_regclass('public.branch') is null
    or to_regclass('public.cash_receipts_journal') is null
    or to_regclass('public.targets') is null
    or to_regclass('public.sales_discounts') is null
    or to_regclass('public.daily_summary_crj') is null
    or to_regclass('public.deposit') is null
    or to_regclass('public.gcash_transaction') is null
    or to_regclass('public.food_panda_transaction') is null then
    raise exception 'Install Guest accounts and TAFI Admin Sales migrations first.';
  end if;
end;
$$;

create or replace function public.guest_assert_sales_branch(
  p_session_token uuid,
  p_branch_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.guest_session as guest_session
    where guest_session.session_token = p_session_token
      and guest_session.expires_at > now()
  ) then
    raise exception 'Invalid or expired Guest session' using errcode = '28000';
  end if;

  if p_branch_id is null or not exists (
    select 1
    from public.branch as branch
    where branch.id = p_branch_id
  ) then
    raise exception 'Selected branch was not found';
  end if;
end;
$$;

create or replace function public.guest_list_branch_cash_receipts_journal_entries(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.cash_receipts_journal
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Receipts Journal page range';
  end if;

  return query
  select entry.*
  from public.cash_receipts_journal as entry
  where entry.branch_id = p_branch_id
  order by entry."date" desc, entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_branch_sales_targets(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.targets
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid sales target page range';
  end if;

  return query
  select target.*
  from public.targets as target
  where target.branch_id = p_branch_id
  order by target."date" desc, target.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_branch_sales_discounts(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.sales_discounts
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid sales discount page range';
  end if;

  return query
  select discount.*
  from public.sales_discounts as discount
  where discount.branch_id = p_branch_id
  order by discount."date" desc, discount.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_branch_daily_summary_crj(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.daily_summary_crj
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Cash Receipts Journal summary page range';
  end if;

  return query
  select summary.*
  from public.daily_summary_crj as summary
  where summary.branch_id = p_branch_id
  order by summary."date" desc, summary.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_branch_deposits(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.deposit
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid deposit page range';
  end if;

  return query
  select saved_deposit.*
  from public.deposit as saved_deposit
  where saved_deposit.branch_id = p_branch_id
  order by saved_deposit.date_deposit desc, saved_deposit.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_branch_gcash_transactions(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.gcash_transaction
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid GCash transaction page range';
  end if;

  return query
  select transaction_entry.*
  from public.gcash_transaction as transaction_entry
  where transaction_entry.branch_id = p_branch_id
  order by transaction_entry."date" desc, transaction_entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.guest_list_branch_food_panda_transactions(
  p_session_token uuid,
  p_branch_id uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.food_panda_transaction
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.guest_assert_sales_branch(p_session_token, p_branch_id);
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid Food Panda transaction page range';
  end if;

  return query
  select transaction_entry.*
  from public.food_panda_transaction as transaction_entry
  where transaction_entry.branch_id = p_branch_id
  order by transaction_entry."date" desc, transaction_entry.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.guest_assert_sales_branch(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_cash_receipts_journal_entries(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_sales_targets(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_sales_discounts(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_daily_summary_crj(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_deposits(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_gcash_transactions(uuid, uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.guest_list_branch_food_panda_transactions(uuid, uuid, integer, integer)
  from public, anon, authenticated;

grant execute on function public.guest_list_branch_cash_receipts_journal_entries(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.guest_list_branch_sales_targets(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.guest_list_branch_sales_discounts(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.guest_list_branch_daily_summary_crj(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.guest_list_branch_deposits(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.guest_list_branch_gcash_transactions(uuid, uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.guest_list_branch_food_panda_transactions(uuid, uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: sync_sales_targets_from_journal.sql =====
-- Run after cash_receipts_journal.sql, cash_receipts_targets.sql, and tafi_admin_sales.sql.
-- Targets are derived from matching Cash Receipts Journal dates:
-- TAFI Admin enters target_sales; gross_sales supplies total_gross_sales.
begin;

drop trigger if exists cash_receipts_journal_apply_recurring_target
  on public.cash_receipts_journal;
drop function if exists public.cash_receipts_journal_apply_recurring_target();
drop function if exists public.tafi_admin_get_branch_recurring_sales_target(uuid, uuid);
drop function if exists public.tafi_admin_set_branch_recurring_sales_target(uuid, uuid, numeric);

drop trigger if exists targets_sync_cash_receipts_fields on public.cash_receipts_journal;
drop function if exists public.targets_sync_cash_receipts_fields();

drop table if exists public.branch_recurring_sales_target;

alter table public.targets alter column target_sales drop not null;

do $$
declare
  target_constraint record;
begin
  for target_constraint in
    select constraint_row.conname
    from pg_catalog.pg_constraint as constraint_row
    where constraint_row.conrelid = 'public.targets'::regclass
      and constraint_row.contype = 'c'
      and pg_catalog.strpos(
        pg_catalog.pg_get_constraintdef(constraint_row.oid),
        'target_sales'
      ) > 0
  loop
    execute pg_catalog.format(
      'alter table public.targets drop constraint %I',
      target_constraint.conname
    );
  end loop;

  alter table public.targets
    add constraint targets_target_sales_nonnegative_check
    check (target_sales is null or target_sales >= 0);
end;
$$;

create or replace function public.targets_calculate_fields()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry_count bigint;
  v_total_gross_sales numeric;
begin
  if new.branch_id is null or new."date" is null then
    raise exception 'A branch and target date are required';
  end if;

  select count(*), coalesce(sum(entry.gross_sales), 0)
  into v_entry_count, v_total_gross_sales
  from public.cash_receipts_journal as entry
  where entry.branch_id = new.branch_id
    and entry."date" = new."date";

  if v_entry_count = 0 then
    new.total_gross_sales := null;
    new.target_vs_achieved := null;
    new.target_vs_achievement_rate := null;
    new.sales_variance_percentage := null;
    return new;
  end if;

  new.total_gross_sales := v_total_gross_sales;
  if new.target_sales is null then
    new.target_vs_achieved := null;
    new.target_vs_achievement_rate := null;
    new.sales_variance_percentage := null;
    return new;
  end if;

  new.target_vs_achieved := new.total_gross_sales - new.target_sales;
  if new.target_sales = 0 then
    new.target_vs_achievement_rate := null;
    new.sales_variance_percentage := null;
  else
    new.target_vs_achievement_rate := new.total_gross_sales / new.target_sales;
    new.sales_variance_percentage := new.target_vs_achieved / new.target_sales;
  end if;
  return new;
end;
$$;

create or replace function public.targets_refresh_from_cash_receipts(
  p_branch_id uuid,
  p_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_entry_count bigint;
  v_target_sales numeric;
begin
  if p_branch_id is null or p_date is null then
    raise exception 'A branch and target date are required';
  end if;

  select count(*)
  into v_entry_count
  from public.cash_receipts_journal as entry
  where entry.branch_id = p_branch_id
    and entry."date" = p_date;

  select saved_target.target_sales
  into v_target_sales
  from public.targets as saved_target
  where saved_target.branch_id = p_branch_id
    and saved_target."date" <= p_date
    and saved_target.target_sales is not null
  order by saved_target."date" desc
  limit 1;

  if v_entry_count = 0 then
    delete from public.targets as saved_target
    where saved_target.branch_id = p_branch_id
      and saved_target."date" = p_date
      and saved_target.target_sales is null;
    update public.targets as saved_target
    set target_sales = saved_target.target_sales
    where saved_target.branch_id = p_branch_id
      and saved_target."date" = p_date
      and saved_target.target_sales is not null;
    return;
  end if;

  insert into public.targets as saved_target (branch_id, "date", target_sales)
  values (p_branch_id, p_date, v_target_sales)
  on conflict (branch_id, "date")
  do update set target_sales = coalesce(saved_target.target_sales, excluded.target_sales);
end;
$$;

create or replace function public.cash_receipts_journal_sync_targets()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.targets_refresh_from_cash_receipts(old.branch_id, old."date");
    return old;
  end if;

  if tg_op = 'UPDATE'
    and (old.branch_id, old."date") is distinct from (new.branch_id, new."date") then
    perform public.targets_refresh_from_cash_receipts(old.branch_id, old."date");
  end if;

  perform public.targets_refresh_from_cash_receipts(new.branch_id, new."date");
  return new;
end;
$$;

drop trigger if exists cash_receipts_journal_sync_targets on public.cash_receipts_journal;
create trigger cash_receipts_journal_sync_targets
after insert or update or delete on public.cash_receipts_journal
for each row execute function public.cash_receipts_journal_sync_targets();

update public.targets as saved_target
set target_sales = coalesce(
  saved_target.target_sales,
  (
    select earlier_target.target_sales
    from public.targets as earlier_target
    where earlier_target.branch_id = saved_target.branch_id
      and earlier_target."date" < saved_target."date"
      and earlier_target.target_sales is not null
    order by earlier_target."date" desc
    limit 1
  )
);

insert into public.targets as saved_target (branch_id, "date", target_sales)
select entry.branch_id,
  entry."date",
  (
    select earlier_target.target_sales
    from public.targets as earlier_target
    where earlier_target.branch_id = entry.branch_id
      and earlier_target."date" <= entry."date"
      and earlier_target.target_sales is not null
    order by earlier_target."date" desc
    limit 1
  )
from public.cash_receipts_journal as entry
group by entry.branch_id, entry."date"
on conflict (branch_id, "date")
do update set target_sales = coalesce(saved_target.target_sales, excluded.target_sales);

create or replace function public.branch_admin_list_sales_targets(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.targets
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select branch_admin.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as branch_admin
    on branch_admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid sales target page range';
  end if;

  return query
  select saved_target.*
  from public.targets as saved_target
  where saved_target.branch_id = v_branch_id
  order by saved_target."date" desc, saved_target.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

create or replace function public.tafi_admin_set_branch_sales_target(
  p_session_token uuid,
  p_branch_id uuid,
  p_date date,
  p_target_sales numeric
)
returns setof public.targets
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.tafi_admin_assert_sales_admin_branch(p_session_token, p_branch_id);
  if p_date is null or p_target_sales is null or p_target_sales < 0
    or p_target_sales <> round(p_target_sales, 2) then
    raise exception 'Enter a target date and target sales of zero or greater with up to two decimal places';
  end if;

  insert into public.targets (branch_id, "date", target_sales)
  values (p_branch_id, p_date, p_target_sales)
  on conflict (branch_id, "date")
  do update set target_sales = excluded.target_sales;

  update public.targets as saved_target
  set target_sales = p_target_sales
  where saved_target.branch_id = p_branch_id
    and saved_target."date" > p_date;

  return query
  select saved_target.*
  from public.targets as saved_target
  where saved_target.branch_id = p_branch_id
    and saved_target."date" = p_date;
end;
$$;

revoke all on function public.targets_calculate_fields()
  from public, anon, authenticated;
revoke all on function public.targets_refresh_from_cash_receipts(uuid, date)
  from public, anon, authenticated;
revoke all on function public.cash_receipts_journal_sync_targets()
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_sales_targets(uuid, integer, integer)
  from public, anon, authenticated;
revoke all on function public.tafi_admin_set_branch_sales_target(uuid, uuid, date, numeric)
  from public, anon, authenticated;
grant execute on function public.branch_admin_list_sales_targets(uuid, integer, integer)
  to anon, authenticated;
grant execute on function public.tafi_admin_set_branch_sales_target(uuid, uuid, date, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
commit;
-- ===== SOURCE MIGRATION: tafi_admin_stock_in_scans.sql =====
DO $$
BEGIN
    IF to_regclass('public.inventory_information') IS NULL THEN
        RAISE EXCEPTION
            'Run the TAFI Admin inventory migration before this stock-in migration.';
    END IF;

    IF to_regprocedure('public.tafi_admin_list_inventory_information(uuid)') IS NULL THEN
        RAISE EXCEPTION
            'The session-validating inventory RPC is missing; install the TAFI Admin inventory migration first.';
    END IF;
END;
$$;

CREATE TABLE IF NOT EXISTS public.tafi_admin_stock_in_scans (
    barcode text PRIMARY KEY CHECK (btrim(barcode) <> ''),
    stock_no text NOT NULL,
    item_description text NOT NULL,
    unit_of_measure text NOT NULL,
    scan_count bigint NOT NULL DEFAULT 0 CHECK (scan_count >= 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.tafi_admin_stock_in_scans ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.tafi_admin_stock_in_scans FROM PUBLIC, anon, authenticated;

-- Drop any earlier text-token versions so only the uuid versions remain.
DROP FUNCTION IF EXISTS public.tafi_admin_record_stock_in_scan(text, text, text);
DROP FUNCTION IF EXISTS public.tafi_admin_list_stock_in_scans(text);

CREATE OR REPLACE FUNCTION public.tafi_admin_record_stock_in_scan(
    p_session_token uuid,
    p_barcode text,
    p_stock_no text DEFAULT NULL
)
RETURNS TABLE (
    barcode text,
    stock_no text,
    item_description text,
    unit_of_measure text,
    scan_count bigint,
    needs_stock_selection boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_barcode text := btrim(p_barcode);
    v_stock_no text := nullif(btrim(p_stock_no), '');
    v_item_description text;
    v_unit_of_measure text;
    v_item_matches integer;
    v_scan public.tafi_admin_stock_in_scans%ROWTYPE;
BEGIN
    IF p_session_token IS NULL THEN
        RAISE EXCEPTION 'A valid TAFI Admin session is required.';
    END IF;

    IF v_barcode IS NULL OR v_barcode = '' THEN
        RAISE EXCEPTION 'A barcode is required.';
    END IF;

    -- Reuse the installed RPC's session and expiry validation.
    PERFORM 1
    FROM public.tafi_admin_list_inventory_information(p_session_token);

    IF v_stock_no IS NULL THEN
        UPDATE public.tafi_admin_stock_in_scans AS saved
        SET scan_count = saved.scan_count + 1,
            updated_at = now()
        WHERE saved.barcode = v_barcode
        RETURNING saved.* INTO v_scan;

        IF FOUND THEN
            RETURN QUERY
            SELECT v_scan.barcode, v_scan.stock_no, v_scan.item_description,
                   v_scan.unit_of_measure, v_scan.scan_count, false;
        ELSE
            RETURN QUERY
            SELECT v_barcode, NULL::text, NULL::text, NULL::text, 0::bigint, true;
        END IF;
        RETURN;
    END IF;

    SELECT count(*)::integer
    INTO v_item_matches
    FROM public.inventory_information AS inventory
    WHERE inventory.stock_no = v_stock_no;

    IF v_item_matches = 0 THEN
        RAISE EXCEPTION 'The selected stock number does not exist.';
    ELSIF v_item_matches > 1 THEN
        RAISE EXCEPTION 'The selected stock number is not unique.';
    END IF;

    SELECT inventory.item_description, inventory.unit_of_measure
    INTO v_item_description, v_unit_of_measure
    FROM public.inventory_information AS inventory
    WHERE inventory.stock_no = v_stock_no;

    -- ON CONSTRAINT avoids ambiguity with the "barcode" output column.
    INSERT INTO public.tafi_admin_stock_in_scans AS saved (
        barcode,
        stock_no,
        item_description,
        unit_of_measure,
        scan_count
    )
    VALUES (
        v_barcode,
        v_stock_no,
        v_item_description,
        v_unit_of_measure,
        1
    )
    ON CONFLICT ON CONSTRAINT tafi_admin_stock_in_scans_pkey DO UPDATE
    SET scan_count = saved.scan_count + 1,
        updated_at = now()
    WHERE saved.stock_no = EXCLUDED.stock_no
      AND saved.item_description = EXCLUDED.item_description
      AND saved.unit_of_measure = EXCLUDED.unit_of_measure
    RETURNING saved.* INTO v_scan;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'This barcode is already linked to a different item.';
    END IF;

    RETURN QUERY
    SELECT v_scan.barcode, v_scan.stock_no, v_scan.item_description,
           v_scan.unit_of_measure, v_scan.scan_count, false;
END;
$$;

DROP FUNCTION IF EXISTS public.tafi_admin_list_stock_in_scans(uuid);

CREATE FUNCTION public.tafi_admin_list_stock_in_scans(
    p_session_token uuid
)
RETURNS TABLE (
    barcode text,
    stock_no text,
    item_description text,
    unit_of_measure text,
    scan_count bigint,
    needs_stock_selection boolean,
    updated_at timestamptz,
    created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
    IF p_session_token IS NULL THEN
        RAISE EXCEPTION 'A valid TAFI Admin session is required.';
    END IF;

    -- Reuse the installed RPC's session and expiry validation.
    PERFORM 1
    FROM public.tafi_admin_list_inventory_information(p_session_token);

    RETURN QUERY
    SELECT saved.barcode, saved.stock_no, saved.item_description,
           saved.unit_of_measure, saved.scan_count, false,
           saved.updated_at, saved.created_at
    FROM public.tafi_admin_stock_in_scans AS saved
    ORDER BY saved.stock_no, saved.barcode;
END;
$$;

DROP FUNCTION IF EXISTS public.tafi_admin_list_stock_inventory(uuid);

CREATE FUNCTION public.tafi_admin_list_stock_inventory(
    p_session_token uuid
)
RETURNS TABLE (
    stock_inventory_id uuid,
    inventory_id uuid,
    stock_no text,
    item_description text,
    unit_of_measure text,
    category text,
    available numeric,
    created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM public.tafi_admin_session AS admin_session
        WHERE admin_session.session_token = p_session_token
          AND admin_session.expires_at > now()
    ) THEN
        RAISE EXCEPTION 'TAFI Admin session is invalid or expired' USING ERRCODE = '28000';
    END IF;

    RETURN QUERY
    SELECT stock.id,
           stock.inventory_id,
           stock.stock_no,
           stock.item_description,
           stock.unit_of_measure,
           inventory.category,
           COALESCE(barcode_totals.item_count, 0::numeric),
           stock.created_at
    FROM public.tafi_stock_inventory AS stock
    JOIN public.inventory_information AS inventory
      ON inventory.id = stock.inventory_id
    LEFT JOIN (
        SELECT saved.stock_no, SUM(saved.scan_count)::numeric AS item_count
        FROM public.tafi_admin_stock_in_scans AS saved
        GROUP BY saved.stock_no
    ) AS barcode_totals
      ON barcode_totals.stock_no = stock.stock_no
    ORDER BY inventory.stock_no, stock.created_at DESC;
END;
$$;

REVOKE ALL ON FUNCTION public.tafi_admin_record_stock_in_scan(uuid, text, text)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.tafi_admin_list_stock_in_scans(uuid)
    FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.tafi_admin_list_stock_inventory(uuid)
    FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.tafi_admin_record_stock_in_scan(uuid, text, text)
    TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.tafi_admin_list_stock_in_scans(uuid)
    TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.tafi_admin_list_stock_inventory(uuid)
    TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
-- ===== SOURCE MIGRATION: tafi_admin_tafi_cdj.sql =====
-- Run after tafi_cdj.sql and tafi_admin_management.sql.
begin;

create or replace function public.tafi_admin_create_tafi_cdj_entry(
  p_session_token uuid,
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
  v_entry_id uuid;
  v_cash numeric := coalesce(p_cash, 0);
  v_bank_transfer numeric := coalesce(p_bank_transfer, 0);
  v_gcash numeric := coalesce(p_gcash, 0);
  v_cwt numeric := coalesce(p_cwt, 0);
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(btrim(p_description), '') is null
    or nullif(btrim(p_payee_supplier), '') is null then
    raise exception 'Description and Payee / Supplier are required';
  end if;

  if p_account_titles is null or btrim(p_account_titles) not in (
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
    raise exception 'Amounts must be finite values of zero or greater';
  end if;

  if v_cash <> round(v_cash, 2)
    or v_bank_transfer <> round(v_bank_transfer, 2)
    or v_gcash <> round(v_gcash, 2)
    or v_cwt <> round(v_cwt, 2) then
    raise exception 'Amounts can have up to two decimal places';
  end if;

  if v_cash + v_bank_transfer + v_gcash + v_cwt <= 0 then
    raise exception 'Enter an amount greater than zero';
  end if;

  insert into public.tafi_cdj (
    ref_no,
    disbursement_voucher_no,
    description,
    account_titles,
    payee_supplier,
    tin,
    cash,
    bank_transfer,
    gcash,
    cwt
  )
  values (
    coalesce(btrim(p_ref_no), ''),
    coalesce(btrim(p_disbursement_voucher_no), ''),
    btrim(p_description),
    btrim(p_account_titles),
    btrim(p_payee_supplier),
    coalesce(btrim(p_tin), ''),
    v_cash,
    v_bank_transfer,
    v_gcash,
    v_cwt
  )
  returning id into v_entry_id;

  return v_entry_id;
end;
$$;

create or replace function public.tafi_admin_list_tafi_cdj_entries(
  p_session_token uuid,
  p_offset integer,
  p_limit integer
)
returns table (
  id uuid,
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
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'Invalid TAFI Cash Disbursement Journal page range';
  end if;

  return query
  select entry.id,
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
  from public.tafi_cdj as entry
  order by entry."date" desc, entry.created_at desc
  limit p_limit
  offset p_offset;
end;
$$;

revoke all on function public.tafi_admin_create_tafi_cdj_entry(
  uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) from public;
grant execute on function public.tafi_admin_create_tafi_cdj_entry(
  uuid, text, text, text, text, text, text, numeric, numeric, numeric, numeric
) to anon, authenticated;
revoke all on function public.tafi_admin_list_tafi_cdj_entries(uuid, integer, integer)
  from public;
grant execute on function public.tafi_admin_list_tafi_cdj_entries(uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: tafi_stock_inventory.sql =====
-- Run after tafi_admin_inventory.sql.
begin;

create unique index if not exists inventory_information_stock_link_idx
  on public.inventory_information (id, stock_no, item_description, unit_of_measure);

create table if not exists public.tafi_stock_inventory (
  id uuid primary key default gen_random_uuid(),
  inventory_id uuid not null unique,
  stock_no text not null,
  item_description text not null,
  unit_of_measure text not null,
  available numeric(14, 3) not null default 0
    check (available >= 0 and available = trunc(available)),
  created_at timestamptz not null default now(),
  foreign key (inventory_id, stock_no, item_description, unit_of_measure)
    references public.inventory_information(id, stock_no, item_description, unit_of_measure)
    on delete restrict
);

alter table public.tafi_stock_inventory enable row level security;
revoke all on table public.tafi_stock_inventory from public, anon, authenticated;

drop function if exists public.tafi_admin_list_stock_inventory(uuid);
create function public.tafi_admin_list_stock_inventory(
  p_session_token uuid
)
returns table (
  stock_inventory_id uuid,
  inventory_id uuid,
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
  select stock.id,
         stock.inventory_id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         inventory.category,
         stock.available,
         stock.created_at
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by inventory.stock_no, stock.created_at desc;
end;
$$;

drop function if exists public.accountant_list_tafi_stock_inventory(uuid);
create function public.accountant_list_tafi_stock_inventory(
  p_session_token uuid
)
returns table (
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
  select stock.id,
         stock.stock_no,
         stock.item_description,
         stock.unit_of_measure,
         inventory.category,
         stock.available,
         stock.created_at
  from public.tafi_stock_inventory as stock
  join public.inventory_information as inventory
    on inventory.id = stock.inventory_id
  order by inventory.stock_no, stock.created_at desc;
end;
$$;

drop function if exists public.tafi_admin_create_stock_inventory(uuid, uuid, numeric);
drop function if exists public.tafi_admin_create_stock_inventory(uuid, uuid);
create function public.tafi_admin_create_stock_inventory(
  p_session_token uuid,
  p_inventory_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  stock_inventory_id uuid;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if p_inventory_id is null then
    raise exception 'An inventory item is required';
  end if;

  insert into public.tafi_stock_inventory (
    inventory_id,
    stock_no,
    item_description,
    unit_of_measure
  )
  select inventory.id,
         inventory.stock_no,
         inventory.item_description,
         inventory.unit_of_measure
  from public.inventory_information as inventory
  where inventory.id = p_inventory_id
  returning id into stock_inventory_id;

  if not found then
    raise exception 'The selected inventory item does not exist';
  end if;

  return stock_inventory_id;
end;
$$;

revoke all on function public.tafi_admin_list_stock_inventory(uuid) from public;
revoke all on function public.accountant_list_tafi_stock_inventory(uuid) from public;
revoke all on function public.tafi_admin_create_stock_inventory(uuid, uuid) from public;

grant execute on function public.tafi_admin_list_stock_inventory(uuid) to anon, authenticated;
grant execute on function public.accountant_list_tafi_stock_inventory(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_create_stock_inventory(uuid, uuid) to anon, authenticated;

commit;
