/* Read-only dashboard snapshot. Preserves source-table RLS and existing access.
   No table changes, financial writes, or new permissions. */
BEGIN;
CREATE OR REPLACE FUNCTION public.get_sales_dashboard(p_from date DEFAULT NULL, p_to date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = public
AS $$
DECLARE
  today date := (now() AT TIME ZONE 'Asia/Manila')::date;
  date_from date;
  date_to date;
  period_days integer;
  bucket text;
  result jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_manager() OR public.has_activity('DASHBOARD_VIEW')) THEN
    RAISE EXCEPTION 'Not authorized to view the sales dashboard.';
  END IF;
  date_from := LEAST(p_from, p_to);
  date_to := GREATEST(p_from, p_to);
  -- An open bound means all available dates on that side.
  IF p_from IS NULL THEN
    SELECT COALESCE(MIN(transaction_date), LEAST(p_to, today), today) INTO date_from
    FROM public.transactions WHERE payment_mode <> 'DONATION' AND transaction_date <= LEAST(COALESCE(p_to, today), today);
  END IF;
  IF p_to IS NULL THEN date_to := today; END IF;
  date_to := LEAST(date_to, today);
  IF date_from > date_to OR NOT isfinite(date_from) OR NOT isfinite(date_to) THEN
    RAISE EXCEPTION 'Choose a valid date range up to today.';
  END IF;
  period_days := date_to - date_from + 1;
  bucket := CASE WHEN period_days <= 62 THEN 'day' WHEN period_days <= 3653 THEN 'month' ELSE 'year' END;
  WITH selected AS MATERIALIZED (
    SELECT t.*, COALESCE(t.amount, 0) + COALESCE(t.dr_capitol, 0) AS net_sales
    FROM public.transactions t WHERE transaction_date BETWEEN date_from AND date_to AND payment_mode <> 'DONATION'
  ), allocations AS MATERIALIZED (
    SELECT id, payment_mode::text AS mode, COALESCE(total_amount, 0) AS value FROM selected WHERE payment_mode <> 'SPLIT'
    UNION ALL
    SELECT s.id, item->>'mode', CASE WHEN (item->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' THEN (item->>'amount')::numeric ELSE 0 END
    FROM selected s CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(s.split_payment_details) = 'array' THEN s.split_payment_details ELSE '[]'::jsonb END
    ) item WHERE payment_mode = 'SPLIT'
  ), products AS (
    SELECT COALESCE(NULLIF(TRIM(material_type), ''), 'Unspecified') AS label, COUNT(*) AS transactions,
      COALESCE(SUM(net_sales), 0) AS value, COALESCE(SUM(volume_m3), 0) AS volume
    FROM selected GROUP BY 1
  ), ranked_products AS (
    SELECT *, row_number() OVER (ORDER BY value DESC, label) AS rank FROM products
  ), chart_products AS (
    SELECT label, transactions, value, volume, rank FROM ranked_products WHERE rank <= 6
    UNION ALL
    SELECT 'Other products', SUM(transactions), SUM(value), SUM(volume), 7 FROM ranked_products WHERE rank > 6 HAVING COUNT(*) > 0
  ), payment_totals AS (
    SELECT mode AS label, SUM(value) AS value FROM allocations GROUP BY mode
  ), buckets AS (
    SELECT gs::date AS date FROM generate_series(date_trunc(bucket, date_from::timestamp), date_trunc(bucket, date_to::timestamp), ('1 ' || bucket)::interval) gs
  ), trend AS (
    SELECT b.date, COALESCE(SUM(s.net_sales), 0) AS value, COUNT(s.id) AS transactions
    FROM buckets b LEFT JOIN selected s ON date_trunc(bucket, s.transaction_date::timestamp)::date = b.date GROUP BY b.date
  ), hourly AS (
    SELECT EXTRACT(HOUR FROM transaction_time)::integer AS hour, COUNT(*) AS transactions
    FROM selected WHERE transaction_time IS NOT NULL GROUP BY 1
  ), recent AS (
    SELECT s.id, s.transaction_date, s.created_at, s.dr_number, s.material_type, s.total_amount, s.payment_mode,
      c.name AS customer, tr.plate_number AS truck
    FROM selected s LEFT JOIN public.customers c ON c.id = s.customer_id LEFT JOIN public.trucks tr ON tr.id = s.truck_id
    ORDER BY s.transaction_date DESC, s.created_at DESC, s.id DESC LIMIT 6
  )
  SELECT jsonb_build_object(
    'from', date_from, 'to', date_to, 'days', period_days, 'bucket', bucket, 'generated_at', now(),
    'partial', date_to = today, 'has_previous', p_from IS NOT NULL AND date_to < today,
    'previous_from', date_from - period_days, 'previous_to', date_from - 1,
    'previous_net_sales', CASE WHEN p_from IS NOT NULL AND date_to < today THEN
      (SELECT COALESCE(SUM(COALESCE(amount, 0) + COALESCE(dr_capitol, 0)), 0) FROM public.transactions
       WHERE transaction_date BETWEEN date_from - period_days AND date_from - 1 AND payment_mode <> 'DONATION') END,
    'totals', jsonb_build_object(
      'sales', (SELECT COALESCE(SUM(total_amount), 0) FROM selected),
      'net_sales', (SELECT COALESCE(SUM(net_sales), 0) FROM selected),
      'transactions', (SELECT COUNT(*) FROM selected),
      'volume', (SELECT COALESCE(SUM(volume_m3), 0) FROM selected),
      'pending_ar', (SELECT COALESCE(SUM(public.get_transaction_receivable_amount(payment_mode::text, total_amount, split_payment_details)), 0) FROM selected WHERE status = 'PENDING'),
      'allocation_mismatches', (SELECT COUNT(*) FROM selected s WHERE ABS(COALESCE(s.total_amount, 0) - COALESCE((SELECT SUM(value) FROM allocations a WHERE a.id = s.id), 0)) > 0.01),
      'missing_times', (SELECT COUNT(*) FROM selected WHERE transaction_time IS NULL)
    ),
    'products', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY rank) FROM chart_products p), '[]'::jsonb),
    'leading_product_count', (SELECT COUNT(*) FROM products WHERE value = (SELECT MAX(value) FROM products)),
    'payments', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY value DESC, label) FROM payment_totals p), '[]'::jsonb),
    'trend', (SELECT jsonb_agg(to_jsonb(t) ORDER BY date) FROM trend t),
    'peak_hours', COALESCE((SELECT jsonb_agg(to_jsonb(h) ORDER BY hour) FROM hourly h WHERE transactions = (SELECT MAX(transactions) FROM hourly)), '[]'::jsonb),
    'recent', COALESCE((SELECT jsonb_agg(to_jsonb(r) ORDER BY transaction_date DESC, created_at DESC, id DESC) FROM recent r), '[]'::jsonb)
  ) INTO result;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_sales_dashboard(date, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_sales_dashboard(date, date) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
