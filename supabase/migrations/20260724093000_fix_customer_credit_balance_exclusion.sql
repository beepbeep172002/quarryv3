/*
  # Fix Customer Credit Balance Exclusion

  Manual customer credit entries have NULL source_table/source_id. The previous
  exclusion predicate used NOT (... = ...), which filters NULL source rows when
  a transaction source is excluded. Use IS DISTINCT FROM so manual credits still
  count while editing or inserting CUSTOMER_CREDIT transactions.
*/

CREATE OR REPLACE FUNCTION public.get_customer_credit_balance(
  p_customer_id uuid,
  p_exclude_source_table text DEFAULT NULL,
  p_exclude_source_id uuid DEFAULT NULL
)
RETURNS numeric
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(SUM(entry.credit_amount - entry.debit_amount), 0)
  FROM public.customer_credit_entries entry
  WHERE entry.customer_id = p_customer_id
    AND entry.status = 'ACTIVE'
    AND (
      p_exclude_source_table IS NULL
      OR p_exclude_source_id IS NULL
      OR entry.source_table IS DISTINCT FROM p_exclude_source_table
      OR entry.source_id IS DISTINCT FROM p_exclude_source_id
    );
$$;

GRANT EXECUTE ON FUNCTION public.get_customer_credit_balance(uuid, text, uuid) TO authenticated;
