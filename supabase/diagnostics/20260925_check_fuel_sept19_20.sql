-- Read-only: run the entire query in the SQL editor for the app's Supabase project.
-- No inserts, updates, deletes, posting, or inventory adjustments are performed.
-- Inventory totals include ALL movement dates, including opening balances and reversals.
WITH branch_totals AS (
  SELECT branch_id,
         count(*) AS movement_count,
         sum(liters_delta) AS ledger_liters,
         sum(value_delta) AS ledger_value
  FROM public.fuel_inventory_ledger
  GROUP BY branch_id
), purchase_movements AS (
  SELECT p.id AS purchase_id,
         count(l.id) AS purchase_movement_count,
         count(l.id) FILTER (WHERE l.branch_id <> p.branch_id) AS wrong_branch_count,
         coalesce(sum(l.liters_delta), 0) AS added_liters,
         coalesce(sum(l.value_delta), 0) AS added_value,
         jsonb_agg(jsonb_build_object(
           'id', l.id, 'branch_id', l.branch_id,
           'movement_date', l.movement_date, 'created_at', l.created_at,
           'liters_delta', l.liters_delta, 'value_delta', l.value_delta,
           'balance_liters_after', l.balance_liters_after
         ) ORDER BY l.created_at, l.id) FILTER (WHERE l.id IS NOT NULL) AS movements
  FROM public.fuel_purchases p
  LEFT JOIN public.fuel_inventory_ledger l
    ON l.source_table = 'fuel_purchases' AND l.source_id = p.id
   AND l.movement_type = 'PURCHASE'
  WHERE p.purchase_date IN (DATE '2026-09-19', DATE '2026-09-20')
  GROUP BY p.id
), purchase_reversals AS (
  SELECT l.source_id AS purchase_id,
         count(r.id) AS reversal_count,
         sum(r.liters_delta) AS reversed_liters,
         sum(r.value_delta) AS reversed_value,
         jsonb_agg(jsonb_build_object(
           'id', r.id, 'movement_date', r.movement_date,
           'created_at', r.created_at, 'description', r.description,
           'liters_delta', r.liters_delta, 'value_delta', r.value_delta
         ) ORDER BY r.created_at, r.id) AS reversals
  FROM public.fuel_inventory_ledger l
  JOIN public.fuel_inventory_ledger r ON r.reversal_of_ledger_id = l.id
  WHERE l.source_table = 'fuel_purchases' AND l.movement_type = 'PURCHASE'
  GROUP BY l.source_id
)
SELECT p.purchase_date, p.supplier, p.reference_no, p.id AS purchase_id,
       b.company_name, b.name AS branch_name, p.branch_id,
       p.liters AS purchased_liters, p.unit_cost, p.total_amount,
       pm.purchase_movement_count, pm.added_liters,
       coalesce(pr.reversal_count, 0) AS reversal_count,
       pm.added_liters + coalesce(pr.reversed_liters, 0) AS net_purchase_liters,
       pm.added_value + coalesce(pr.reversed_value, 0) AS net_purchase_value,
       CASE
         WHEN pm.purchase_movement_count = 0 THEN 'MISSING INVENTORY MOVEMENT'
         WHEN pm.purchase_movement_count <> 1 THEN 'DUPLICATE INVENTORY MOVEMENTS'
         WHEN pm.wrong_branch_count > 0 THEN 'WRONG MOVEMENT BRANCH'
         WHEN pm.added_liters <> p.liters OR pm.added_value <> p.total_amount
           THEN 'PURCHASE / MOVEMENT MISMATCH'
         WHEN coalesce(pr.reversal_count, 0) > 0 THEN 'REVERSED - REVIEW REVERSAL DETAILS'
         ELSE 'PURCHASE INCLUDED IN INVENTORY LEDGER'
       END AS purchase_inventory_check,
       p.expense_id, e.expense_date, e.amount AS expense_amount,
       CASE
         WHEN p.expense_id IS NULL THEN 'NOT POSTED TO EXPENSES'
         WHEN e.id IS NULL THEN 'LINKED EXPENSE NOT FOUND'
         WHEN e.amount <> p.total_amount OR e.expense_date <> p.purchase_date
           THEN 'EXPENSE MISMATCH'
         ELSE 'EXPENSE MATCHES PURCHASE'
       END AS expense_check,
       s.current_liters AS stored_branch_liters,
       coalesce(bt.ledger_liters, 0) AS ledger_branch_liters,
       s.current_liters - coalesce(bt.ledger_liters, 0) AS branch_liters_difference,
       s.inventory_value AS stored_branch_value,
       coalesce(bt.ledger_value, 0) AS ledger_branch_value,
       s.inventory_value - coalesce(bt.ledger_value, 0) AS branch_value_difference,
       CASE
         WHEN s.branch_id IS NULL THEN 'MISSING INVENTORY STATE'
         WHEN abs(s.current_liters - coalesce(bt.ledger_liters, 0)) > 0.000001
           OR abs(s.inventory_value - coalesce(bt.ledger_value, 0)) > 0.01
           THEN 'STATE / LEDGER MISMATCH'
         ELSE 'STATE MATCHES LEDGER'
       END AS branch_inventory_check,
       pm.movements, pr.reversals
FROM public.fuel_purchases p
JOIN public.fuel_branches b ON b.id = p.branch_id
JOIN purchase_movements pm ON pm.purchase_id = p.id
LEFT JOIN purchase_reversals pr ON pr.purchase_id = p.id
LEFT JOIN public.fuel_inventory_state s ON s.branch_id = p.branch_id
LEFT JOIN branch_totals bt ON bt.branch_id = p.branch_id
LEFT JOIN public.expenses e ON e.id = p.expense_id
WHERE p.purchase_date IN (DATE '2026-09-19', DATE '2026-09-20')
ORDER BY p.purchase_date, b.name, p.reference_no, p.id;
