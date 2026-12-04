-- Read-only: how the inventory value got to its current number (latest movements first).
SELECT movement_date, created_at AT TIME ZONE 'Asia/Manila' AS encoded_at, movement_type,
       liters_delta, unit_cost, value_delta, balance_liters_after,
       inventory_value_after, weighted_average_cost_after, description
FROM public.fuel_inventory_ledger
ORDER BY created_at DESC
LIMIT 30;
