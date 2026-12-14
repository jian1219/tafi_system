-- TAFI SYSTEM SUPABASE SCHEMA - PART 13 OF 26
-- Run this part only in the new, empty Supabase project.
-- Run parts in numeric order, one at a time; stop if any part reports an error.
-- These files create schema/RPCs only; they do not import your current records or files.

-- ===== SOURCE MIGRATION: ap_supplier_masterlist.sql =====
-- Run after accountant_management.sql, tafi_admin_management.sql, and
-- accountant_ap_subsidiary_ledger.sql.
create table if not exists public.tafi_ap_supplier_masterlist (
  supplier_id uuid primary key default gen_random_uuid(),
  supplier_name text not null,
  contact_person text,
  contact_no text,
  address text,
  product_category text,
  payment_terms text,
  tin text,
  bank_details text,
  credit_limit numeric(14, 2)
    check (credit_limit is null or credit_limit >= 0),
  delivery_lead_time text,
  terms text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists tafi_ap_supplier_masterlist_name_unique
  on public.tafi_ap_supplier_masterlist (lower(btrim(supplier_name)));

alter table public.tafi_ap_supplier_masterlist enable row level security;
revoke all on table public.tafi_ap_supplier_masterlist from public, anon, authenticated;

create or replace function public.accountant_list_ap_supplier_masterlist(
  p_session_token uuid
)
returns table (
  supplier_id uuid,
  supplier_name text,
  contact_person text,
  contact_no text,
  address text,
  product_category text,
  payment_terms text,
  tin text,
  bank_details text,
  credit_limit numeric,
  delivery_lead_time text,
  terms text,
  notes text,
  created_at timestamptz,
  updated_at timestamptz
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
  select supplier.supplier_id,
         supplier.supplier_name,
         supplier.contact_person,
         supplier.contact_no,
         supplier.address,
         supplier.product_category,
         supplier.payment_terms,
         supplier.tin,
         supplier.bank_details,
         supplier.credit_limit,
         supplier.delivery_lead_time,
         supplier.terms,
         supplier.notes,
         supplier.created_at,
         supplier.updated_at
  from public.tafi_ap_supplier_masterlist as supplier
  order by lower(btrim(supplier.supplier_name)), supplier.created_at;
end;
$$;

create or replace function public.accountant_create_ap_supplier(
  p_session_token uuid,
  p_supplier_name text,
  p_contact_person text,
  p_contact_no text,
  p_address text,
  p_product_category text,
  p_payment_terms text,
  p_tin text,
  p_bank_details text,
  p_credit_limit numeric,
  p_delivery_lead_time text,
  p_terms text,
  p_notes text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_supplier_id uuid;
begin
  if not exists (
    select 1
    from public.accountant_session as accountant_session
    where accountant_session.session_token = p_session_token
      and accountant_session.expires_at > now()
  ) then
    raise exception 'Accountant session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(btrim(p_supplier_name), '') is null then
    raise exception 'Supplier name is required';
  end if;
  if exists (
    select 1
    from public.tafi_ap_supplier_masterlist as supplier
    where lower(btrim(supplier.supplier_name)) = lower(btrim(p_supplier_name))
  ) then
    raise exception 'A supplier with this name already exists' using errcode = '23505';
  end if;

  insert into public.tafi_ap_supplier_masterlist (
    supplier_name,
    contact_person,
    contact_no,
    address,
    product_category,
    payment_terms,
    tin,
    bank_details,
    credit_limit,
    delivery_lead_time,
    terms,
    notes
  )
  values (
    btrim(p_supplier_name),
    nullif(btrim(p_contact_person), ''),
    nullif(btrim(p_contact_no), ''),
    nullif(btrim(p_address), ''),
    nullif(btrim(p_product_category), ''),
    nullif(btrim(p_payment_terms), ''),
    nullif(btrim(p_tin), ''),
    nullif(btrim(p_bank_details), ''),
    p_credit_limit,
    nullif(btrim(p_delivery_lead_time), ''),
    nullif(btrim(p_terms), ''),
    nullif(btrim(p_notes), '')
  )
  returning supplier_id into saved_supplier_id;

  return saved_supplier_id;
end;
$$;

create or replace function public.tafi_admin_list_ap_supplier_masterlist(
  p_session_token uuid
)
returns table (
  supplier_id uuid,
  supplier_name text,
  contact_person text,
  contact_no text,
  address text,
  product_category text,
  payment_terms text,
  tin text,
  bank_details text,
  credit_limit numeric,
  delivery_lead_time text,
  terms text,
  notes text,
  created_at timestamptz,
  updated_at timestamptz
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
  select supplier.supplier_id,
         supplier.supplier_name,
         supplier.contact_person,
         supplier.contact_no,
         supplier.address,
         supplier.product_category,
         supplier.payment_terms,
         supplier.tin,
         supplier.bank_details,
         supplier.credit_limit,
         supplier.delivery_lead_time,
         supplier.terms,
         supplier.notes,
         supplier.created_at,
         supplier.updated_at
  from public.tafi_ap_supplier_masterlist as supplier
  order by lower(btrim(supplier.supplier_name)), supplier.created_at;
end;
$$;

create or replace function public.tafi_admin_create_ap_supplier(
  p_session_token uuid,
  p_supplier_name text,
  p_contact_person text,
  p_contact_no text,
  p_address text,
  p_product_category text,
  p_payment_terms text,
  p_tin text,
  p_bank_details text,
  p_credit_limit numeric,
  p_delivery_lead_time text,
  p_terms text,
  p_notes text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_supplier_id uuid;
begin
  if not exists (
    select 1
    from public.tafi_admin_session as admin_session
    where admin_session.session_token = p_session_token
      and admin_session.expires_at > now()
  ) then
    raise exception 'TAFI Admin session is invalid or expired' using errcode = '28000';
  end if;

  if nullif(btrim(p_supplier_name), '') is null then
    raise exception 'Supplier name is required';
  end if;
  if exists (
    select 1
    from public.tafi_ap_supplier_masterlist as supplier
    where lower(btrim(supplier.supplier_name)) = lower(btrim(p_supplier_name))
  ) then
    raise exception 'A supplier with this name already exists' using errcode = '23505';
  end if;

  insert into public.tafi_ap_supplier_masterlist (
    supplier_name,
    contact_person,
    contact_no,
    address,
    product_category,
    payment_terms,
    tin,
    bank_details,
    credit_limit,
    delivery_lead_time,
    terms,
    notes
  )
  values (
    btrim(p_supplier_name),
    nullif(btrim(p_contact_person), ''),
    nullif(btrim(p_contact_no), ''),
    nullif(btrim(p_address), ''),
    nullif(btrim(p_product_category), ''),
    nullif(btrim(p_payment_terms), ''),
    nullif(btrim(p_tin), ''),
    nullif(btrim(p_bank_details), ''),
    p_credit_limit,
    nullif(btrim(p_delivery_lead_time), ''),
    nullif(btrim(p_terms), ''),
    nullif(btrim(p_notes), '')
  )
  returning supplier_id into saved_supplier_id;

  return saved_supplier_id;
end;
$$;

create or replace function public.accountant_update_ap_supplier(
  p_session_token uuid,
  p_supplier_id uuid,
  p_supplier_name text,
  p_contact_person text,
  p_contact_no text,
  p_address text,
  p_product_category text,
  p_payment_terms text,
  p_tin text,
  p_bank_details text,
  p_credit_limit numeric,
  p_delivery_lead_time text,
  p_terms text,
  p_notes text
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

  if p_supplier_id is null then
    raise exception 'A supplier is required';
  end if;
  if nullif(btrim(p_supplier_name), '') is null then
    raise exception 'Supplier name is required';
  end if;
  if exists (
    select 1
    from public.tafi_ap_supplier_masterlist as supplier
    where supplier.supplier_id <> p_supplier_id
      and lower(btrim(supplier.supplier_name)) = lower(btrim(p_supplier_name))
  ) then
    raise exception 'A supplier with this name already exists' using errcode = '23505';
  end if;

  update public.tafi_ap_supplier_masterlist as supplier
  set supplier_name = btrim(p_supplier_name),
      contact_person = nullif(btrim(p_contact_person), ''),
      contact_no = nullif(btrim(p_contact_no), ''),
      address = nullif(btrim(p_address), ''),
      product_category = nullif(btrim(p_product_category), ''),
      payment_terms = nullif(btrim(p_payment_terms), ''),
      tin = nullif(btrim(p_tin), ''),
      bank_details = nullif(btrim(p_bank_details), ''),
      credit_limit = p_credit_limit,
      delivery_lead_time = nullif(btrim(p_delivery_lead_time), ''),
      terms = nullif(btrim(p_terms), ''),
      notes = nullif(btrim(p_notes), ''),
      updated_at = now()
  where supplier.supplier_id = p_supplier_id;

  if not found then
    raise exception 'Supplier not found';
  end if;

  return true;
end;
$$;

create or replace function public.accountant_delete_ap_supplier(
  p_session_token uuid,
  p_supplier_id uuid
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

  if p_supplier_id is null then
    raise exception 'A supplier is required';
  end if;
  if exists (
    select 1
    from public.tafi_ap_subsidiary_ledger as ledger
    join public.tafi_ap_supplier_masterlist as supplier
      on lower(btrim(ledger.payee_supplier_name)) = lower(btrim(supplier.supplier_name))
    where supplier.supplier_id = p_supplier_id
  ) then
    raise exception 'This supplier is used by AP entries and cannot be deleted';
  end if;

  delete from public.tafi_ap_supplier_masterlist as supplier
  where supplier.supplier_id = p_supplier_id;

  if not found then
    raise exception 'Supplier not found';
  end if;

  return true;
end;
$$;

create or replace function public.tafi_admin_update_ap_supplier(
  p_session_token uuid,
  p_supplier_id uuid,
  p_supplier_name text,
  p_contact_person text,
  p_contact_no text,
  p_address text,
  p_product_category text,
  p_payment_terms text,
  p_tin text,
  p_bank_details text,
  p_credit_limit numeric,
  p_delivery_lead_time text,
  p_terms text,
  p_notes text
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

  if p_supplier_id is null then
    raise exception 'A supplier is required';
  end if;
  if nullif(btrim(p_supplier_name), '') is null then
    raise exception 'Supplier name is required';
  end if;
  if exists (
    select 1
    from public.tafi_ap_supplier_masterlist as supplier
    where supplier.supplier_id <> p_supplier_id
      and lower(btrim(supplier.supplier_name)) = lower(btrim(p_supplier_name))
  ) then
    raise exception 'A supplier with this name already exists' using errcode = '23505';
  end if;

  update public.tafi_ap_supplier_masterlist as supplier
  set supplier_name = btrim(p_supplier_name),
      contact_person = nullif(btrim(p_contact_person), ''),
      contact_no = nullif(btrim(p_contact_no), ''),
      address = nullif(btrim(p_address), ''),
      product_category = nullif(btrim(p_product_category), ''),
      payment_terms = nullif(btrim(p_payment_terms), ''),
      tin = nullif(btrim(p_tin), ''),
      bank_details = nullif(btrim(p_bank_details), ''),
      credit_limit = p_credit_limit,
      delivery_lead_time = nullif(btrim(p_delivery_lead_time), ''),
      terms = nullif(btrim(p_terms), ''),
      notes = nullif(btrim(p_notes), ''),
      updated_at = now()
  where supplier.supplier_id = p_supplier_id;

  if not found then
    raise exception 'Supplier not found';
  end if;

  return true;
end;
$$;

create or replace function public.tafi_admin_delete_ap_supplier(
  p_session_token uuid,
  p_supplier_id uuid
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

  if p_supplier_id is null then
    raise exception 'A supplier is required';
  end if;
  if exists (
    select 1
    from public.tafi_ap_subsidiary_ledger as ledger
    join public.tafi_ap_supplier_masterlist as supplier
      on lower(btrim(ledger.payee_supplier_name)) = lower(btrim(supplier.supplier_name))
    where supplier.supplier_id = p_supplier_id
  ) then
    raise exception 'This supplier is used by AP entries and cannot be deleted';
  end if;

  delete from public.tafi_ap_supplier_masterlist as supplier
  where supplier.supplier_id = p_supplier_id;

  if not found then
    raise exception 'Supplier not found';
  end if;

  return true;
end;
$$;

revoke all on function public.accountant_list_ap_supplier_masterlist(uuid) from public;
revoke all on function public.accountant_create_ap_supplier(
  uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) from public;
revoke all on function public.accountant_update_ap_supplier(
  uuid, uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) from public;
revoke all on function public.accountant_delete_ap_supplier(uuid, uuid) from public;
revoke all on function public.tafi_admin_list_ap_supplier_masterlist(uuid) from public;
revoke all on function public.tafi_admin_create_ap_supplier(
  uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) from public;
revoke all on function public.tafi_admin_update_ap_supplier(
  uuid, uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) from public;
revoke all on function public.tafi_admin_delete_ap_supplier(uuid, uuid) from public;

grant execute on function public.accountant_list_ap_supplier_masterlist(uuid) to anon, authenticated;
grant execute on function public.accountant_create_ap_supplier(
  uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) to anon, authenticated;
grant execute on function public.accountant_update_ap_supplier(
  uuid, uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) to anon, authenticated;
grant execute on function public.accountant_delete_ap_supplier(uuid, uuid) to anon, authenticated;
grant execute on function public.tafi_admin_list_ap_supplier_masterlist(uuid) to anon, authenticated;
grant execute on function public.tafi_admin_create_ap_supplier(
  uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) to anon, authenticated;
grant execute on function public.tafi_admin_update_ap_supplier(
  uuid, uuid, text, text, text, text, text, text, text, text, numeric, text, text, text
) to anon, authenticated;
grant execute on function public.tafi_admin_delete_ap_supplier(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';
