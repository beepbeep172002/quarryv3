/*
  # Customer duplicate diagnostics and merge tools

  These helpers keep duplicate customer cleanup safe:
  - get_duplicate_customers() lists likely duplicate customer groups.
  - merge_duplicate_customers() moves references into one keeper row, then
    deletes the selected duplicate rows.
*/

CREATE OR REPLACE FUNCTION public.normalize_customer_name(customer_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT regexp_replace(
    lower(regexp_replace(trim(coalesce(customer_name, '')), '\s+', ' ', 'g')),
    '[^a-z0-9]+',
    '',
    'g'
  );
$$;

CREATE OR REPLACE FUNCTION public.get_duplicate_customers()
RETURNS TABLE (
  duplicate_key text,
  display_name text,
  customer_count integer,
  duplicate_rows_to_merge integer,
  transaction_count bigint,
  truck_count bigint,
  hauler_offset_entry_count bigint,
  credit_entry_count bigint,
  credit_settlement_count bigint,
  customers jsonb
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  WITH customer_usage AS (
    SELECT
      customer.id,
      customer.name,
      customer.contact,
      customer.address,
      customer.created_at,
      public.normalize_customer_name(customer.name) AS duplicate_key,
      (SELECT count(*) FROM public.transactions tx WHERE tx.customer_id = customer.id) AS transaction_count,
      (SELECT count(*) FROM public.trucks truck WHERE truck.customer_id = customer.id) AS truck_count,
      (SELECT count(*) FROM public.hauler_offset_entries entry WHERE entry.hauler_id = customer.id) AS hauler_offset_entry_count,
      (SELECT count(*) FROM public.customer_credit_entries entry WHERE entry.customer_id = customer.id) AS credit_entry_count,
      (SELECT count(*) FROM public.customer_credit_settlements settlement WHERE settlement.customer_id = customer.id) AS credit_settlement_count
    FROM public.customers customer
  )
  SELECT
    customer_usage.duplicate_key,
    min(customer_usage.name) AS display_name,
    count(*)::integer AS customer_count,
    (count(*) - 1)::integer AS duplicate_rows_to_merge,
    sum(customer_usage.transaction_count)::bigint AS transaction_count,
    sum(customer_usage.truck_count)::bigint AS truck_count,
    sum(customer_usage.hauler_offset_entry_count)::bigint AS hauler_offset_entry_count,
    sum(customer_usage.credit_entry_count)::bigint AS credit_entry_count,
    sum(customer_usage.credit_settlement_count)::bigint AS credit_settlement_count,
    jsonb_agg(
      jsonb_build_object(
        'id', customer_usage.id,
        'name', customer_usage.name,
        'contact', customer_usage.contact,
        'address', customer_usage.address,
        'created_at', customer_usage.created_at,
        'transaction_count', customer_usage.transaction_count,
        'truck_count', customer_usage.truck_count,
        'hauler_offset_entry_count', customer_usage.hauler_offset_entry_count,
        'credit_entry_count', customer_usage.credit_entry_count,
        'credit_settlement_count', customer_usage.credit_settlement_count
      )
      ORDER BY
        customer_usage.transaction_count DESC,
        customer_usage.truck_count DESC,
        customer_usage.credit_entry_count DESC,
        customer_usage.created_at ASC,
        customer_usage.id ASC
    ) AS customers
  FROM customer_usage
  WHERE customer_usage.duplicate_key <> ''
  GROUP BY customer_usage.duplicate_key
  HAVING count(*) > 1
  ORDER BY count(*) DESC, min(customer_usage.name);
$$;

CREATE OR REPLACE FUNCTION public.merge_duplicate_customers(
  p_keeper_customer_id uuid,
  p_duplicate_customer_ids uuid[],
  p_allow_name_mismatch boolean DEFAULT false
)
RETURNS TABLE (
  keeper_customer_id uuid,
  duplicate_customers_deleted integer,
  transactions_moved integer,
  trucks_moved integer,
  hauler_offset_entries_moved integer,
  credit_entries_moved integer,
  credit_settlements_moved integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  duplicate_ids uuid[];
  expected_duplicate_count integer;
  actual_duplicate_count integer;
  keeper_key text;
  fallback_contact text;
  fallback_address text;
BEGIN
  IF NOT (
    public.is_manager()
    OR (public.has_activity('CUSTOMERS_EDIT') AND public.has_activity('CUSTOMERS_DELETE'))
  ) THEN
    RAISE EXCEPTION 'Not authorized to merge customers.';
  END IF;

  IF p_keeper_customer_id IS NULL THEN
    RAISE EXCEPTION 'Keeper customer is required.';
  END IF;

  SELECT coalesce(array_agg(DISTINCT selected_id), ARRAY[]::uuid[])
    INTO duplicate_ids
  FROM unnest(coalesce(p_duplicate_customer_ids, ARRAY[]::uuid[])) selected_id
  WHERE selected_id IS NOT NULL
    AND selected_id <> p_keeper_customer_id;

  expected_duplicate_count := coalesce(array_length(duplicate_ids, 1), 0);

  IF expected_duplicate_count = 0 THEN
    RAISE EXCEPTION 'At least one duplicate customer is required.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.customers WHERE id = p_keeper_customer_id) THEN
    RAISE EXCEPTION 'Keeper customer does not exist.';
  END IF;

  SELECT count(*)::integer
    INTO actual_duplicate_count
  FROM public.customers
  WHERE id = ANY(duplicate_ids);

  IF actual_duplicate_count <> expected_duplicate_count THEN
    RAISE EXCEPTION 'One or more duplicate customers do not exist.';
  END IF;

  PERFORM 1
  FROM public.customers
  WHERE id = p_keeper_customer_id
     OR id = ANY(duplicate_ids)
  FOR UPDATE;

  SELECT public.normalize_customer_name(name)
    INTO keeper_key
  FROM public.customers
  WHERE id = p_keeper_customer_id;

  IF NOT p_allow_name_mismatch AND EXISTS (
    SELECT 1
    FROM public.customers duplicate_customer
    WHERE duplicate_customer.id = ANY(duplicate_ids)
      AND public.normalize_customer_name(duplicate_customer.name) <> keeper_key
  ) THEN
    RAISE EXCEPTION 'Customer names do not match. Pass p_allow_name_mismatch := true only after manual review.';
  END IF;

  SELECT
    max(NULLIF(contact, '')) FILTER (WHERE NULLIF(contact, '') IS NOT NULL),
    max(NULLIF(address, '')) FILTER (WHERE NULLIF(address, '') IS NOT NULL)
    INTO fallback_contact, fallback_address
  FROM public.customers
  WHERE id = ANY(duplicate_ids);

  UPDATE public.customers keeper
  SET contact = CASE WHEN NULLIF(keeper.contact, '') IS NULL THEN coalesce(fallback_contact, keeper.contact) ELSE keeper.contact END,
      address = CASE WHEN NULLIF(keeper.address, '') IS NULL THEN coalesce(fallback_address, keeper.address) ELSE keeper.address END
  WHERE keeper.id = p_keeper_customer_id;

  UPDATE public.transactions
  SET customer_id = p_keeper_customer_id
  WHERE customer_id = ANY(duplicate_ids);
  GET DIAGNOSTICS transactions_moved = ROW_COUNT;

  UPDATE public.trucks
  SET customer_id = p_keeper_customer_id
  WHERE customer_id = ANY(duplicate_ids);
  GET DIAGNOSTICS trucks_moved = ROW_COUNT;

  UPDATE public.hauler_offset_entries
  SET hauler_id = p_keeper_customer_id
  WHERE hauler_id = ANY(duplicate_ids);
  GET DIAGNOSTICS hauler_offset_entries_moved = ROW_COUNT;

  UPDATE public.customer_credit_entries
  SET customer_id = p_keeper_customer_id
  WHERE customer_id = ANY(duplicate_ids);
  GET DIAGNOSTICS credit_entries_moved = ROW_COUNT;

  UPDATE public.customer_credit_settlements
  SET customer_id = p_keeper_customer_id
  WHERE customer_id = ANY(duplicate_ids);
  GET DIAGNOSTICS credit_settlements_moved = ROW_COUNT;

  DELETE FROM public.customers
  WHERE id = ANY(duplicate_ids);
  GET DIAGNOSTICS duplicate_customers_deleted = ROW_COUNT;

  keeper_customer_id := p_keeper_customer_id;
  RETURN NEXT;
END;
$$;

GRANT EXECUTE ON FUNCTION public.normalize_customer_name(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_duplicate_customers() TO authenticated;
GRANT EXECUTE ON FUNCTION public.merge_duplicate_customers(uuid, uuid[], boolean) TO authenticated;

NOTIFY pgrst, 'reload schema';
