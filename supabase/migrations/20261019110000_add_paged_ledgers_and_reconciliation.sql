/*
  Bounded database pages and read-only daily reconciliation.
  List RPCs use caller RLS. Reconciliation uses a dedicated permission and
  one statement snapshot across modules; it never writes financial records.
*/
BEGIN;

CREATE INDEX IF NOT EXISTS idx_transactions_daily_page
  ON public.transactions (transaction_date, transaction_time DESC, created_at DESC, id);
CREATE INDEX IF NOT EXISTS idx_customers_name_page ON public.customers (name, id);
CREATE INDEX IF NOT EXISTS idx_fuel_ledger_branch_date ON public.fuel_inventory_ledger (branch_id, movement_date);
CREATE INDEX IF NOT EXISTS idx_fuel_ledger_source ON public.fuel_inventory_ledger (source_table, source_id);
CREATE INDEX IF NOT EXISTS idx_customer_credit_active_source
  ON public.customer_credit_entries (source_table, source_id) WHERE status = 'ACTIVE';

CREATE OR REPLACE FUNCTION public.get_daily_ledger_page(
  p_date date,
  p_search text DEFAULT '',
  p_payment_mode text DEFAULT 'ALL',
  p_material_type text DEFAULT 'ALL',
  p_page integer DEFAULT 1,
  p_page_size integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public
AS $$
  WITH settings AS (
    SELECT GREATEST(1, LEAST(COALESCE(p_page_size, 10), 100)) AS size,
           GREATEST(1, COALESCE(p_page, 1)) AS requested_page,
           LOWER(TRIM(COALESCE(p_search, ''))) AS search
  ), matching AS MATERIALIZED (
    SELECT t.*, to_jsonb(c) AS customers, to_jsonb(k) AS trucks
    FROM public.transactions t
    LEFT JOIN public.customers c ON c.id = t.customer_id
    LEFT JOIN public.trucks k ON k.id = t.truck_id
    CROSS JOIN settings s
    WHERE t.transaction_date = p_date
      AND (COALESCE(p_payment_mode, 'ALL') = 'ALL' OR t.payment_mode = p_payment_mode)
      AND (COALESCE(p_material_type, 'ALL') = 'ALL' OR t.material_type = p_material_type)
      AND (s.search = '' OR STRPOS(LOWER(COALESCE(t.dr_number, '')), s.search) > 0
        OR STRPOS(LOWER(COALESCE(c.name, '')), s.search) > 0
        OR STRPOS(LOWER(COALESCE(k.plate_number, '')), s.search) > 0)
  ), totals AS (
    SELECT COUNT(*) AS count, COALESCE(SUM(volume_m3), 0) AS volume,
           COALESCE(SUM(total_amount), 0) AS amount FROM matching
  ), effective AS (
    SELECT s.size, LEAST(s.requested_page, GREATEST(1, CEIL(t.count::numeric / s.size)::integer)) AS page
    FROM settings s CROSS JOIN totals t
  ), page_rows AS (
    SELECT m.* FROM matching m
    ORDER BY m.transaction_time DESC, m.created_at DESC, m.id
    LIMIT (SELECT size FROM effective)
    OFFSET (SELECT (page - 1)::bigint * size FROM effective)
  )
  SELECT jsonb_build_object(
    'rows', COALESCE((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.transaction_time DESC, r.created_at DESC, r.id) FROM page_rows r), '[]'::jsonb),
    'total_count', t.count, 'total_volume', t.volume, 'total_amount', t.amount,
    'page', e.page,
    'products', COALESCE((SELECT jsonb_agg(product ORDER BY product) FROM (
      SELECT DISTINCT material_type AS product FROM public.transactions
      WHERE transaction_date = p_date AND COALESCE(material_type, '') <> ''
    ) products), '[]'::jsonb)
  ) FROM totals t CROSS JOIN effective e;
$$;

CREATE OR REPLACE FUNCTION public.get_customer_page(
  p_search text DEFAULT '', p_page integer DEFAULT 1, p_page_size integer DEFAULT 12
)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = public
AS $$
  WITH settings AS (
    SELECT GREATEST(1, LEAST(COALESCE(p_page_size, 12), 100)) AS size,
           GREATEST(1, COALESCE(p_page, 1)) AS requested_page,
           LOWER(TRIM(COALESCE(p_search, ''))) AS search
  ), matching AS MATERIALIZED (
    SELECT c.* FROM public.customers c CROSS JOIN settings s
    WHERE s.search = '' OR STRPOS(LOWER(c.name), s.search) > 0
      OR STRPOS(LOWER(COALESCE(c.contact, '')), s.search) > 0
  ), totals AS (SELECT COUNT(*) AS count FROM matching), effective AS (
    SELECT s.size, LEAST(s.requested_page, GREATEST(1, CEIL(t.count::numeric / s.size)::integer)) AS page
    FROM settings s CROSS JOIN totals t
  ), page_rows AS (
    SELECT m.* FROM matching m ORDER BY m.name, m.id
    LIMIT (SELECT size FROM effective) OFFSET (SELECT (page - 1)::bigint * size FROM effective)
  )
  SELECT jsonb_build_object(
    'rows', COALESCE((SELECT jsonb_agg(to_jsonb(r) ORDER BY r.name, r.id) FROM page_rows r), '[]'::jsonb),
    'total_count', t.count, 'registered_count', (SELECT COUNT(*) FROM public.customers), 'page', e.page
  ) FROM totals t CROSS JOIN effective e;
$$;

-- Managers receive the new permission; other groups can be granted it in Access Control.
DO $$
DECLARE v_module_id uuid; v_sub_id uuid; v_activity_id uuid;
BEGIN
  SELECT id INTO v_module_id FROM public.sys_module WHERE code = 'SALES' LIMIT 1;
  IF v_module_id IS NULL THEN
    INSERT INTO public.sys_module (code, name, sort_order, is_active)
    VALUES ('SALES', 'Sales', 10, true) RETURNING id INTO v_module_id;
  END IF;
  SELECT id INTO v_sub_id FROM public.sys_sub_module WHERE code = 'DAILY_RECONCILIATION' LIMIT 1;
  IF v_sub_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (v_module_id, 'DAILY_RECONCILIATION', 'Daily Reconciliation', 'reconciliation', 90, true)
    RETURNING id INTO v_sub_id;
  END IF;
  SELECT id INTO v_activity_id FROM public.sys_activity WHERE code = 'RECONCILIATION_VIEW' LIMIT 1;
  IF v_activity_id IS NULL THEN
    INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
    VALUES (v_sub_id, 'RECONCILIATION_VIEW', 'View Daily Reconciliation', 'view', 1, true)
    RETURNING id INTO v_activity_id;
  END IF;
  INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
  SELECT g.id, v_activity_id, true FROM public.sys_user_group g
  WHERE g.code = 'manager'
    AND NOT EXISTS (SELECT 1 FROM public.sys_map_user_group_activity m WHERE m.user_group_id = g.id AND m.activity_id = v_activity_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_daily_reconciliation(p_date date)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE result jsonb; manila_today date := (now() AT TIME ZONE 'Asia/Manila')::date;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_manager() OR public.has_activity('RECONCILIATION_VIEW')) THEN
    RAISE EXCEPTION 'Not authorized to view daily reconciliation.';
  END IF;
  IF p_date IS NULL OR p_date > manila_today THEN
    RAISE EXCEPTION 'Choose a valid business date up to today.';
  END IF;

  WITH day_transactions AS MATERIALIZED (
    SELECT * FROM public.transactions WHERE transaction_date = p_date
  ), allocation_rows AS (
    SELECT t.id, t.payment_mode AS mode, t.total_amount AS amount, true AS valid
    FROM day_transactions t WHERE t.payment_mode <> 'SPLIT'
    UNION ALL
    SELECT t.id, item.value->>'mode',
      CASE WHEN (item.value->>'amount') ~ '^[0-9]+(\.[0-9]+)?$'
        THEN (item.value->>'amount')::numeric ELSE 0 END,
      COALESCE((item.value->>'amount') ~ '^[0-9]+(\.[0-9]+)?$', false) AS valid
    FROM day_transactions t CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(t.split_payment_details) = 'array' THEN t.split_payment_details ELSE '[]'::jsonb END
    ) item(value) WHERE t.payment_mode = 'SPLIT'
  ), allocation_by_transaction AS (
    SELECT t.id, t.total_amount,
      COALESCE(SUM(a.amount) FILTER (WHERE a.mode IN ('CASH', 'P.O', 'OFFSET', 'GCASH', 'BANK_TRANSFER', 'CUSTOMER_CREDIT', 'DONATION')), 0) AS allocated,
      COUNT(a.id) = 0 OR COALESCE(BOOL_OR(NOT a.valid OR COALESCE(a.mode, '') NOT IN ('CASH', 'P.O', 'OFFSET', 'GCASH', 'BANK_TRANSFER', 'CUSTOMER_CREDIT', 'DONATION')), false)
        OR (t.payment_mode = 'SPLIT' AND (COUNT(a.id) <> 2 OR COUNT(DISTINCT a.mode) <> 2)) AS invalid
    FROM day_transactions t LEFT JOIN allocation_rows a ON a.id = t.id GROUP BY t.id, t.total_amount, t.payment_mode
  ), credit_expected AS (
    SELECT 'transactions'::text AS source_table, t.id AS source_id, t.customer_id, t.transaction_date AS date,
      public.get_transaction_customer_credit_amount(t.payment_mode, t.total_amount, t.split_payment_details) AS amount
    FROM day_transactions t
    WHERE public.get_transaction_customer_credit_amount(t.payment_mode, t.total_amount, t.split_payment_details) > 0
    UNION ALL
    SELECT 'customer_credit_settlements', s.id, s.customer_id, s.settlement_date, s.amount
    FROM public.customer_credit_settlements s WHERE s.status = 'ACTIVE' AND s.settlement_date = p_date
  ), credit_sources AS (
    SELECT source_table, source_id FROM credit_expected
    UNION
    SELECT source_table, source_id FROM public.customer_credit_entries
    WHERE status = 'ACTIVE' AND transaction_type = 'PURCHASE_DEDUCTION' AND transaction_date = p_date
      AND source_table IN ('transactions', 'customer_credit_settlements')
  ), credit_comparison AS (
    SELECT src.source_table, src.source_id, COALESCE(expected.amount, 0) AS expected,
      COALESCE(SUM(entry.debit_amount - entry.credit_amount), 0) AS posted,
      expected.source_id IS NULL OR COUNT(entry.id) <> 1
        OR BOOL_OR(entry.customer_id IS DISTINCT FROM expected.customer_id OR entry.transaction_date IS DISTINCT FROM expected.date)
        OR ABS(COALESCE(expected.amount, 0) - COALESCE(SUM(entry.debit_amount - entry.credit_amount), 0)) > 0.005 AS mismatch
    FROM credit_sources src
    LEFT JOIN credit_expected expected ON expected.source_table = src.source_table AND expected.source_id = src.source_id
    LEFT JOIN public.customer_credit_entries entry ON entry.source_table = src.source_table AND entry.source_id = src.source_id
      AND entry.status = 'ACTIVE' AND entry.transaction_type = 'PURCHASE_DEDUCTION'
    GROUP BY src.source_table, src.source_id, expected.source_id, expected.amount, expected.customer_id, expected.date
  ), credit_balances AS (
    SELECT customer_id, SUM(credit_amount - debit_amount) AS balance
    FROM public.customer_credit_entries WHERE status = 'ACTIVE' AND transaction_date <= p_date GROUP BY customer_id
  ), fuel_sources AS (
    SELECT 'fuel_purchases'::text AS source_table, 'fuel_purchase_edits'::text AS edits_table,
      p.id, p.branch_id, p.liters AS expected_liters, p.total_amount AS expected_value
    FROM public.fuel_purchases p WHERE p.purchase_date = p_date
    UNION ALL
    SELECT 'fuel_issuances', 'fuel_issuance_edits', i.id, i.branch_id, -i.liters, -i.total_value
    FROM public.fuel_issuances i WHERE i.issuance_date = p_date
  ), fuel_source_comparison AS (
    SELECT s.source_table, s.id, s.branch_id,
      COALESCE(SUM(l.liters_delta), 0) - s.expected_liters AS liters_difference,
      COALESCE(SUM(l.value_delta), 0) - s.expected_value AS value_difference,
      COUNT(l.id) FILTER (WHERE l.source_table = s.source_table) <> 1
        OR COALESCE(BOOL_OR(l.branch_id <> s.branch_id), false)
        OR ABS(COALESCE(SUM(l.liters_delta), 0) - s.expected_liters) > 0.005
        OR ABS(COALESCE(SUM(l.value_delta), 0) - s.expected_value) > 0.005 AS mismatch
    FROM fuel_sources s LEFT JOIN public.fuel_inventory_ledger l
      ON l.source_id = s.id AND l.source_table IN (s.source_table, s.edits_table)
    GROUP BY s.source_table, s.id, s.branch_id, s.expected_liters, s.expected_value
  ), fuel_branch_totals AS (
    SELECT b.id, b.company_name || ' - ' || b.name AS name,
      COALESCE(SUM(l.liters_delta) FILTER (WHERE l.movement_date < p_date), 0) AS opening_liters,
      COALESCE(SUM(l.liters_delta) FILTER (WHERE l.movement_date = p_date), 0) AS movement_liters,
      COALESCE(SUM(l.liters_delta) FILTER (WHERE l.movement_date <= p_date), 0) AS closing_liters,
      COALESCE(SUM(l.value_delta) FILTER (WHERE l.movement_date <= p_date), 0) AS closing_value,
      CASE WHEN p_date = manila_today THEN s.current_liters END AS state_liters,
      CASE WHEN p_date = manila_today THEN s.inventory_value END AS state_value,
      p_date = manila_today AND s.branch_id IS NULL AS missing_state,
      CASE WHEN p_date = manila_today THEN COALESCE(SUM(l.liters_delta) FILTER (WHERE l.movement_date <= p_date), 0) - COALESCE(s.current_liters, 0) END AS liters_difference,
      CASE WHEN p_date = manila_today THEN COALESCE(SUM(l.value_delta) FILTER (WHERE l.movement_date <= p_date), 0) - COALESCE(s.inventory_value, 0) END AS value_difference
    FROM public.fuel_branches b
    LEFT JOIN public.fuel_inventory_ledger l ON l.branch_id = b.id
    LEFT JOIN public.fuel_inventory_state s ON s.branch_id = b.id
    GROUP BY b.id, b.company_name, b.name, s.branch_id, s.current_liters, s.inventory_value
    HAVING b.is_active OR COUNT(l.id) > 0
  )
  SELECT jsonb_build_object(
    'date', p_date, 'generated_at', now(), 'is_today', p_date = manila_today,
    'sales', jsonb_build_object(
      'count', (SELECT COUNT(*) FROM day_transactions),
      'total', (SELECT COALESCE(SUM(total_amount), 0) FROM day_transactions),
      'net_sales', (SELECT COALESCE(SUM(amount + COALESCE(dr_capitol, 0)), 0) FROM day_transactions WHERE payment_mode <> 'DONATION'),
      'volume', (SELECT COALESCE(SUM(volume_m3), 0) FROM day_transactions),
      'allocation_difference', (SELECT COALESCE(SUM(total_amount - allocated), 0) FROM allocation_by_transaction),
      'allocation_mismatches', (SELECT COUNT(*) FROM allocation_by_transaction WHERE invalid OR ABS(total_amount - allocated) > 0.005),
      'receivables_created', (SELECT COALESCE(SUM(public.get_transaction_receivable_amount(payment_mode, total_amount, split_payment_details)), 0) FROM day_transactions),
      'direct_collections', (SELECT COALESCE(SUM(amount), 0) FROM allocation_rows WHERE mode IN ('CASH', 'GCASH', 'BANK_TRANSFER')),
      'receivable_collections', (SELECT COALESCE(SUM(amount), 0) FROM public.receivable_settlements WHERE status = 'ACTIVE' AND settlement_date = p_date),
      'customer_credit_used', (SELECT COALESCE(SUM(amount), 0) FROM credit_expected)
    ),
    'expenses', (SELECT COALESCE(SUM(amount), 0) FROM public.expenses WHERE expense_date = p_date),
    'credit', jsonb_build_object(
      'opening', (SELECT COALESCE(SUM(credit_amount - debit_amount), 0) FROM public.customer_credit_entries WHERE status = 'ACTIVE' AND transaction_date < p_date),
      'credits', (SELECT COALESCE(SUM(credit_amount), 0) FROM public.customer_credit_entries WHERE status = 'ACTIVE' AND transaction_date = p_date),
      'debits', (SELECT COALESCE(SUM(debit_amount), 0) FROM public.customer_credit_entries WHERE status = 'ACTIVE' AND transaction_date = p_date),
      'closing', (SELECT COALESCE(SUM(balance), 0) FROM credit_balances),
      'negative_customers', (SELECT COUNT(*) FROM credit_balances WHERE balance < -0.005),
      'expected_deductions', (SELECT COALESCE(SUM(expected), 0) FROM credit_comparison),
      'posted_deductions', (SELECT COALESCE(SUM(posted), 0) FROM credit_comparison),
      'deduction_mismatches', (SELECT COUNT(*) FROM credit_comparison WHERE mismatch)
    ),
    'fuel', jsonb_build_object(
      'branches', COALESCE((SELECT jsonb_agg(to_jsonb(b) ORDER BY b.name) FROM fuel_branch_totals b), '[]'::jsonb),
      'source_mismatches', (SELECT COUNT(*) FROM fuel_source_comparison WHERE mismatch),
      'purchases_liters', (SELECT COALESCE(SUM(expected_liters), 0) FROM fuel_sources WHERE source_table = 'fuel_purchases'),
      'issuances_liters', (SELECT -COALESCE(SUM(expected_liters), 0) FROM fuel_sources WHERE source_table = 'fuel_issuances'),
      'source_issues', COALESCE((SELECT jsonb_agg(to_jsonb(issue)) FROM (
        SELECT source_table, id, branch_id, liters_difference, value_difference FROM fuel_source_comparison WHERE mismatch ORDER BY source_table, id LIMIT 50
      ) issue), '[]'::jsonb)
    ),
    'credit_issues', COALESCE((SELECT jsonb_agg(to_jsonb(issue)) FROM (
      SELECT source_table, source_id, expected, posted FROM credit_comparison WHERE mismatch ORDER BY source_table, source_id LIMIT 50
    ) issue), '[]'::jsonb)
  ) INTO result;
  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_daily_ledger_page(date, text, text, text, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_customer_page(text, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_daily_reconciliation(date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_daily_ledger_page(date, text, text, text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_page(text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_daily_reconciliation(date) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
