-- One-time cleanup for all branches' current Ref Inventory.
-- This does not delete Main Inventory records or Ref stock history.
begin;

delete from public.branch_inventory_ref;

commit;
