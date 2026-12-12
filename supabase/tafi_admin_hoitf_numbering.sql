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
