-- TAFI SYSTEM SUPABASE SCHEMA - PART 06 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: branch_employee_holiday_pay.sql =====
begin;

-- Run after tafi_complete_schema.sql, branch_employee_contributions.sql,
-- and branch_employee_overtime_hours.sql.
create table if not exists public.branch_employee_holiday_pay (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  holiday_date date not null,
  addition_type text not null check (
    addition_type in ('holiday_regular_pay', 'special_nonworking_holiday')
  ),
  percentage numeric(7, 2) not null check (percentage >= 0 and percentage <= 1000),
  daily_rate numeric(12, 2) not null check (daily_rate >= 0),
  amount numeric(12, 2) not null check (amount >= 0),
  created_by_branch_admin_id uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, employee_code, holiday_date, addition_type),
  constraint branch_employee_holiday_pay_week check (
    period_end >= period_start
    and period_end <= period_start + 6
    and holiday_date between period_start and period_end
  ),
  constraint branch_employee_holiday_pay_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code) on update cascade on delete restrict,
  constraint branch_employee_holiday_pay_admin_fk
    foreign key (created_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

create index if not exists branch_employee_holiday_pay_period_idx
  on public.branch_employee_holiday_pay (branch_id, period_start, addition_type, employee_code);

create table if not exists public.branch_employee_holiday_pay_base (
  branch_id uuid not null references public.branch(id) on delete cascade,
  employee_code text not null,
  period_start date not null,
  period_end date not null,
  addition_type text not null check (
    addition_type in ('holiday_regular_pay', 'special_nonworking_holiday')
  ),
  amount numeric(12, 2) not null default 0 check (amount >= 0),
  primary key (branch_id, employee_code, period_start, addition_type),
  constraint branch_employee_holiday_pay_base_employee_fk
    foreign key (branch_id, employee_code)
    references public.employee (branch_id, employee_code) on update cascade on delete restrict
);

create table if not exists public.branch_employee_holiday_pay_rule (
  branch_id uuid not null references public.branch(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  holiday_date date not null,
  addition_type text not null check (
    addition_type in ('holiday_regular_pay', 'special_nonworking_holiday')
  ),
  percentage numeric(7, 2) not null check (percentage >= 0 and percentage <= 1000),
  eligible_classifications text[] not null check (
    cardinality(eligible_classifications) > 0
    and array_position(eligible_classifications, null) is null
    and eligible_classifications <@ array['Regular', 'Probationary', 'Trainee', 'OnCall']::text[]
  ),
  updated_by_branch_admin_id uuid not null,
  updated_at timestamptz not null default now(),
  primary key (branch_id, holiday_date, addition_type),
  constraint branch_employee_holiday_pay_rule_week check (
    period_end >= period_start
    and period_end <= period_start + 6
    and holiday_date between period_start and period_end
  ),
  constraint branch_employee_holiday_pay_rule_admin_fk
    foreign key (updated_by_branch_admin_id, branch_id)
    references public.branch_admin (id, branch_id) on delete restrict
);

alter table public.branch_employee_holiday_pay_rule
  drop constraint if exists branch_employee_holiday_pay_rule_eligible_classifications_check;
alter table public.branch_employee_holiday_pay_rule
  add constraint branch_employee_holiday_pay_rule_eligible_classifications_check
  check (
    cardinality(eligible_classifications) > 0
    and array_position(eligible_classifications, null) is null
    and eligible_classifications <@ array['Regular', 'Probationary', 'Trainee', 'OnCall']::text[]
  );

insert into public.branch_employee_holiday_pay_rule (
  branch_id, period_start, period_end, holiday_date, addition_type,
  percentage, eligible_classifications, updated_by_branch_admin_id
)
select
  holiday.branch_id,
  min(holiday.period_start),
  max(holiday.period_end),
  holiday.holiday_date,
  holiday.addition_type,
  max(holiday.percentage),
  array_agg(distinct employee.employment_classification)
    filter (where employee.employment_classification in ('Regular', 'Probationary', 'Trainee', 'OnCall')),
  (array_agg(holiday.created_by_branch_admin_id))[1]
from public.branch_employee_holiday_pay as holiday
join public.employee as employee
  on employee.branch_id = holiday.branch_id
  and employee.employee_code = holiday.employee_code
group by holiday.branch_id, holiday.holiday_date, holiday.addition_type
having count(*) filter (
  where employee.employment_classification in ('Regular', 'Probationary', 'Trainee', 'OnCall')
) > 0
on conflict (branch_id, holiday_date, addition_type) do nothing;

alter table public.branch_employee_holiday_pay enable row level security;
alter table public.branch_employee_holiday_pay_base enable row level security;
alter table public.branch_employee_holiday_pay_rule enable row level security;
revoke all on table public.branch_employee_holiday_pay from public, anon, authenticated;
revoke all on table public.branch_employee_holiday_pay_base from public, anon, authenticated;
revoke all on table public.branch_employee_holiday_pay_rule from public, anon, authenticated;

create or replace function public.branch_admin_list_holiday_pay(
  p_session_token uuid,
  p_period_start date,
  p_period_end date
)
returns table (
  id uuid,
  employee_code text,
  employee_name text,
  period_start date,
  period_end date,
  holiday_date date,
  addition_type text,
  percentage numeric,
  daily_rate numeric,
  amount numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid holiday pay date range is required';
  end if;

  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select holiday.id, holiday.employee_code, employee.name,
    holiday.period_start, holiday.period_end, holiday.holiday_date,
    holiday.addition_type, holiday.percentage, holiday.daily_rate, holiday.amount
  from public.branch_employee_holiday_pay as holiday
  join public.employee as employee
    on employee.branch_id = holiday.branch_id
    and employee.employee_code = holiday.employee_code
  where holiday.branch_id = v_branch_id
    and holiday.holiday_date between p_period_start and p_period_end
  order by holiday.holiday_date desc, holiday.addition_type, employee.name;
end;
$$;

create or replace function public.branch_admin_list_holiday_pay_rules(
  p_session_token uuid,
  p_period_start date,
  p_period_end date
)
returns table (
  period_start date,
  period_end date,
  holiday_date date,
  addition_type text,
  percentage numeric,
  eligible_classifications text[]
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  if p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid holiday rule date range is required';
  end if;

  select ba.branch_id into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select rule.period_start, rule.period_end, rule.holiday_date,
    rule.addition_type, rule.percentage, rule.eligible_classifications
  from public.branch_employee_holiday_pay_rule as rule
  where rule.branch_id = v_branch_id
    and rule.holiday_date between p_period_start and p_period_end
  order by rule.holiday_date desc, rule.addition_type;
end;
$$;

drop function if exists public.branch_admin_save_holiday_pay(uuid, date, date, date, text, numeric);

create or replace function public.branch_admin_save_holiday_pay(
  p_session_token uuid,
  p_period_start date,
  p_period_end date,
  p_holiday_date date,
  p_addition_type text,
  p_percentage numeric,
  p_eligible_classifications text[]
)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_branch_id uuid;
  v_employee_count integer;
  v_total_amount numeric;
begin
  select ba.id, ba.branch_id into v_admin_id, v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as ba on ba.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_period_start is null or p_period_end is null
    or p_period_end < p_period_start or p_period_end > p_period_start + 6
    or p_holiday_date is null
    or p_holiday_date < p_period_start or p_holiday_date > p_period_end then
    raise exception 'Choose a holiday date within a valid payroll week';
  end if;
  if p_addition_type is null or p_addition_type not in (
    'holiday_regular_pay', 'special_nonworking_holiday'
  ) then
    raise exception 'Choose a valid holiday pay type';
  end if;
  if p_percentage is null or p_percentage < 0 or p_percentage > 1000 then
    raise exception 'Enter a holiday pay percentage between 0 and 1000';
  end if;
  if p_eligible_classifications is null
    or cardinality(p_eligible_classifications) = 0
    or array_position(p_eligible_classifications, null) is not null
    or not (p_eligible_classifications <@ array['Regular', 'Probationary', 'Trainee', 'OnCall']::text[]) then
    raise exception 'Select at least one valid employee classification';
  end if;

  insert into public.branch_employee_holiday_pay_rule (
    branch_id, period_start, period_end, holiday_date, addition_type,
    percentage, eligible_classifications, updated_by_branch_admin_id, updated_at
  )
  values (
    v_branch_id, p_period_start, p_period_end, p_holiday_date, p_addition_type,
    p_percentage, p_eligible_classifications, v_admin_id, now()
  )
  on conflict (branch_id, holiday_date, addition_type) do update
  set period_start = excluded.period_start,
    period_end = excluded.period_end,
    percentage = excluded.percentage,
    eligible_classifications = excluded.eligible_classifications,
    updated_by_branch_admin_id = excluded.updated_by_branch_admin_id,
    updated_by_tafi_admin_id = null,
    updated_at = now();

  insert into public.branch_employee_holiday_pay_base (
    branch_id, employee_code, period_start, period_end, addition_type, amount
  )
  select
    v_branch_id,
    employee.employee_code,
    p_period_start,
    p_period_end,
    p_addition_type,
    coalesce(existing_addition.amount, 0)
  from public.employee as employee
  left join public.branch_employee_payroll_addition as existing_addition
    on existing_addition.branch_id = v_branch_id
    and existing_addition.employee_code = employee.employee_code
    and existing_addition.period_start = p_period_start
    and existing_addition.period_end = p_period_end
    and existing_addition.addition_type = p_addition_type
  where employee.branch_id = v_branch_id
    and employee.employment_status = 'active'
  on conflict (branch_id, employee_code, period_start, addition_type) do nothing;

  delete from public.branch_employee_holiday_pay as holiday
  using public.employee as employee
  where holiday.branch_id = v_branch_id
    and holiday.holiday_date = p_holiday_date
    and holiday.addition_type = p_addition_type
    and employee.branch_id = holiday.branch_id
    and employee.employee_code = holiday.employee_code
    and (
      employee.employment_status <> 'active'
      or not (employee.employment_classification = any(p_eligible_classifications))
    );

  insert into public.branch_employee_holiday_pay (
    branch_id, employee_code, period_start, period_end, holiday_date,
    addition_type, percentage, daily_rate, amount, created_by_branch_admin_id
  )
  select
    v_branch_id,
    employee.employee_code,
    p_period_start,
    p_period_end,
    p_holiday_date,
    p_addition_type,
    p_percentage,
    employee.daily_rate,
    round(employee.daily_rate * p_percentage / 100, 2),
    v_admin_id
  from public.employee as employee
  where employee.branch_id = v_branch_id
    and employee.employment_status = 'active'
    and employee.employment_classification = any(p_eligible_classifications)
  on conflict (branch_id, employee_code, holiday_date, addition_type) do update
  set period_start = excluded.period_start,
    period_end = excluded.period_end,
    percentage = excluded.percentage,
    daily_rate = excluded.daily_rate,
    amount = excluded.amount,
    created_by_branch_admin_id = excluded.created_by_branch_admin_id,
    created_by_tafi_admin_id = null,
    updated_at = now();

  get diagnostics v_employee_count = row_count;
  if v_employee_count = 0 then
    raise exception 'No active employees match the selected classifications';
  end if;

  insert into public.branch_employee_payroll_addition (
    branch_id, employee_code, period_start, period_end, addition_type,
    amount, created_by_branch_admin_id
  )
  select
    v_branch_id,
    employee.employee_code,
    p_period_start,
    p_period_end,
    p_addition_type,
    base.amount + coalesce(holiday_totals.amount, 0),
    v_admin_id
  from public.branch_employee_holiday_pay_base as base
  join public.employee as employee
    on employee.branch_id = base.branch_id
    and employee.employee_code = base.employee_code
  left join lateral (
    select sum(holiday.amount) as amount
    from public.branch_employee_holiday_pay as holiday
    where holiday.branch_id = v_branch_id
      and holiday.employee_code = base.employee_code
      and holiday.period_start = p_period_start
      and holiday.addition_type = p_addition_type
  ) as holiday_totals on true
  where base.branch_id = v_branch_id
    and base.period_start = p_period_start
    and base.addition_type = p_addition_type
  on conflict (branch_id, employee_code, period_start, addition_type) do update
  set period_end = excluded.period_end,
    amount = excluded.amount,
    created_by_branch_admin_id = excluded.created_by_branch_admin_id,
    created_by_tafi_admin_id = null,
    updated_at = now();

  select coalesce(sum(holiday.amount), 0)
  into v_total_amount
  from public.branch_employee_holiday_pay as holiday
  where holiday.branch_id = v_branch_id
    and holiday.period_start = p_period_start
    and holiday.holiday_date = p_holiday_date
    and holiday.addition_type = p_addition_type;

  return v_total_amount;
end;
$$;

revoke all on function public.branch_admin_list_holiday_pay(uuid, date, date) from public;
revoke all on function public.branch_admin_list_holiday_pay_rules(uuid, date, date) from public;
revoke all on function public.branch_admin_save_holiday_pay(uuid, date, date, date, text, numeric, text[]) from public, anon, authenticated;
grant execute on function public.branch_admin_list_holiday_pay(uuid, date, date) to anon, authenticated;
grant execute on function public.branch_admin_list_holiday_pay_rules(uuid, date, date) to anon, authenticated;

comment on table public.branch_employee_holiday_pay is
  'Per-employee holiday pay calculated from a percentage of each eligible employee daily rate.';

commit;
-- ===== SOURCE MIGRATION: cash_receipts_targets.sql =====
-- Run after branch_management.sql and cash_receipts_journal.sql.
begin;

create table if not exists public.targets (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  "date" date not null,
  target_sales numeric(14, 2),
  total_gross_sales numeric(14, 2),
  target_vs_achieved numeric(14, 2),
  target_vs_achievement_rate numeric(16, 8),
  sales_variance_percentage numeric(16, 8),
  created_at timestamptz not null default now(),
  unique (branch_id, "date"),
  check (target_sales is null or target_sales >= 0)
);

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

alter table public.targets enable row level security;
revoke all on table public.targets from public, anon, authenticated;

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

drop trigger if exists targets_calculate_fields on public.targets;
create trigger targets_calculate_fields
before insert or update on public.targets
for each row execute function public.targets_calculate_fields();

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
  return;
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

drop trigger if exists cash_receipts_journal_apply_recurring_target
  on public.cash_receipts_journal;
drop trigger if exists targets_sync_cash_receipts_fields on public.cash_receipts_journal;
drop function if exists public.targets_sync_cash_receipts_fields();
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

drop function if exists public.branch_admin_create_sales_target(uuid, date, numeric);
drop function if exists public.branch_admin_update_sales_target(uuid, uuid, date, numeric);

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

revoke all on function public.targets_calculate_fields()
  from public, anon, authenticated;
revoke all on function public.targets_refresh_from_cash_receipts(uuid, date)
  from public, anon, authenticated;
revoke all on function public.cash_receipts_journal_sync_targets()
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_sales_targets(uuid, integer, integer)
  from public, anon, authenticated;
grant execute on function public.branch_admin_list_sales_targets(uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: deposit.sql =====
-- Run after branch_management.sql and cash_receipts_journal.sql.
begin;

create table if not exists public.deposit (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  date_deposit date not null,
  deposit_am numeric(14, 2) not null default 0,
  deposit_pm numeric(14, 2) not null default 0,
  total_deposit numeric(14, 2) not null default 0,
  deposit_vs_cash_sales numeric(14, 2),
  created_at timestamptz not null default now(),
  unique (branch_id, date_deposit)
);

create index if not exists deposit_branch_date_idx
  on public.deposit (branch_id, date_deposit desc);

alter table public.deposit enable row level security;
revoke all on table public.deposit from public, anon, authenticated;

create or replace function public.deposit_calculate_fields()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.date_deposit is null
    or new.deposit_am is null or new.deposit_am < 0 or new.deposit_am <> round(new.deposit_am, 2)
    or new.deposit_pm is null or new.deposit_pm < 0 or new.deposit_pm <> round(new.deposit_pm, 2) then
    raise exception 'Enter a deposit date and valid AM and PM amounts with up to two decimal places';
  end if;

  new.total_deposit := new.deposit_am + new.deposit_pm;
  select greatest(entry.net_cash_available, entry.cash_count) - new.total_deposit
  into new.deposit_vs_cash_sales
  from public.cash_receipts_journal as entry
  where entry.branch_id = new.branch_id
    and entry."date" = new.date_deposit
  order by entry.created_at desc, entry.id desc
  limit 1;

  if not found then
    new.deposit_vs_cash_sales := null;
  end if;
  return new;
end;
$$;

drop trigger if exists deposit_calculate_fields on public.deposit;
create trigger deposit_calculate_fields
before insert or update on public.deposit
for each row execute function public.deposit_calculate_fields();

create or replace function public.deposit_sync_cash_receipts_fields()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    update public.deposit as saved_deposit
    set deposit_vs_cash_sales = null
    where saved_deposit.branch_id = old.branch_id
      and saved_deposit.date_deposit = old."date";
    return old;
  end if;

  if tg_op = 'UPDATE'
    and (old.branch_id, old."date") is distinct from (new.branch_id, new."date") then
    update public.deposit as saved_deposit
    set deposit_vs_cash_sales = null
    where saved_deposit.branch_id = old.branch_id
      and saved_deposit.date_deposit = old."date";
  end if;

  update public.deposit as saved_deposit
  set deposit_vs_cash_sales = (
    select greatest(entry.net_cash_available, entry.cash_count) - saved_deposit.total_deposit
    from public.cash_receipts_journal as entry
    where entry.branch_id = saved_deposit.branch_id
      and entry."date" = saved_deposit.date_deposit
    order by entry.created_at desc, entry.id desc
    limit 1
  )
  where saved_deposit.branch_id = new.branch_id
    and saved_deposit.date_deposit = new."date";
  return new;
end;
$$;

drop trigger if exists deposit_sync_cash_receipts_fields on public.cash_receipts_journal;
create trigger deposit_sync_cash_receipts_fields
after insert or update or delete on public.cash_receipts_journal
for each row execute function public.deposit_sync_cash_receipts_fields();

create or replace function public.branch_admin_create_deposit(
  p_session_token uuid,
  p_date_deposit date,
  p_deposit_am numeric,
  p_deposit_pm numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_deposit_id uuid;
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
  if p_date_deposit is null
    or p_deposit_am is null or p_deposit_am < 0 or p_deposit_am <> round(p_deposit_am, 2)
    or p_deposit_pm is null or p_deposit_pm < 0 or p_deposit_pm <> round(p_deposit_pm, 2) then
    raise exception 'Enter a deposit date and valid AM and PM amounts with up to two decimal places';
  end if;
  if not exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry."date" = p_date_deposit
  ) then
    raise exception 'No Cash Receipts Journal entry exists for this branch and date';
  end if;

  insert into public.deposit (branch_id, date_deposit, deposit_am, deposit_pm)
  values (v_branch_id, p_date_deposit, p_deposit_am, p_deposit_pm)
  returning id into v_deposit_id;
  return v_deposit_id;
end;
$$;

create or replace function public.branch_admin_update_deposit(
  p_session_token uuid,
  p_deposit_id uuid,
  p_date_deposit date,
  p_deposit_am numeric,
  p_deposit_pm numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_deposit_id uuid;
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
  if p_deposit_id is null or p_date_deposit is null
    or p_deposit_am is null or p_deposit_am < 0 or p_deposit_am <> round(p_deposit_am, 2)
    or p_deposit_pm is null or p_deposit_pm < 0 or p_deposit_pm <> round(p_deposit_pm, 2) then
    raise exception 'Select a deposit and enter a date and valid AM and PM amounts with up to two decimal places';
  end if;
  if not exists (
    select 1
    from public.cash_receipts_journal as entry
    where entry.branch_id = v_branch_id
      and entry."date" = p_date_deposit
  ) then
    raise exception 'No Cash Receipts Journal entry exists for this branch and date';
  end if;

  update public.deposit as saved_deposit
  set date_deposit = p_date_deposit,
    deposit_am = p_deposit_am,
    deposit_pm = p_deposit_pm
  where saved_deposit.id = p_deposit_id
    and saved_deposit.branch_id = v_branch_id
  returning saved_deposit.id into v_deposit_id;

  if not found then
    raise exception 'Deposit was not found in your branch';
  end if;
  return v_deposit_id;
end;
$$;

create or replace function public.branch_admin_list_deposits(
  p_session_token uuid,
  p_offset integer default 0,
  p_limit integer default 500
)
returns setof public.deposit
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
    raise exception 'Invalid deposit page range';
  end if;

  return query
  select saved_deposit.*
  from public.deposit as saved_deposit
  where saved_deposit.branch_id = v_branch_id
  order by saved_deposit.date_deposit desc, saved_deposit.created_at desc
  offset p_offset
  limit p_limit;
end;
$$;

revoke all on function public.deposit_calculate_fields()
  from public, anon, authenticated;
revoke all on function public.deposit_sync_cash_receipts_fields()
  from public, anon, authenticated;
revoke all on function public.branch_admin_create_deposit(uuid, date, numeric, numeric)
  from public, anon, authenticated;
revoke all on function public.branch_admin_update_deposit(uuid, uuid, date, numeric, numeric)
  from public, anon, authenticated;
revoke all on function public.branch_admin_list_deposits(uuid, integer, integer)
  from public, anon, authenticated;
grant execute on function public.branch_admin_create_deposit(uuid, date, numeric, numeric)
  to anon, authenticated;
grant execute on function public.branch_admin_update_deposit(uuid, uuid, date, numeric, numeric)
  to anon, authenticated;
grant execute on function public.branch_admin_list_deposits(uuid, integer, integer)
  to anon, authenticated;

notify pgrst, 'reload schema';

commit;
-- ===== SOURCE MIGRATION: employee_app_authentication.sql =====
begin;

-- Run after super_admin_standalone_employee_accounts.sql.
-- Only active employee-linked accounts can authenticate to the employee app.

create table if not exists public.employee_app_session (
  session_token uuid primary key default gen_random_uuid(),
  employee_account_id uuid not null
    references public.employee_account(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);

create index if not exists employee_app_session_expiry_idx
  on public.employee_app_session (expires_at);

create index if not exists employee_app_session_account_expiry_idx
  on public.employee_app_session (employee_account_id, expires_at);

alter table public.employee_app_session enable row level security;
revoke all on table public.employee_app_session from public, anon, authenticated;

create or replace function public.employee_app_revoke_sessions_on_password_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.password_hash is distinct from old.password_hash then
    delete from public.employee_app_session
    where employee_account_id = new.id;
  end if;

  return new;
end;
$$;

revoke all on function public.employee_app_revoke_sessions_on_password_change() from public;

drop trigger if exists employee_app_revoke_sessions_on_password_change
  on public.employee_account;

create trigger employee_app_revoke_sessions_on_password_change
after update of password_hash on public.employee_account
for each row
execute function public.employee_app_revoke_sessions_on_password_change();

create or replace function public.employee_app_revoke_sessions_on_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.employment_status is distinct from old.employment_status
    and new.employment_status <> 'active' then
    delete from public.employee_app_session as app_session
    using public.employee_account as account
    where account.id = app_session.employee_account_id
      and account.employee_id = new.id;
  end if;

  return new;
end;
$$;

revoke all on function public.employee_app_revoke_sessions_on_status_change() from public;

drop trigger if exists employee_app_revoke_sessions_on_status_change
  on public.employee;

create trigger employee_app_revoke_sessions_on_status_change
after update of employment_status on public.employee
for each row
execute function public.employee_app_revoke_sessions_on_status_change();

create or replace function public.employee_app_login(
  p_email text,
  p_password text
)
returns table (
  session_token uuid,
  session_expires_at timestamptz,
  account_id uuid,
  employee_id uuid,
  account_email text,
  employee_code text,
  employee_name text,
  branch_id uuid,
  branch_name text,
  employment_status text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_account record;
  v_session_token uuid := gen_random_uuid();
  v_session_expires_at timestamptz := now() + interval '12 hours';
begin
  if p_email is null or p_password is null then
    return;
  end if;

  select account.id,
    account.employee_id,
    account.email as account_email,
    employee.employee_code,
    employee.name as employee_name,
    employee.branch_id,
    branch.name as branch_name,
    employee.employment_status
  into v_account
  from public.employee_account as account
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where lower(account.email) = lower(trim(p_email))
    and account.password_hash = extensions.crypt(
      p_password,
      account.password_hash
    )
    and employee.employment_status = 'active'
  limit 1;

  if not found then
    return;
  end if;

  delete from public.employee_app_session
  where expires_at <= now();

  insert into public.employee_app_session (
    session_token,
    employee_account_id,
    expires_at
  )
  values (
    v_session_token,
    v_account.id,
    v_session_expires_at
  );

  return query
  select v_session_token,
    v_session_expires_at,
    v_account.id,
    v_account.employee_id,
    v_account.account_email,
    v_account.employee_code,
    v_account.employee_name,
    v_account.branch_id,
    v_account.branch_name,
    v_account.employment_status;
end;
$$;

create or replace function public.employee_app_get_profile(
  p_session_token uuid
)
returns table (
  account_id uuid,
  employee_id uuid,
  account_email text,
  employee_code text,
  employee_name text,
  branch_id uuid,
  branch_name text,
  employment_status text,
  session_expires_at timestamptz
)
language sql
security definer
set search_path = ''
as $$
  select account.id,
    employee.id,
    account.email,
    employee.employee_code,
    employee.name,
    employee.branch_id,
    branch.name,
    employee.employment_status,
    app_session.expires_at
  from public.employee_app_session as app_session
  join public.employee_account as account
    on account.id = app_session.employee_account_id
  join public.employee as employee
    on employee.id = account.employee_id
  join public.branch as branch
    on branch.id = employee.branch_id
  where app_session.session_token = p_session_token
    and app_session.expires_at > now()
    and employee.employment_status = 'active';
$$;

create or replace function public.employee_app_logout(
  p_session_token uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.employee_app_session
  where session_token = p_session_token;

  return found;
end;
$$;

revoke all on function public.employee_app_login(text, text) from public;
revoke all on function public.employee_app_get_profile(uuid) from public;
revoke all on function public.employee_app_logout(uuid) from public;

grant execute on function public.employee_app_login(text, text) to anon, authenticated;
grant execute on function public.employee_app_get_profile(uuid) to anon, authenticated;
grant execute on function public.employee_app_logout(uuid) to anon, authenticated;

commit;
