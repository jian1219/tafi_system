-- Run after branch_management.sql and branch_inventory.sql.
begin;

create table if not exists public.branch_sales_ingredients (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  branch_inventory_id uuid not null references public.branch_inventory(id) on delete cascade,
  quantity numeric(18, 6) not null check (quantity > 0),
  unit text not null check (nullif(btrim(unit), '') is not null),
  created_at timestamptz not null default now(),
  unique (branch_id, branch_inventory_id),
  unique (id, branch_id)
);

create table if not exists public.branch_sales_recipes (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  name text not null check (nullif(btrim(name), '') is not null),
  value numeric(18, 6) not null check (value > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, branch_id)
);

create unique index if not exists branch_sales_recipes_branch_name_uidx
  on public.branch_sales_recipes (branch_id, lower(name));

create table if not exists public.branch_sales_recipe_ingredients (
  branch_id uuid not null references public.branch(id) on delete cascade,
  recipe_id uuid not null,
  ingredient_id uuid not null,
  quantity numeric(18, 6) not null check (quantity > 0),
  primary key (recipe_id, ingredient_id),
  foreign key (recipe_id, branch_id)
    references public.branch_sales_recipes(id, branch_id) on delete cascade,
  foreign key (ingredient_id, branch_id)
    references public.branch_sales_ingredients(id, branch_id) on delete restrict
);

create table if not exists public.branch_sales_daily_dish_sales (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branch(id) on delete cascade,
  recipe_id uuid not null,
  sale_date date not null,
  sales_count integer not null check (sales_count > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (branch_id, recipe_id, sale_date),
  foreign key (recipe_id, branch_id)
    references public.branch_sales_recipes(id, branch_id) on delete restrict
);

create index if not exists branch_sales_ingredients_branch_idx
  on public.branch_sales_ingredients (branch_id);

create index if not exists branch_sales_recipes_branch_idx
  on public.branch_sales_recipes (branch_id, name);

create index if not exists branch_sales_daily_dish_sales_date_idx
  on public.branch_sales_daily_dish_sales (branch_id, sale_date desc);

update public.branch_sales_ingredients
set unit = 'g'
where unit is distinct from 'g';

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.branch_sales_ingredients'::regclass
      and conname = 'branch_sales_ingredients_grams_check'
  ) then
    alter table public.branch_sales_ingredients
      add constraint branch_sales_ingredients_grams_check
      check (unit = 'g');
  end if;
end;
$$;

alter table public.branch_sales_ingredients enable row level security;
alter table public.branch_sales_recipes enable row level security;
alter table public.branch_sales_recipe_ingredients enable row level security;
alter table public.branch_sales_daily_dish_sales enable row level security;

revoke all on table public.branch_sales_ingredients from public, anon, authenticated;
revoke all on table public.branch_sales_recipes from public, anon, authenticated;
revoke all on table public.branch_sales_recipe_ingredients from public, anon, authenticated;
revoke all on table public.branch_sales_daily_dish_sales from public, anon, authenticated;

create or replace function public.branch_admin_list_sales_ingredients(
  p_session_token uuid
)
returns table (
  ingredient_id uuid,
  branch_inventory_id uuid,
  stock_no text,
  item_description text,
  unit_of_measure text,
  quantity numeric,
  unit text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select ingredient.id,
         branch_stock.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         coalesce(stock.unit_of_measure, branch_stock.local_unit_of_measure),
         ingredient.quantity,
         ingredient.unit,
         ingredient.created_at
  from public.branch_sales_ingredients as ingredient
  join public.branch_inventory as branch_stock
    on branch_stock.id = ingredient.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where ingredient.branch_id = v_branch_id
  order by coalesce(stock.item_description, branch_stock.local_item_description);
end;
$$;

create or replace function public.branch_admin_create_sales_ingredient(
  p_session_token uuid,
  p_branch_inventory_id uuid,
  p_quantity numeric,
  p_unit text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_ingredient_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Ingredient quantity must be greater than zero';
  end if;
  if p_unit is null or lower(btrim(p_unit)) not in ('g', 'gram', 'grams') then
    raise exception 'Ingredient amounts must be entered in grams';
  end if;
  if not exists (
    select 1
    from public.branch_inventory as branch_stock
    where branch_stock.id = p_branch_inventory_id
      and branch_stock.branch_id = v_branch_id
  ) then
    raise exception 'Select an item from this branch inventory';
  end if;

  insert into public.branch_sales_ingredients (
    branch_id, branch_inventory_id, quantity, unit
  )
  values (
    v_branch_id, p_branch_inventory_id, p_quantity, 'g'
  )
  returning id into v_ingredient_id;

  return v_ingredient_id;
end;
$$;

create or replace function public.branch_admin_update_sales_ingredient(
  p_session_token uuid,
  p_ingredient_id uuid,
  p_branch_inventory_id uuid,
  p_quantity numeric,
  p_unit text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_quantity is null or p_quantity <= 0 then
    raise exception 'Ingredient quantity must be greater than zero';
  end if;
  if p_unit is null or lower(btrim(p_unit)) not in ('g', 'gram', 'grams') then
    raise exception 'Ingredient amounts must be entered in grams';
  end if;
  if not exists (
    select 1
    from public.branch_inventory as branch_stock
    where branch_stock.id = p_branch_inventory_id
      and branch_stock.branch_id = v_branch_id
  ) then
    raise exception 'Select an item from this branch inventory';
  end if;

  update public.branch_sales_ingredients
  set branch_inventory_id = p_branch_inventory_id,
      quantity = p_quantity,
      unit = 'g'
  where id = p_ingredient_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Ingredient was not found for this branch';
  end if;

  return p_ingredient_id;
end;
$$;

create or replace function public.branch_admin_delete_sales_ingredient(
  p_session_token uuid,
  p_ingredient_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if exists (
    select 1
    from public.branch_sales_recipe_ingredients as recipe_ingredient
    where recipe_ingredient.ingredient_id = p_ingredient_id
      and recipe_ingredient.branch_id = v_branch_id
  ) then
    raise exception 'Remove this ingredient from its recipes before deleting it';
  end if;

  delete from public.branch_sales_ingredients
  where id = p_ingredient_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Ingredient was not found for this branch';
  end if;
end;
$$;

create or replace function public.branch_admin_list_sales_recipes(
  p_session_token uuid
)
returns table (
  recipe_id uuid,
  name text,
  value numeric,
  ingredients jsonb,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  return query
  select recipe.id,
         recipe.name,
         recipe.value,
         coalesce(
           jsonb_agg(
             jsonb_build_object(
               'ingredient_id', ingredient.id,
               'branch_inventory_id', branch_stock.id,
               'stock_no', coalesce(stock.stock_no, branch_stock.local_stock_no),
               'item_description', coalesce(stock.item_description, branch_stock.local_item_description),
               'quantity', recipe_ingredient.quantity,
               'unit', ingredient.unit
             )
             order by coalesce(stock.item_description, branch_stock.local_item_description)
           ) filter (where ingredient.id is not null),
           '[]'::jsonb
         ),
         recipe.created_at,
         recipe.updated_at
  from public.branch_sales_recipes as recipe
  left join public.branch_sales_recipe_ingredients as recipe_ingredient
    on recipe_ingredient.recipe_id = recipe.id
   and recipe_ingredient.branch_id = recipe.branch_id
  left join public.branch_sales_ingredients as ingredient
    on ingredient.id = recipe_ingredient.ingredient_id
   and ingredient.branch_id = recipe.branch_id
  left join public.branch_inventory as branch_stock
    on branch_stock.id = ingredient.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  where recipe.branch_id = v_branch_id
  group by recipe.id, recipe.name, recipe.value, recipe.created_at, recipe.updated_at
  order by recipe.name;
end;
$$;

create or replace function public.branch_admin_save_sales_recipe(
  p_session_token uuid,
  p_recipe_id uuid,
  p_name text,
  p_value numeric,
  p_ingredients jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_recipe_id uuid;
  v_ingredient_count integer;
  v_distinct_ingredient_count integer;
  v_owned_ingredient_count integer;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if nullif(btrim(p_name), '') is null then
    raise exception 'Recipe name is required';
  end if;
  if p_value is null or p_value <= 0 then
    raise exception 'Recipe value must be greater than zero';
  end if;
  if p_ingredients is null
    or jsonb_typeof(p_ingredients) is distinct from 'array' then
    raise exception 'Select at least one ingredient for this recipe';
  end if;
  if jsonb_array_length(p_ingredients) = 0 then
    raise exception 'Select at least one ingredient for this recipe';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric)
    where selected.ingredient_id is null
      or selected.quantity is null
      or selected.quantity <= 0
  ) then
    raise exception 'Each recipe ingredient must have a valid quantity greater than zero';
  end if;

  select count(*), count(distinct selected.ingredient_id)
  into v_ingredient_count, v_distinct_ingredient_count
  from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric);

  if v_ingredient_count <> v_distinct_ingredient_count then
    raise exception 'An ingredient can only be added once to each recipe';
  end if;

  select count(*)
  into v_owned_ingredient_count
  from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric)
  join public.branch_sales_ingredients as ingredient
    on ingredient.id = selected.ingredient_id
   and ingredient.branch_id = v_branch_id;

  if v_owned_ingredient_count <> v_ingredient_count then
    raise exception 'One or more selected ingredients do not belong to this branch';
  end if;

  if p_recipe_id is null then
    insert into public.branch_sales_recipes (branch_id, name, value)
    values (v_branch_id, btrim(p_name), p_value)
    returning id into v_recipe_id;
  else
    update public.branch_sales_recipes
    set name = btrim(p_name),
        value = p_value,
        updated_at = now()
    where id = p_recipe_id
      and branch_id = v_branch_id
    returning id into v_recipe_id;

    if not found then
      raise exception 'Recipe was not found for this branch';
    end if;

    delete from public.branch_sales_recipe_ingredients
    where recipe_id = v_recipe_id
      and branch_id = v_branch_id;
  end if;

  insert into public.branch_sales_recipe_ingredients (
    branch_id, recipe_id, ingredient_id, quantity
  )
  select v_branch_id, v_recipe_id, selected.ingredient_id, selected.quantity
  from jsonb_to_recordset(p_ingredients) as selected(ingredient_id uuid, quantity numeric);

  return v_recipe_id;
end;
$$;

create or replace function public.branch_admin_delete_sales_recipe(
  p_session_token uuid,
  p_recipe_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if exists (
    select 1
    from public.branch_sales_daily_dish_sales as daily_sale
    where daily_sale.recipe_id = p_recipe_id
      and daily_sale.branch_id = v_branch_id
  ) then
    raise exception 'Delete this recipe''s daily sales records before deleting the recipe';
  end if;

  delete from public.branch_sales_recipes
  where id = p_recipe_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Recipe was not found for this branch';
  end if;
end;
$$;

create or replace function public.branch_admin_list_daily_dish_sales(
  p_session_token uuid,
  p_sale_date date
)
returns table (
  sale_id uuid,
  recipe_id uuid,
  recipe_name text,
  sales_count integer,
  updated_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_sale_date is null then
    raise exception 'Sales date is required';
  end if;

  return query
  select daily_sale.id,
         recipe.id,
         recipe.name,
         daily_sale.sales_count,
         daily_sale.updated_at
  from public.branch_sales_daily_dish_sales as daily_sale
  join public.branch_sales_recipes as recipe
    on recipe.id = daily_sale.recipe_id
   and recipe.branch_id = daily_sale.branch_id
  where daily_sale.branch_id = v_branch_id
    and daily_sale.sale_date = p_sale_date
  order by recipe.name;
end;
$$;

create or replace function public.branch_admin_list_daily_ingredient_usage(
  p_session_token uuid,
  p_sale_date date
)
returns table (
  ingredient_id uuid,
  stock_no text,
  item_description text,
  stock_quantity_grams numeric,
  used_quantity_grams numeric
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_sale_date is null then
    raise exception 'Sales date is required';
  end if;

  return query
  select ingredient.id,
         coalesce(stock.stock_no, branch_stock.local_stock_no),
         coalesce(stock.item_description, branch_stock.local_item_description),
         ingredient.quantity,
         coalesce(sum(recipe_ingredient.quantity * daily_sale.sales_count), 0::numeric)
  from public.branch_sales_ingredients as ingredient
  join public.branch_inventory as branch_stock
    on branch_stock.id = ingredient.branch_inventory_id
  left join public.tafi_stock_inventory as stock
    on stock.id = branch_stock.stock_inventory_id
  left join public.branch_sales_recipe_ingredients as recipe_ingredient
    on recipe_ingredient.ingredient_id = ingredient.id
   and recipe_ingredient.branch_id = ingredient.branch_id
  left join public.branch_sales_daily_dish_sales as daily_sale
    on daily_sale.recipe_id = recipe_ingredient.recipe_id
   and daily_sale.branch_id = recipe_ingredient.branch_id
   and daily_sale.sale_date = p_sale_date
  where ingredient.branch_id = v_branch_id
  group by ingredient.id,
           stock.stock_no,
           branch_stock.local_stock_no,
           stock.item_description,
           branch_stock.local_item_description,
           ingredient.quantity
  order by coalesce(stock.item_description, branch_stock.local_item_description);
end;
$$;

create or replace function public.branch_admin_save_daily_dish_sales(
  p_session_token uuid,
  p_sale_date date,
  p_recipe_id uuid,
  p_sales_count integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
  v_sale_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;
  if p_sale_date is null then
    raise exception 'Sales date is required';
  end if;
  if p_sales_count is null or p_sales_count < 1 then
    raise exception 'Dish sales count must be a whole number greater than zero';
  end if;
  if not exists (
    select 1
    from public.branch_sales_recipes as recipe
    where recipe.id = p_recipe_id
      and recipe.branch_id = v_branch_id
  ) then
    raise exception 'Select a recipe belonging to this branch';
  end if;

  insert into public.branch_sales_daily_dish_sales (
    branch_id, recipe_id, sale_date, sales_count
  )
  values (
    v_branch_id, p_recipe_id, p_sale_date, p_sales_count
  )
  on conflict (branch_id, recipe_id, sale_date)
  do update set sales_count = excluded.sales_count,
                updated_at = now()
  returning id into v_sale_id;

  return v_sale_id;
end;
$$;

create or replace function public.branch_admin_delete_daily_dish_sales(
  p_session_token uuid,
  p_sale_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_branch_id uuid;
begin
  select admin.branch_id
  into v_branch_id
  from public.branch_admin_session as admin_session
  join public.branch_admin as admin
    on admin.id = admin_session.branch_admin_id
  where admin_session.session_token = p_session_token
    and admin_session.expires_at > now();

  if not found then
    raise exception 'Branch Admin session is invalid or expired' using errcode = '28000';
  end if;

  delete from public.branch_sales_daily_dish_sales
  where id = p_sale_id
    and branch_id = v_branch_id;

  if not found then
    raise exception 'Daily dish sales record was not found for this branch';
  end if;
end;
$$;

revoke all on function public.branch_admin_list_sales_ingredients(uuid) from public;
revoke all on function public.branch_admin_create_sales_ingredient(uuid, uuid, numeric, text) from public;
revoke all on function public.branch_admin_update_sales_ingredient(uuid, uuid, uuid, numeric, text) from public;
revoke all on function public.branch_admin_delete_sales_ingredient(uuid, uuid) from public;
revoke all on function public.branch_admin_list_sales_recipes(uuid) from public;
revoke all on function public.branch_admin_save_sales_recipe(uuid, uuid, text, numeric, jsonb) from public;
revoke all on function public.branch_admin_delete_sales_recipe(uuid, uuid) from public;
revoke all on function public.branch_admin_list_daily_dish_sales(uuid, date) from public;
revoke all on function public.branch_admin_list_daily_ingredient_usage(uuid, date) from public;
revoke all on function public.branch_admin_save_daily_dish_sales(uuid, date, uuid, integer) from public;
revoke all on function public.branch_admin_delete_daily_dish_sales(uuid, uuid) from public;

grant execute on function public.branch_admin_list_sales_ingredients(uuid) to anon, authenticated;
grant execute on function public.branch_admin_create_sales_ingredient(uuid, uuid, numeric, text) to anon, authenticated;
grant execute on function public.branch_admin_update_sales_ingredient(uuid, uuid, uuid, numeric, text) to anon, authenticated;
grant execute on function public.branch_admin_delete_sales_ingredient(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_sales_recipes(uuid) to anon, authenticated;
grant execute on function public.branch_admin_save_sales_recipe(uuid, uuid, text, numeric, jsonb) to anon, authenticated;
grant execute on function public.branch_admin_delete_sales_recipe(uuid, uuid) to anon, authenticated;
grant execute on function public.branch_admin_list_daily_dish_sales(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_list_daily_ingredient_usage(uuid, date) to anon, authenticated;
grant execute on function public.branch_admin_save_daily_dish_sales(uuid, date, uuid, integer) to anon, authenticated;
grant execute on function public.branch_admin_delete_daily_dish_sales(uuid, uuid) to anon, authenticated;

commit;
