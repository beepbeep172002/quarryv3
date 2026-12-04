-- STEP 1 (read-only): what will be removed by 20260930_fuel_cleanup_2_run.sql.
-- Run this first in the Supabase SQL editor. Nothing is changed.
WITH cutoff AS (SELECT DATE '2026-09-28' AS d)
SELECT 'Fuel purchases to delete' AS item,
       count(*) AS records,
       coalesce(sum(liters), 0) AS liters,
       coalesce(sum(total_amount), 0) AS amount
FROM public.fuel_purchases, cutoff WHERE purchase_date < cutoff.d
UNION ALL
SELECT 'Fuel issuances to delete (all categories)', count(*), coalesce(sum(liters), 0), coalesce(sum(total_value), 0)
FROM public.fuel_issuances, cutoff WHERE issuance_date < cutoff.d
UNION ALL
SELECT '  of which HAULER OFFSET (affects hauler statements!)', count(*), coalesce(sum(liters), 0), coalesce(sum(total_value), 0)
FROM public.fuel_issuances, cutoff WHERE issuance_date < cutoff.d AND category = 'Hauler Offset'
UNION ALL
SELECT 'Diesel expenses linked to those purchases (kept, only unlinked)', count(*), NULL, coalesce(sum(amount), 0)
FROM public.expenses e, cutoff
WHERE e.source_table = 'fuel_purchases'
  AND e.source_id IN (SELECT id FROM public.fuel_purchases WHERE purchase_date < cutoff.d)
UNION ALL
SELECT 'Current inventory (stays as is)', count(*), coalesce(sum(current_liters), 0), coalesce(sum(inventory_value), 0)
FROM public.fuel_inventory_state;
