/*
  STEP 3: Delete the remaining fuel issuances dated BEFORE 2026-09-28
  (the Hauler Offset issuances that Step 2 kept).

  ⚠ Hauler Offset issuances are deductions in the Hauler Offset Ledger.
    Deleting them INCREASES what the haulers owe (about P70K) for fuel
    given before Sep 28. Run only if the client confirmed this.

  - Backs up the deleted issuances and ledger movements in schema fuel_backup.
  - Current inventory LITERS stay 785 (the Sep 28 opening balance is reduced by
    the liters these issuances had taken out, so the ledger still adds up).
  - The opening balance keeps its P/L; the inventory value is then recalculated
    from the ledger. Run 20260930_fuel_fix_readjustment.sql AFTER this to set
    the final inventory value.
  - All-or-nothing. Run the whole file once in the Supabase SQL editor.
*/
DO $$
DECLARE
  cutoff constant date := DATE '2026-09-28';
  added integer;
  removed_liters numeric;
  removed_value numeric;
  opening public.fuel_inventory_ledger%ROWTYPE;
  new_opening_liters numeric;
  new_opening_value numeric;
BEGIN
  CREATE TEMP TABLE step3_issuances ON COMMIT DROP AS
    SELECT id FROM public.fuel_issuances WHERE issuance_date < cutoff;

  IF NOT EXISTS (SELECT 1 FROM step3_issuances) THEN
    RAISE EXCEPTION 'No issuances before % found. Nothing was changed.', cutoff;
  END IF;

  CREATE TEMP TABLE step3_ledger ON COMMIT DROP AS
    SELECT id FROM public.fuel_inventory_ledger
    WHERE source_table = 'fuel_issuances' AND source_id IN (SELECT id FROM step3_issuances);
  LOOP
    INSERT INTO step3_ledger
      SELECT r.id FROM public.fuel_inventory_ledger r
      WHERE r.reversal_of_ledger_id IN (SELECT id FROM step3_ledger)
        AND r.id NOT IN (SELECT id FROM step3_ledger);
    GET DIAGNOSTICS added = ROW_COUNT;
    EXIT WHEN added = 0;
  END LOOP;

  SELECT coalesce(sum(liters_delta), 0), coalesce(sum(value_delta), 0)
    INTO removed_liters, removed_value
  FROM public.fuel_inventory_ledger WHERE id IN (SELECT id FROM step3_ledger);

  -- The opening balance created by Step 2 (one branch).
  SELECT * INTO opening FROM public.fuel_inventory_ledger
  WHERE movement_type = 'OPENING_BALANCE' AND reference_no = 'FRESH-START' AND movement_date = cutoff;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Step 2 opening balance not found. Nothing was changed.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.fuel_inventory_ledger l WHERE l.id IN (SELECT id FROM step3_ledger) AND l.branch_id <> opening.branch_id) THEN
    RAISE EXCEPTION 'Issuances from another branch found. Nothing was changed.';
  END IF;

  -- These issuances took liters OUT (removed_liters is negative); take the same
  -- liters off the opening balance so current inventory stays the same.
  new_opening_liters := opening.liters_delta + removed_liters;
  IF new_opening_liters < 0 THEN
    RAISE EXCEPTION 'Opening balance would become negative (% L). Nothing was changed.', new_opening_liters;
  END IF;
  new_opening_value := round(new_opening_liters * opening.weighted_average_cost_after, 2);

  -- Backups
  CREATE SCHEMA IF NOT EXISTS fuel_backup;
  EXECUTE 'CREATE TABLE fuel_backup.step3_issuances_20260930 AS SELECT * FROM public.fuel_issuances WHERE id IN (SELECT id FROM step3_issuances)';
  EXECUTE 'CREATE TABLE fuel_backup.step3_ledger_20260930 AS SELECT * FROM public.fuel_inventory_ledger WHERE id IN (SELECT id FROM step3_ledger) OR id = $1' USING opening.id;
  EXECUTE 'CREATE TABLE fuel_backup.step3_state_20260930 AS SELECT * FROM public.fuel_inventory_state';

  -- Delete (reversals first)
  DELETE FROM public.fuel_inventory_ledger WHERE id IN (SELECT id FROM step3_ledger) AND reversal_of_ledger_id IS NOT NULL;
  DELETE FROM public.fuel_inventory_ledger WHERE id IN (SELECT id FROM step3_ledger);
  DELETE FROM public.fuel_issuances WHERE id IN (SELECT id FROM step3_issuances);

  UPDATE public.fuel_inventory_ledger
  SET liters_delta = new_opening_liters,
      value_delta = new_opening_value,
      balance_liters_after = new_opening_liters,
      inventory_value_after = new_opening_value
  WHERE id = opening.id;

  -- Inventory value follows the ledger (liters must already match).
  UPDATE public.fuel_inventory_state s
  SET inventory_value = t.v,
      weighted_average_cost = CASE WHEN s.current_liters > 0 THEN round(t.v / s.current_liters, 4) ELSE 0 END
  FROM (SELECT branch_id, sum(value_delta) AS v FROM public.fuel_inventory_ledger GROUP BY branch_id) t
  WHERE t.branch_id = s.branch_id AND t.v >= 0;

  IF EXISTS (
    SELECT 1 FROM public.fuel_inventory_state s
    LEFT JOIN (SELECT branch_id, sum(liters_delta) l, sum(value_delta) v FROM public.fuel_inventory_ledger GROUP BY branch_id) t
      ON t.branch_id = s.branch_id
    WHERE abs(s.current_liters - coalesce(t.l, 0)) > 0.000001 OR abs(s.inventory_value - coalesce(t.v, 0)) > 0.01
  ) THEN
    RAISE EXCEPTION 'Ledger does not match inventory after the change. Nothing was changed.';
  END IF;
END $$;

SELECT b.name AS branch, s.current_liters, s.inventory_value,
       (SELECT sum(liters_delta) FROM public.fuel_inventory_ledger l WHERE l.branch_id = s.branch_id) AS ledger_liters,
       (SELECT count(*) FROM public.fuel_issuances i WHERE i.issuance_date < DATE '2026-09-28') AS issuances_before_sep28,
       (SELECT min(issuance_date) FROM public.fuel_issuances) AS earliest_issuance
FROM public.fuel_inventory_state s JOIN public.fuel_branches b ON b.id = s.branch_id;
