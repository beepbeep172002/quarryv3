/*
  Allow customer credit balances to become negative instead of blocking use.
  Applies to full/split daily entries, receivable settlements, and authorized
  manual adjustments/voids. Signed balances are already computed as credits
  minus debits, so no table changes or rewrites of existing records are needed.
  Retains permissions, customer locks, source upserts, and settlement safeguards.
*/

BEGIN;

CREATE OR REPLACE FUNCTION public.create_customer_credit_entry(
  p_customer_id uuid,
  p_transaction_date date,
  p_transaction_type text,
  p_reference_no text,
  p_description text,
  p_amount numeric,
  p_entry_side text DEFAULT NULL,
  p_remarks text DEFAULT '',
  p_details jsonb DEFAULT '{}'::jsonb
)
RETURNS public.customer_credit_entries
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  entry_row public.customer_credit_entries%ROWTYPE;
  normalized_type text := UPPER(TRIM(COALESCE(p_transaction_type, '')));
  normalized_side text := UPPER(TRIM(COALESCE(p_entry_side, '')));
  debit_value numeric := 0;
  credit_value numeric := 0;
BEGIN
  IF p_customer_id IS NULL THEN
    RAISE EXCEPTION 'Customer is required.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.customers customer_row WHERE customer_row.id = p_customer_id) THEN
    RAISE EXCEPTION 'Customer not found.';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Amount must be greater than zero.';
  END IF;

  IF normalized_type = 'ADVANCE_PAYMENT' THEN
    IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_ADD') OR public.has_activity('CUSTOMER_CREDIT_ADD')) THEN
      RAISE EXCEPTION 'Not authorized to add customer credit entries.';
    END IF;
    credit_value := ROUND(p_amount, 2);
  ELSIF normalized_type IN ('OPENING_BALANCE', 'ADJUSTMENT') THEN
    IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_ADJUST') OR public.has_activity('CUSTOMER_CREDIT_ADJUST')) THEN
      RAISE EXCEPTION 'Not authorized to adjust customer credit balances.';
    END IF;

    IF normalized_side NOT IN ('DEBIT', 'CREDIT') THEN
      RAISE EXCEPTION 'Debit or credit side is required for opening balances and adjustments.';
    END IF;

    IF normalized_side = 'DEBIT' THEN
      debit_value := ROUND(p_amount, 2);
      PERFORM pg_advisory_xact_lock(public.customer_credit_lock_key(p_customer_id));
    ELSE
      credit_value := ROUND(p_amount, 2);
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported customer credit transaction type: %', normalized_type;
  END IF;

  INSERT INTO public.customer_credit_entries (
    customer_id,
    transaction_date,
    transaction_type,
    reference_no,
    description,
    debit_amount,
    credit_amount,
    remarks,
    details,
    created_by
  )
  VALUES (
    p_customer_id,
    COALESCE(p_transaction_date, CURRENT_DATE),
    normalized_type,
    COALESCE(TRIM(p_reference_no), ''),
    COALESCE(NULLIF(TRIM(p_description), ''), INITCAP(REPLACE(LOWER(normalized_type), '_', ' '))),
    debit_value,
    credit_value,
    COALESCE(p_remarks, ''),
    COALESCE(p_details, '{}'::jsonb),
    auth.uid()
  )
  RETURNING * INTO entry_row;

  RETURN entry_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.void_customer_credit_entry(
  p_entry_id uuid,
  p_reason text DEFAULT ''
)
RETURNS public.customer_credit_entries
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  entry_row public.customer_credit_entries%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_ADJUST') OR public.has_activity('CUSTOMER_CREDIT_ADJUST')) THEN
    RAISE EXCEPTION 'Not authorized to void customer credit entries.';
  END IF;

  SELECT *
  INTO entry_row
  FROM public.customer_credit_entries selected_entry
  WHERE selected_entry.id = p_entry_id
    AND selected_entry.status = 'ACTIVE'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active customer credit entry not found.';
  END IF;

  IF entry_row.source_table IS NOT NULL THEN
    RAISE EXCEPTION 'Customer credit deductions from daily transactions must be changed from the source transaction.';
  END IF;

  IF entry_row.credit_amount > 0 THEN
    PERFORM pg_advisory_xact_lock(public.customer_credit_lock_key(entry_row.customer_id));
  END IF;

  UPDATE public.customer_credit_entries updated_entry
  SET status = 'VOIDED',
      remarks = TRIM(CONCAT_WS(' ', updated_entry.remarks, NULLIF('Void reason: ' || COALESCE(p_reason, ''), 'Void reason: '))),
      voided_by = auth.uid(),
      voided_at = now()
  WHERE updated_entry.id = p_entry_id
  RETURNING * INTO entry_row;

  RETURN entry_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.sync_customer_credit_from_transaction()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  credit_payment_amount numeric := 0;
  description_text text := '';
BEGIN
  IF TG_OP = 'DELETE' THEN
    UPDATE public.customer_credit_entries credit_entry
    SET status = 'VOIDED',
        remarks = TRIM(CONCAT_WS(' ', credit_entry.remarks, 'Source transaction deleted.')),
        voided_by = auth.uid(),
        voided_at = now()
    WHERE credit_entry.source_table = 'transactions'
      AND credit_entry.source_id = OLD.id
      AND credit_entry.transaction_type = 'PURCHASE_DEDUCTION'
      AND credit_entry.status = 'ACTIVE';
    RETURN OLD;
  END IF;

  credit_payment_amount := public.get_transaction_customer_credit_amount(
    NEW.payment_mode,
    NEW.total_amount,
    COALESCE(NEW.split_payment_details, '[]'::jsonb)
  );

  IF credit_payment_amount <= 0 THEN
    UPDATE public.customer_credit_entries credit_entry
    SET status = 'VOIDED',
        remarks = TRIM(CONCAT_WS(' ', credit_entry.remarks, 'Source transaction no longer uses customer credit.')),
        voided_by = auth.uid(),
        voided_at = now()
    WHERE credit_entry.source_table = 'transactions'
      AND credit_entry.source_id = NEW.id
      AND credit_entry.transaction_type = 'PURCHASE_DEDUCTION'
      AND credit_entry.status = 'ACTIVE';
    RETURN NEW;
  END IF;

  IF NEW.customer_id IS NULL THEN
    RAISE EXCEPTION 'Customer is required for customer credit payment.';
  END IF;

  PERFORM pg_advisory_xact_lock(public.customer_credit_lock_key(NEW.customer_id));


  description_text := CONCAT_WS(' ', 'Daily transaction', NULLIF(NEW.dr_number, ''), '-', COALESCE(NULLIF(NEW.material_type, ''), 'Product purchase'));

  INSERT INTO public.customer_credit_entries (
    customer_id,
    transaction_date,
    transaction_type,
    reference_no,
    description,
    debit_amount,
    credit_amount,
    source_table,
    source_id,
    remarks,
    details,
    created_by
  )
  VALUES (
    NEW.customer_id,
    NEW.transaction_date,
    'PURCHASE_DEDUCTION',
    COALESCE(NULLIF(NEW.dr_number, ''), NEW.id::text),
    description_text,
    ROUND(credit_payment_amount, 2),
    0,
    'transactions',
    NEW.id,
    '',
    jsonb_build_object(
      'payment_mode', NEW.payment_mode,
      'split_payment_details', COALESCE(NEW.split_payment_details, '[]'::jsonb),
      'transaction_total', NEW.total_amount,
      'material_type', NEW.material_type,
      'truck_id', NEW.truck_id
    ),
    auth.uid()
  )
  ON CONFLICT (source_table, source_id, transaction_type)
    WHERE status = 'ACTIVE' AND source_table IS NOT NULL AND source_id IS NOT NULL
  DO UPDATE SET
    customer_id = EXCLUDED.customer_id,
    transaction_date = EXCLUDED.transaction_date,
    reference_no = EXCLUDED.reference_no,
    description = EXCLUDED.description,
    debit_amount = EXCLUDED.debit_amount,
    credit_amount = EXCLUDED.credit_amount,
    details = EXCLUDED.details,
    updated_at = now();

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.settle_receivable_with_customer_credit(
  p_transaction_id uuid,
  p_settlement_date date DEFAULT CURRENT_DATE,
  p_remarks text DEFAULT ''
)
RETURNS public.customer_credit_settlements
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  tx_row public.transactions%ROWTYPE;
  settlement_row public.customer_credit_settlements%ROWTYPE;
  amount_due numeric := 0;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT') OR public.has_activity('CUSTOMER_CREDIT_ADJUST') OR public.has_activity('HAULER_OFFSET_LEDGER_ADJUST')) THEN
    RAISE EXCEPTION 'Not authorized to settle receivables using customer credit.';
  END IF;

  SELECT * INTO tx_row FROM public.transactions WHERE id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx_row.customer_id IS NULL THEN RAISE EXCEPTION 'Transaction customer is required.'; END IF;
  IF tx_row.status <> 'PENDING' THEN RAISE EXCEPTION 'Only pending receivables can be settled.'; END IF;

  amount_due := public.get_transaction_receivable_amount(tx_row.payment_mode, tx_row.total_amount, tx_row.split_payment_details);
  IF amount_due <= 0 THEN RAISE EXCEPTION 'This transaction has no receivable amount.'; END IF;

  IF EXISTS (SELECT 1 FROM public.customer_credit_settlements WHERE transaction_id = tx_row.id AND status = 'ACTIVE')
    OR EXISTS (SELECT 1 FROM public.receivable_settlements WHERE transaction_id = tx_row.id AND status = 'ACTIVE') THEN
    RAISE EXCEPTION 'This transaction already has an active settlement.';
  END IF;

  PERFORM pg_advisory_xact_lock(public.customer_credit_lock_key(tx_row.customer_id));

  INSERT INTO public.customer_credit_settlements (transaction_id, customer_id, settlement_date, amount, remarks, created_by)
  VALUES (tx_row.id, tx_row.customer_id, COALESCE(p_settlement_date, CURRENT_DATE), amount_due, COALESCE(p_remarks, ''), auth.uid())
  RETURNING * INTO settlement_row;

  INSERT INTO public.customer_credit_entries (
    customer_id, transaction_date, transaction_type, reference_no, description,
    debit_amount, credit_amount, source_table, source_id, remarks, details, created_by
  ) VALUES (
    tx_row.customer_id, settlement_row.settlement_date, 'PURCHASE_DEDUCTION',
    COALESCE(NULLIF(tx_row.dr_number, ''), tx_row.id::text),
    CONCAT_WS(' ', 'Receivable settlement', NULLIF(tx_row.dr_number, ''), '-', COALESCE(NULLIF(tx_row.material_type, ''), 'Product purchase')),
    amount_due, 0, 'customer_credit_settlements', settlement_row.id,
    COALESCE(p_remarks, ''),
    jsonb_build_object('transaction_id', tx_row.id, 'payment_mode', tx_row.payment_mode, 'transaction_total', tx_row.total_amount, 'receivable_amount', amount_due, 'settlement_id', settlement_row.id),
    auth.uid()
  );

  UPDATE public.transactions SET status = 'PAID' WHERE id = tx_row.id;
  RETURN settlement_row;
END;
$$;

COMMIT;
