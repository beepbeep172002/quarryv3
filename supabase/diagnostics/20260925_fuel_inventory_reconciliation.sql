-- Read-only. Run in the Supabase SQL editor. Nothing is inserted/updated/deleted.
-- Result 1: per-branch reconciliation of fuel_inventory_state vs ledger movements.
SELECT b.company_name, b.name AS branch_name, l.branch_id,
       sum(l.liters_delta) FILTER (WHERE l.movement_type = 'PURCHASE')   AS purchased_l,
       sum(l.liters_delta) FILTER (WHERE l.movement_type = 'ISSUANCE')   AS issued_l,
       sum(l.liters_delta) FILTER (WHERE l.movement_type NOT IN ('PURCHASE','ISSUANCE','REVERSAL')) AS adjust_opening_l,
       sum(l.liters_delta) FILTER (WHERE l.movement_type = 'REVERSAL')   AS reversed_l,
       sum(l.liters_delta)  AS ledger_balance_l,
       s.current_liters     AS shown_on_overview_l,
       sum(l.value_delta)   AS ledger_value,
       s.inventory_value    AS shown_value
FROM public.fuel_inventory_ledger l
JOIN public.fuel_branches b ON b.id = l.branch_id
LEFT JOIN public.fuel_inventory_state s ON s.branch_id = l.branch_id
GROUP BY b.company_name, b.name, l.branch_id, s.current_liters, s.inventory_value
ORDER BY b.company_name, b.name;

-- Result 2 (run separately): every purchase since Aug 1 and whether it hit inventory / was reversed.
SELECT p.purchase_date, p.supplier, p.reference_no, b.name AS branch_name,
       p.liters, p.unit_cost, p.total_amount,
       l.id IS NOT NULL AS has_inventory_movement,
       r.id IS NOT NULL AS was_reversed, r.movement_date AS reversed_on, r.description AS reversal_reason,
       p.expense_id IS NOT NULL AS expense_posted
FROM public.fuel_purchases p
JOIN public.fuel_branches b ON b.id = p.branch_id
LEFT JOIN public.fuel_inventory_ledger l
  ON l.source_table = 'fuel_purchases' AND l.source_id = p.id AND l.movement_type = 'PURCHASE'
LEFT JOIN public.fuel_inventory_ledger r ON r.reversal_of_ledger_id = l.id
WHERE p.purchase_date >= DATE '2026-08-01'
ORDER BY p.purchase_date, p.created_at;

-- Result 3 (run separately): issuances since Sept 1 (where the liters went).
SELECT issuance_date, category, liters, total_value, branch_id
FROM public.fuel_issuances
WHERE issuance_date >= DATE '2026-09-01'
ORDER BY issuance_date, created_at;
