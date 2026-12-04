/*
  Read-only sales insight aggregates for Daily Reconciliation.
  No indexes, table changes, balance updates, or new permissions.
  Today is compared with prior dates through the same Philippine posting time.
*/
BEGIN;

CREATE OR REPLACE FUNCTION public.get_daily_sales_insights(p_date date)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  result jsonb;
  manila_now timestamp := now() AT TIME ZONE 'Asia/Manila';
  partial_day boolean;
  cutoff time;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_manager() OR public.has_activity('RECONCILIATION_VIEW')) THEN
    RAISE EXCEPTION 'Not authorized to view daily sales insights.';
  END IF;
  IF p_date IS NULL OR p_date > manila_now::date THEN
    RAISE EXCEPTION 'Choose a valid business date up to today.';
  END IF;
  partial_day := p_date = manila_now::date;
  cutoff := manila_now::time;

  WITH sales_window AS MATERIALIZED (
    SELECT t.*, COALESCE(t.amount, 0) + COALESCE(t.dr_capitol, 0) AS net_sales
    FROM public.transactions t
    WHERE t.transaction_date BETWEEN p_date - 7 AND p_date
      AND t.payment_mode <> 'DONATION'
  ), selected_sales AS MATERIALIZED (
    SELECT * FROM sales_window WHERE transaction_date = p_date
  ), aligned_sales AS (
    SELECT * FROM sales_window
    WHERE NOT partial_day OR (transaction_time IS NOT NULL AND transaction_time <= cutoff)
  ), day_keys AS (
    SELECT gs::date AS date
    FROM generate_series((p_date - 7)::timestamp, p_date::timestamp, interval '1 day') gs
  ), daily AS (
    SELECT k.date, COUNT(t.id) AS transactions,
      COALESCE(SUM(t.net_sales), 0) AS net_sales,
      COALESCE(SUM(t.volume_m3), 0) AS volume
    FROM day_keys k LEFT JOIN aligned_sales t ON t.transaction_date = k.date
    GROUP BY k.date
  ), product_totals AS (
    SELECT COALESCE(NULLIF(TRIM(material_type), ''), 'Unspecified') AS product,
      COUNT(*) AS transactions, COALESCE(SUM(net_sales), 0) AS net_sales,
      COALESCE(SUM(volume_m3), 0) AS volume
    FROM selected_sales GROUP BY COALESCE(NULLIF(TRIM(material_type), ''), 'Unspecified')
  ), hourly AS (
    SELECT EXTRACT(HOUR FROM transaction_time)::integer AS hour,
      COUNT(*) AS transactions, COALESCE(SUM(net_sales), 0) AS net_sales
    FROM selected_sales WHERE transaction_time IS NOT NULL
    GROUP BY EXTRACT(HOUR FROM transaction_time)::integer
  ), allocations AS (
    SELECT payment_mode AS mode, COALESCE(total_amount, 0) AS amount
    FROM selected_sales WHERE payment_mode <> 'SPLIT'
    UNION ALL
    SELECT item.value->>'mode',
      CASE WHEN (item.value->>'amount') ~ '^[0-9]+(\.[0-9]+)?$'
        THEN (item.value->>'amount')::numeric ELSE 0 END
    FROM selected_sales s CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(s.split_payment_details) = 'array' THEN s.split_payment_details ELSE '[]'::jsonb END
    ) item(value) WHERE s.payment_mode = 'SPLIT'
  )
  SELECT jsonb_build_object(
    'date', p_date, 'generated_at', now(), 'partial_day', partial_day,
    'comparison_cutoff', CASE WHEN partial_day THEN to_char(cutoff, 'HH24:MI:SS') END,
    'current', jsonb_build_object(
      'transactions', (SELECT COUNT(*) FROM selected_sales),
      'net_sales', (SELECT COALESCE(SUM(net_sales), 0) FROM selected_sales),
      'total_sales', (SELECT COALESCE(SUM(total_amount), 0) FROM selected_sales),
      'volume', (SELECT COALESCE(SUM(volume_m3), 0) FROM selected_sales),
      'direct_payments', (SELECT COALESCE(SUM(amount), 0) FROM allocations WHERE mode IN ('CASH', 'GCASH', 'BANK_TRANSFER')),
      'deferred_payments', (SELECT COALESCE(SUM(amount), 0) FROM allocations WHERE mode IN ('P.O', 'OFFSET')),
      'credit_used', (SELECT COALESCE(SUM(amount), 0) FROM allocations WHERE mode = 'CUSTOMER_CREDIT'),
      'missing_times', (SELECT COUNT(*) FROM selected_sales WHERE transaction_time IS NULL)
    ),
    'comparable_current', (SELECT to_jsonb(d) FROM daily d WHERE date = p_date),
    'previous', (SELECT to_jsonb(d) FROM daily d WHERE date = p_date - 1),
    'baseline', jsonb_build_object(
      'from', p_date - 7, 'to', p_date - 1, 'calendar_days', 7,
      'active_days', (SELECT COUNT(*) FROM daily WHERE date < p_date AND transactions > 0),
      'average_net_sales', (SELECT AVG(net_sales) FROM daily WHERE date < p_date),
      'average_transactions', (SELECT AVG(transactions) FROM daily WHERE date < p_date),
      'excluded_missing_times', CASE WHEN partial_day THEN (SELECT COUNT(*) FROM sales_window WHERE transaction_date < p_date AND transaction_time IS NULL) ELSE 0 END
    ),
    'top_products', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.net_sales DESC, p.volume DESC, p.product) FROM (
      SELECT * FROM product_totals ORDER BY net_sales DESC, volume DESC, product LIMIT 3
    ) p), '[]'::jsonb),
    'leading_product_count', (SELECT COUNT(*) FROM product_totals WHERE net_sales = (SELECT MAX(net_sales) FROM product_totals)),
    'peak_hours', COALESCE((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.hour) FROM hourly h WHERE transactions = (SELECT MAX(transactions) FROM hourly)), '[]'::jsonb)
  ) INTO result;
  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_daily_sales_insights(date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_daily_sales_insights(date) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
