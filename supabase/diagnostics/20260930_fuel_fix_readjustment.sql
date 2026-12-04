/*
  Fix the 2026-09-28 "Readjustment" (1,560.94 L at P0) that was encoded as a
  fuel PURCHASE, and re-value the current inventory.

  1. The Readjustment stays in the Inventory Ledger (liters unchanged) but is
     re-labelled as an ADJUSTMENT (physical count), not a purchase.
  2. Its fuel_purchases row and its P0.00 Diesel expense are deleted
     (backed up first in schema fuel_backup).
  3. The current inventory value is re-valued to liters x revalue_unit_cost,
     with a value-only ADJUSTMENT in the ledger so the ledger still adds up.
     Liters do not change.

  revalue_unit_cost = weighted average of everything that came in since Sep 28
  if the readjusted liters are valued like the opening balance (P102.50/L):
  - After Step 3 (Hauler Offset deleted, opening = 279.06 L):
      (279.06 + 1,560.94) L x P102.50 + 1,000 L x P94.90 = P283,500 / 2,840 L = 99.8239
  - Without Step 3 (opening = 1,039.06 L):
      (1,039.06 + 1,560.94) L x P102.50 + 1,000 L x P94.90 = P361,400 / 3,600 L = 100.3889
  Change it if the client wants another price. If Step 3 was run first, use 99.8239.

  All-or-nothing. Run the whole file once in the Supabase SQL editor.
*/
DO $$
DECLARE
  readjust_purchase_id constant uuid := (
    SELECT id FROM public.fuel_purchases
    WHERE purchase_date = DATE '2026-09-28' AND supplier = 'Readjustment' AND unit_cost = 0
  );
  revalue_unit_cost constant numeric := 100.3889;
  st public.fuel_inventory_state%ROWTYPE;
  target_value numeric;
  value_change numeric;
BEGIN
  IF readjust_purchase_id IS NULL THEN
    RAISE EXCEPTION 'Readjustment purchase not found (or found more than once). Nothing was changed.';
  END IF;

  -- Backups
  CREATE SCHEMA IF NOT EXISTS fuel_backup;
  EXECUTE 'CREATE TABLE fuel_backup.readjust_purchase_20260930 AS SELECT * FROM public.fuel_purchases WHERE id = $1' USING readjust_purchase_id;
  EXECUTE 'CREATE TABLE fuel_backup.readjust_expense_20260930 AS SELECT * FROM public.expenses WHERE source_table = ''fuel_purchases'' AND source_id = $1' USING readjust_purchase_id;
  EXECUTE 'CREATE TABLE fuel_backup.readjust_ledger_20260930 AS SELECT * FROM public.fuel_inventory_ledger WHERE source_table = ''fuel_purchases'' AND source_id = $1' USING readjust_purchase_id;
  EXECUTE 'CREATE TABLE fuel_backup.readjust_state_20260930 AS SELECT * FROM public.fuel_inventory_state';

  -- 1. Re-label the ledger movement as a physical-count adjustment
  UPDATE public.fuel_inventory_ledger
  SET movement_type = 'ADJUSTMENT',
      source_table = 'fuel_inventory_adjustments',
      source_id = NULL,
      reference_no = 'READJUSTMENT',
      description = 'Physical count readjustment (was encoded as a purchase)'
  WHERE source_table = 'fuel_purchases' AND source_id = readjust_purchase_id;

  -- 2. Remove the purchase row and its P0 expense
  DELETE FROM public.expenses
  WHERE source_table = 'fuel_purchases' AND source_id = readjust_purchase_id AND amount = 0;
  DELETE FROM public.fuel_purchases WHERE id = readjust_purchase_id;

  -- 3. Re-value current inventory (liters unchanged)
  FOR st IN SELECT * FROM public.fuel_inventory_state WHERE current_liters > 0 LOOP
    target_value := round(st.current_liters * revalue_unit_cost, 2);
    value_change := target_value - st.inventory_value;
    IF value_change <> 0 THEN
      UPDATE public.fuel_inventory_state
      SET inventory_value = target_value,
          weighted_average_cost = round(target_value / current_liters, 4)
      WHERE branch_id = st.branch_id;

      INSERT INTO public.fuel_inventory_ledger (
        branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
        liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after, inventory_value_after
      ) VALUES (
        st.branch_id, (now() AT TIME ZONE 'Asia/Manila')::date, 'ADJUSTMENT', 'fuel_inventory_adjustments', NULL,
        'REVALUE', 'Inventory re-valued to P' || revalue_unit_cost || '/L (value only, no liters change)',
        0, revalue_unit_cost, value_change, st.current_liters, round(target_value / st.current_liters, 4), target_value
      );
    END IF;
  END LOOP;

  -- Safety check
  IF EXISTS (
    SELECT 1 FROM public.fuel_inventory_state s
    LEFT JOIN (SELECT branch_id, sum(liters_delta) l, sum(value_delta) v FROM public.fuel_inventory_ledger GROUP BY branch_id) t
      ON t.branch_id = s.branch_id
    WHERE abs(s.current_liters - coalesce(t.l, 0)) > 0.000001 OR abs(s.inventory_value - coalesce(t.v, 0)) > 0.01
  ) THEN
    RAISE EXCEPTION 'Ledger does not match inventory after the fix. Nothing was changed.';
  END IF;
END $$;

SELECT b.name AS branch, s.current_liters, s.inventory_value, s.weighted_average_cost,
       (SELECT sum(liters_delta) FROM public.fuel_inventory_ledger l WHERE l.branch_id = s.branch_id) AS ledger_liters,
       (SELECT sum(value_delta) FROM public.fuel_inventory_ledger l WHERE l.branch_id = s.branch_id) AS ledger_value,
       (SELECT count(*) FROM public.fuel_purchases p WHERE p.supplier = 'Readjustment') AS readjust_purchases_left
FROM public.fuel_inventory_state s JOIN public.fuel_branches b ON b.id = s.branch_id;
