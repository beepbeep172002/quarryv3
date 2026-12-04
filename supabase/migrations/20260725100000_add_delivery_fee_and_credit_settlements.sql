/*
  # Delivery Fee and Customer Credit Settlements

  Adds delivery_fee as an excluded sales fee, and adds an audit-safe settlement
  workflow for paying pending P.O/OFFSET receivables using customer credit.
*/

ALTER TABLE public.transactions
  ADD COLUMN IF NOT EXISTS delivery_fee numeric NOT NULL DEFAULT 0 CHECK (delivery_fee >= 0);

ALTER TABLE public.transactions
  DROP COLUMN IF EXISTS total_amount;

ALTER TABLE public.transactions
  ADD COLUMN total_amount numeric GENERATED ALWAYS AS (
    ROUND(ROUND((length_cm * width_cm * height_cm) / 1000000.0, 2) * unit_price, 2)
    + dr_capitol
    + delivery_fee
    + passway
    + kulot
  ) STORED;

CREATE INDEX IF NOT EXISTS idx_transactions_receivable_lookup
  ON public.transactions(customer_id, status, payment_mode, transaction_date);

CREATE TABLE IF NOT EXISTS public.customer_credit_settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  transaction_id uuid NOT NULL REFERENCES public.transactions(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  settlement_date date NOT NULL DEFAULT CURRENT_DATE,
  amount numeric NOT NULL CHECK (amount > 0),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'VOIDED')),
  remarks text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  voided_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  voided_at timestamptz
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_customer_credit_settlements_active_transaction
  ON public.customer_credit_settlements(transaction_id)
  WHERE status = 'ACTIVE';

CREATE INDEX IF NOT EXISTS idx_customer_credit_settlements_customer_date
  ON public.customer_credit_settlements(customer_id, settlement_date, created_at);

ALTER TABLE public.customer_credit_settlements ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view customer credit settlements" ON public.customer_credit_settlements;
CREATE POLICY "Users can view customer credit settlements"
  ON public.customer_credit_settlements FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('ACCOUNTS_RECEIVABLE_VIEW')
    OR public.has_activity('CUSTOMER_CREDIT_VIEW')
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
  );

DROP TRIGGER IF EXISTS set_customer_credit_settlements_updated_at ON public.customer_credit_settlements;
CREATE TRIGGER set_customer_credit_settlements_updated_at
BEFORE UPDATE ON public.customer_credit_settlements
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_customer_credit_settlements ON public.customer_credit_settlements;
CREATE TRIGGER audit_customer_credit_settlements
AFTER INSERT OR UPDATE OR DELETE ON public.customer_credit_settlements
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();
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
  available_balance numeric := 0;
BEGIN
  IF NOT (
    public.is_manager()
    OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')
    OR public.has_activity('CUSTOMER_CREDIT_ADJUST')
    OR public.has_activity('HAULER_OFFSET_LEDGER_ADJUST')
  ) THEN
    RAISE EXCEPTION 'Not authorized to settle receivables using customer credit.';
  END IF;

  SELECT *
  INTO tx_row
  FROM public.transactions selected_transaction
  WHERE selected_transaction.id = p_transaction_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Transaction not found.';
  END IF;

  IF tx_row.customer_id IS NULL THEN
    RAISE EXCEPTION 'Transaction customer is required.';
  END IF;

  IF tx_row.status <> 'PENDING' THEN
    RAISE EXCEPTION 'Only pending receivables can be settled.';
  END IF;

  IF tx_row.payment_mode NOT IN ('P.O', 'OFFSET') THEN
    RAISE EXCEPTION 'Only pending P.O or OFFSET transactions can be settled using customer credit.';
  END IF;

  IF COALESCE(tx_row.total_amount, 0) <= 0 THEN
    RAISE EXCEPTION 'Transaction amount must be greater than zero.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.customer_credit_settlements existing_settlement
    WHERE existing_settlement.transaction_id = tx_row.id
      AND existing_settlement.status = 'ACTIVE'
  ) THEN
    RAISE EXCEPTION 'This transaction already has an active customer credit settlement.';
  END IF;

  PERFORM pg_advisory_xact_lock(public.customer_credit_lock_key(tx_row.customer_id));

  available_balance := public.get_customer_credit_balance(tx_row.customer_id);
  IF tx_row.total_amount > available_balance + 0.005 THEN
    RAISE EXCEPTION 'Insufficient customer credit balance. Available: %, required: %.', ROUND(available_balance, 2), ROUND(tx_row.total_amount, 2);
  END IF;

  INSERT INTO public.customer_credit_settlements (
    transaction_id,
    customer_id,
    settlement_date,
    amount,
    remarks,
    created_by
  )
  VALUES (
    tx_row.id,
    tx_row.customer_id,
    COALESCE(p_settlement_date, CURRENT_DATE),
    ROUND(tx_row.total_amount, 2),
    COALESCE(p_remarks, ''),
    auth.uid()
  )
  RETURNING * INTO settlement_row;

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
    tx_row.customer_id,
    settlement_row.settlement_date,
    'PURCHASE_DEDUCTION',
    COALESCE(NULLIF(tx_row.dr_number, ''), tx_row.id::text),
    CONCAT_WS(' ', 'Receivable settlement', NULLIF(tx_row.dr_number, ''), '-', COALESCE(NULLIF(tx_row.material_type, ''), 'Product purchase')),
    settlement_row.amount,
    0,
    'customer_credit_settlements',
    settlement_row.id,
    COALESCE(p_remarks, ''),
    jsonb_build_object(
      'transaction_id', tx_row.id,
      'payment_mode', tx_row.payment_mode,
      'transaction_total', tx_row.total_amount,
      'material_type', tx_row.material_type,
      'truck_id', tx_row.truck_id,
      'settlement_id', settlement_row.id
    ),
    auth.uid()
  );

  UPDATE public.transactions updated_transaction
  SET status = 'PAID'
  WHERE updated_transaction.id = tx_row.id;

  RETURN settlement_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.settle_receivable_with_customer_credit(uuid, date, text) TO authenticated;
