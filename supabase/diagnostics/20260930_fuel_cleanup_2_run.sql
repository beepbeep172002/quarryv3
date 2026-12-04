/*
  STEP 2: Fresh start for Fuel Management.

  - Deletes all fuel purchases and fuel issuances dated BEFORE 2026-09-28,
    together with their inventory-ledger movements (and any reversals of them).
  - Keeps the CURRENT INVENTORY exactly as it is now (liters, value, average cost).
    One "Opening balance" movement dated 2026-09-28 is added per branch so the
    Inventory Ledger still adds up to the current inventory.
  - Diesel expenses that were posted from the deleted purchases are KEPT in
    Expenses (they are real costs); they are only unlinked from Fuel Management.
  - Makes a backup copy of everything it deletes in schema "fuel_backup"
    (not exposed to the app/API) so it can be restored if needed.
  - All-or-nothing: if any check fails, nothing is changed.

  Settings (edit the constants at the top of the DO block):
  - keep_hauler_offset: true keeps "Hauler Offset" issuances so hauler
    statements/balances are not affected.
  - delete_expense_ids: expenses posted from the deleted purchases that are
    WRONG and must be deleted instead of kept (backed up first). Only expenses
    linked to a deleted purchase can be deleted here.
  - opening_unit_cost: NULL keeps the current inventory value; a number
    (e.g. 102.50) re-values the carried-over liters at that price per liter.

  Run the whole file once in the Supabase SQL editor.
*/
DO $$
DECLARE
  cutoff constant date := DATE '2026-09-28';
  keep_hauler_offset constant boolean := true;
  -- "javi test" 2026-09-22: 1,000 L x P92,700 = P92,700,000 (typo, not a real expense)
  delete_expense_ids constant uuid[] := ARRAY['b45aa3f2-66e4-4be2-a4e9-a40a2dc89b24']::uuid[];
  opening_unit_cost constant numeric := 102.50;
  guard_exists boolean;
  branch_row record;
  remaining_liters numeric;
  remaining_value numeric;
  opening_liters numeric;
  opening_value numeric;
  added integer;
BEGIN
  -- 1. What to delete ---------------------------------------------------------
  CREATE TEMP TABLE cleanup_purchases ON COMMIT DROP AS
    SELECT id FROM public.fuel_purchases WHERE purchase_date < cutoff;

  CREATE TEMP TABLE cleanup_issuances ON COMMIT DROP AS
    SELECT id FROM public.fuel_issuances
    WHERE issuance_date < cutoff
      AND NOT (keep_hauler_offset AND category = 'Hauler Offset');

  CREATE TEMP TABLE cleanup_ledger ON COMMIT DROP AS
    SELECT l.id FROM public.fuel_inventory_ledger l
    WHERE (l.source_table = 'fuel_purchases' AND l.source_id IN (SELECT id FROM cleanup_purchases))
       OR (l.source_table = 'fuel_issuances' AND l.source_id IN (SELECT id FROM cleanup_issuances))
       OR (l.movement_date < cutoff AND l.movement_type IN ('OPENING_BALANCE', 'ADJUSTMENT'));

  -- Reversals of deleted movements go too (whatever their date).
  LOOP
    INSERT INTO cleanup_ledger
      SELECT r.id FROM public.fuel_inventory_ledger r
      WHERE r.reversal_of_ledger_id IN (SELECT id FROM cleanup_ledger)
        AND r.id NOT IN (SELECT id FROM cleanup_ledger);
    GET DIAGNOSTICS added = ROW_COUNT;
    EXIT WHEN added = 0;
  END LOOP;

  -- 2. Backups ------------------------------------------------------------------
  CREATE SCHEMA IF NOT EXISTS fuel_backup;
  REVOKE ALL ON SCHEMA fuel_backup FROM anon, authenticated;
  EXECUTE 'CREATE TABLE fuel_backup.purchases_20260930 AS SELECT * FROM public.fuel_purchases WHERE id IN (SELECT id FROM cleanup_purchases)';
  EXECUTE 'CREATE TABLE fuel_backup.issuances_20260930 AS SELECT * FROM public.fuel_issuances WHERE id IN (SELECT id FROM cleanup_issuances)';
  EXECUTE 'CREATE TABLE fuel_backup.ledger_20260930 AS SELECT * FROM public.fuel_inventory_ledger WHERE id IN (SELECT id FROM cleanup_ledger)';
  EXECUTE 'CREATE TABLE fuel_backup.expense_links_20260930 AS SELECT id, source_table, source_id FROM public.expenses WHERE source_table = ''fuel_purchases'' AND source_id IN (SELECT id FROM cleanup_purchases)';
  EXECUTE 'CREATE TABLE fuel_backup.state_20260930 AS SELECT * FROM public.fuel_inventory_state';
  EXECUTE 'CREATE TABLE fuel_backup.expenses_deleted_20260930 AS SELECT * FROM public.expenses WHERE id = ANY ($1) AND source_table = ''fuel_purchases'' AND source_id IN (SELECT id FROM cleanup_purchases)'
    USING delete_expense_ids;

  -- 3. Delete the wrong expenses listed above, keep and unlink the rest --------
  DELETE FROM public.expenses
  WHERE id = ANY (delete_expense_ids)
    AND source_table = 'fuel_purchases'
    AND source_id IN (SELECT id FROM cleanup_purchases);
  SELECT EXISTS (
    SELECT 1 FROM pg_trigger WHERE tgname = 'guard_fuel_linked_expense_update' AND tgrelid = 'public.expenses'::regclass
  ) INTO guard_exists;
  IF guard_exists THEN
    ALTER TABLE public.expenses DISABLE TRIGGER guard_fuel_linked_expense_update;
  END IF;
  UPDATE public.expenses
  SET source_table = NULL, source_id = NULL
  WHERE source_table = 'fuel_purchases' AND source_id IN (SELECT id FROM cleanup_purchases);
  IF guard_exists THEN
    ALTER TABLE public.expenses ENABLE TRIGGER guard_fuel_linked_expense_update;
  END IF;

  -- 4. Delete (reversals first because they point to the originals) -----------
  DELETE FROM public.fuel_inventory_ledger
  WHERE id IN (SELECT id FROM cleanup_ledger) AND reversal_of_ledger_id IS NOT NULL;
  DELETE FROM public.fuel_inventory_ledger WHERE id IN (SELECT id FROM cleanup_ledger);
  DELETE FROM public.fuel_purchases WHERE id IN (SELECT id FROM cleanup_purchases);
  DELETE FROM public.fuel_issuances WHERE id IN (SELECT id FROM cleanup_issuances);

  -- 5. Opening balance so the ledger adds up to the (unchanged) current inventory
  FOR branch_row IN SELECT * FROM public.fuel_inventory_state LOOP
    SELECT coalesce(sum(liters_delta), 0), coalesce(sum(value_delta), 0)
      INTO remaining_liters, remaining_value
    FROM public.fuel_inventory_ledger WHERE branch_id = branch_row.branch_id;

    opening_liters := branch_row.current_liters - remaining_liters;
    opening_value := round(branch_row.inventory_value - remaining_value, 2);

    -- Optional re-valuation of the carried-over liters at a chosen price.
    IF opening_unit_cost IS NOT NULL THEN
      opening_value := round(opening_liters * opening_unit_cost, 2);
      UPDATE public.fuel_inventory_state
      SET inventory_value = remaining_value + opening_value,
          weighted_average_cost = CASE WHEN current_liters > 0
            THEN round((remaining_value + opening_value) / current_liters, 4) ELSE 0 END
      WHERE branch_id = branch_row.branch_id;
    END IF;

    IF opening_liters < 0 OR opening_value < 0 THEN
      RAISE EXCEPTION 'Branch %: opening balance would be negative (% L, P%). Nothing was changed.',
        branch_row.branch_id, opening_liters, opening_value;
    END IF;

    IF opening_liters <> 0 OR opening_value <> 0 THEN
      INSERT INTO public.fuel_inventory_ledger (
        branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
        liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
        inventory_value_after, created_at
      ) VALUES (
        branch_row.branch_id, cutoff, 'OPENING_BALANCE', NULL, NULL, 'FRESH-START',
        'Opening balance (fresh start, records before Sep 28, 2026 cleared)',
        opening_liters,
        CASE WHEN opening_liters > 0 THEN round(opening_value / opening_liters, 4) ELSE 0 END,
        opening_value, opening_liters,
        CASE WHEN opening_liters > 0 THEN round(opening_value / opening_liters, 4) ELSE 0 END,
        opening_value,
        (cutoff::timestamp AT TIME ZONE 'Asia/Manila')
      );
    END IF;
  END LOOP;

  -- 6. Safety check: ledger must equal current inventory for every branch -------
  IF EXISTS (
    SELECT 1 FROM public.fuel_inventory_state s
    LEFT JOIN (
      SELECT branch_id, sum(liters_delta) AS l, sum(value_delta) AS v
      FROM public.fuel_inventory_ledger GROUP BY branch_id
    ) t ON t.branch_id = s.branch_id
    WHERE abs(s.current_liters - coalesce(t.l, 0)) > 0.000001
       OR abs(s.inventory_value - coalesce(t.v, 0)) > 0.01
  ) THEN
    RAISE EXCEPTION 'Ledger does not match current inventory after cleanup. Nothing was changed.';
  END IF;
END $$;

-- Result: current inventory vs ledger (should match) and what is left.
SELECT b.name AS branch,
       s.current_liters AS current_inventory_liters,
       s.inventory_value AS current_inventory_value,
       (SELECT sum(liters_delta) FROM public.fuel_inventory_ledger l WHERE l.branch_id = s.branch_id) AS ledger_liters,
       (SELECT count(*) FROM public.fuel_purchases p WHERE p.branch_id = s.branch_id) AS purchases_left,
       (SELECT count(*) FROM public.fuel_issuances i WHERE i.branch_id = s.branch_id) AS issuances_left,
       (SELECT min(purchase_date) FROM public.fuel_purchases p WHERE p.branch_id = s.branch_id) AS earliest_purchase,
       (SELECT min(issuance_date) FROM public.fuel_issuances i WHERE i.branch_id = s.branch_id) AS earliest_issuance
FROM public.fuel_inventory_state s
JOIN public.fuel_branches b ON b.id = s.branch_id;
