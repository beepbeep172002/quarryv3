/*
  # Phase 2 hardening

  Aligns database authorization with Access Control, secures transaction
  attachments, adds auditable receivable settlements (including split payment
  receivables), prevents new duplicate DR numbers, and links fuel purchases to
  the Expenses ledger without changing historical records automatically.
*/

-- ---------------------------------------------------------------------------
-- Permission-aligned RLS for shared Phase 2 data
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "Authenticated users can view customers" ON public.customers;
CREATE POLICY "Authorized users can view customers"
  ON public.customers FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('CUSTOMERS_VIEW')
    OR public.has_activity('CUSTOMERS_ADD')
    OR public.has_activity('CUSTOMERS_EDIT')
    OR public.has_activity('CUSTOMERS_DELETE')
    OR public.has_activity('DAILY_LEDGER_VIEW')
    OR public.has_activity('DAILY_LEDGER_ADD')
    OR public.has_activity('DAILY_LEDGER_EDIT')
    OR public.has_activity('ACCOUNTS_RECEIVABLE_VIEW')
    OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')
    OR public.has_activity('REPORTS_VIEW')
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
    OR public.has_activity('CUSTOMER_CREDIT_VIEW')
  );

DROP POLICY IF EXISTS "Managers can insert customers" ON public.customers;
CREATE POLICY "Authorized users can insert customers"
  ON public.customers FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('CUSTOMERS_ADD'));

DROP POLICY IF EXISTS "Managers can update customers" ON public.customers;
CREATE POLICY "Authorized users can update customers"
  ON public.customers FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('CUSTOMERS_EDIT'))
  WITH CHECK (public.is_manager() OR public.has_activity('CUSTOMERS_EDIT'));

DROP POLICY IF EXISTS "Managers can delete customers" ON public.customers;
CREATE POLICY "Authorized users can delete customers"
  ON public.customers FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('CUSTOMERS_DELETE'));

DROP POLICY IF EXISTS "Authenticated users can view trucks" ON public.trucks;
CREATE POLICY "Authorized users can view trucks"
  ON public.trucks FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('TRUCKS_VIEW')
    OR public.has_activity('TRUCKS_ADD')
    OR public.has_activity('TRUCKS_EDIT')
    OR public.has_activity('TRUCKS_DELETE')
    OR public.has_activity('DAILY_LEDGER_VIEW')
    OR public.has_activity('DAILY_LEDGER_ADD')
    OR public.has_activity('DAILY_LEDGER_EDIT')
    OR public.has_activity('REPORTS_VIEW')
    OR public.has_activity('FUEL_VIEW')
    OR public.has_activity('FUEL_ISSUANCE_ADD')
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
  );

DROP POLICY IF EXISTS "Managers can insert trucks" ON public.trucks;
CREATE POLICY "Authorized users can insert trucks"
  ON public.trucks FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('TRUCKS_ADD'));

DROP POLICY IF EXISTS "Managers can update trucks" ON public.trucks;
CREATE POLICY "Authorized users can update trucks"
  ON public.trucks FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('TRUCKS_EDIT'))
  WITH CHECK (public.is_manager() OR public.has_activity('TRUCKS_EDIT'));

DROP POLICY IF EXISTS "Managers can delete trucks" ON public.trucks;
CREATE POLICY "Authorized users can delete trucks"
  ON public.trucks FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('TRUCKS_DELETE'));

DROP POLICY IF EXISTS "Authenticated users can view pricing" ON public.pricing;
CREATE POLICY "Authorized users can view pricing"
  ON public.pricing FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('PRICING_VIEW')
    OR public.has_activity('PRICING_ADD')
    OR public.has_activity('PRICING_EDIT')
    OR public.has_activity('PRICING_DELETE')
    OR public.has_activity('DAILY_LEDGER_ADD')
    OR public.has_activity('DAILY_LEDGER_EDIT')
  );

DROP POLICY IF EXISTS "Managers can insert pricing" ON public.pricing;
CREATE POLICY "Authorized users can insert pricing"
  ON public.pricing FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('PRICING_ADD'));

DROP POLICY IF EXISTS "Managers can update pricing" ON public.pricing;
CREATE POLICY "Authorized users can update pricing"
  ON public.pricing FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('PRICING_EDIT'))
  WITH CHECK (public.is_manager() OR public.has_activity('PRICING_EDIT'));

DROP POLICY IF EXISTS "Managers can delete pricing" ON public.pricing;
CREATE POLICY "Authorized users can delete pricing"
  ON public.pricing FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('PRICING_DELETE'));

DROP POLICY IF EXISTS "Authenticated users can view expenses" ON public.expenses;
CREATE POLICY "Authorized users can view expenses"
  ON public.expenses FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('EXPENSES_VIEW')
    OR public.has_activity('EXPENSES_ADD')
    OR public.has_activity('EXPENSES_EDIT')
    OR public.has_activity('EXPENSES_DELETE')
    OR public.has_activity('REPORTS_VIEW')
    OR public.has_activity('DASHBOARD_VIEW')
  );

DROP POLICY IF EXISTS "Managers can create expenses" ON public.expenses;
CREATE POLICY "Authorized users can create expenses"
  ON public.expenses FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('EXPENSES_ADD'));

DROP POLICY IF EXISTS "Managers can update expenses" ON public.expenses;
CREATE POLICY "Authorized users can update expenses"
  ON public.expenses FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('EXPENSES_EDIT'))
  WITH CHECK (public.is_manager() OR public.has_activity('EXPENSES_EDIT'));

DROP POLICY IF EXISTS "Managers can delete expenses" ON public.expenses;
CREATE POLICY "Authorized users can delete expenses"
  ON public.expenses FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('EXPENSES_DELETE'));

DROP POLICY IF EXISTS "Users can view expense categories" ON public.expense_categories;
CREATE POLICY "Authorized users can view expense categories"
  ON public.expense_categories FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('EXPENSES_VIEW')
    OR public.has_activity('EXPENSES_ADD')
    OR public.has_activity('EXPENSES_EDIT')
    OR public.has_activity('REPORTS_VIEW')
    OR public.has_activity('DASHBOARD_VIEW')
    OR public.has_activity('FUEL_PURCHASE_ADD')
  );

DROP POLICY IF EXISTS "Managers can create expense categories" ON public.expense_categories;
CREATE POLICY "Authorized users can create expense categories"
  ON public.expense_categories FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('EXPENSES_ADD'));

DROP POLICY IF EXISTS "Managers can update expense categories" ON public.expense_categories;
CREATE POLICY "Authorized users can update expense categories"
  ON public.expense_categories FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('EXPENSES_EDIT'))
  WITH CHECK (public.is_manager() OR public.has_activity('EXPENSES_EDIT'));

DROP POLICY IF EXISTS "Managers can delete expense categories" ON public.expense_categories;
CREATE POLICY "Authorized users can delete expense categories"
  ON public.expense_categories FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('EXPENSES_DELETE'));

DROP POLICY IF EXISTS "Authenticated users can view transactions" ON public.transactions;
CREATE POLICY "Authorized users can view transactions"
  ON public.transactions FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('DAILY_LEDGER_VIEW')
    OR public.has_activity('DAILY_LEDGER_ADD')
    OR public.has_activity('DAILY_LEDGER_EDIT')
    OR public.has_activity('DAILY_LEDGER_DELETE')
    OR public.has_activity('DASHBOARD_VIEW')
    OR public.has_activity('ACCOUNTS_RECEIVABLE_VIEW')
    OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')
    OR public.has_activity('REPORTS_VIEW')
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
    OR public.has_activity('CUSTOMER_CREDIT_VIEW')
  );

DROP POLICY IF EXISTS "Users can view customer credit entries" ON public.customer_credit_entries;
CREATE POLICY "Authorized users can view customer credit entries"
  ON public.customer_credit_entries FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
    OR public.has_activity('CUSTOMER_CREDIT_VIEW')
    OR public.has_activity('CUSTOMER_CREDIT_ADD')
    OR public.has_activity('CUSTOMER_CREDIT_ADJUST')
    OR public.has_activity('ACCOUNTS_RECEIVABLE_VIEW')
    OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')
  );

-- Fuel reads previously allowed every app user. Keep shared lookup access only
-- where needed and otherwise require an explicit fuel activity.
DROP POLICY IF EXISTS "App users can view fuel branches" ON public.fuel_branches;
CREATE POLICY "Authorized users can view fuel branches"
  ON public.fuel_branches FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('FUEL_VIEW')
    OR public.has_activity('FUEL_PURCHASE_ADD')
    OR public.has_activity('FUEL_ISSUANCE_ADD')
    OR public.has_activity('FUEL_ADJUST')
    OR public.has_activity('FUEL_EXPORT')
    OR public.has_activity('FUEL_EQUIPMENT_MANAGE')
  );

DROP POLICY IF EXISTS "App users can view fuel inventory state" ON public.fuel_inventory_state;
CREATE POLICY "Authorized users can view fuel inventory state"
  ON public.fuel_inventory_state FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_PURCHASE_ADD') OR public.has_activity('FUEL_ISSUANCE_ADD') OR public.has_activity('FUEL_ADJUST'));

DROP POLICY IF EXISTS "App users can view fuel purchases" ON public.fuel_purchases;
CREATE POLICY "Authorized users can view fuel purchases"
  ON public.fuel_purchases FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_PURCHASE_ADD') OR public.has_activity('FUEL_EXPORT'));

DROP POLICY IF EXISTS "App users can view fuel issuances" ON public.fuel_issuances;
CREATE POLICY "Authorized users can view fuel issuances"
  ON public.fuel_issuances FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_ISSUANCE_ADD') OR public.has_activity('FUEL_EXPORT') OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW'));

DROP POLICY IF EXISTS "App users can view fuel ledger" ON public.fuel_inventory_ledger;
CREATE POLICY "Authorized users can view fuel ledger"
  ON public.fuel_inventory_ledger FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_ADJUST') OR public.has_activity('FUEL_EXPORT'));

-- Storage authorization follows the Daily Ledger activity matrix.
DROP POLICY IF EXISTS "Authenticated can view transaction attachments" ON storage.objects;
CREATE POLICY "Authorized users can view transaction attachments"
  ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'transaction-attachments'
    AND (public.is_manager() OR public.has_activity('DAILY_LEDGER_VIEW') OR public.has_activity('DAILY_LEDGER_EDIT'))
  );

DROP POLICY IF EXISTS "Authenticated can upload transaction attachments" ON storage.objects;
CREATE POLICY "Authorized users can upload transaction attachments"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'transaction-attachments'
    AND (public.is_manager() OR public.has_activity('DAILY_LEDGER_UPLOAD'))
  );

DROP POLICY IF EXISTS "Authenticated can update transaction attachments" ON storage.objects;
CREATE POLICY "Authorized users can update transaction attachments"
  ON storage.objects FOR UPDATE TO authenticated
  USING (bucket_id = 'transaction-attachments' AND (public.is_manager() OR public.has_activity('DAILY_LEDGER_UPLOAD') OR public.has_activity('DAILY_LEDGER_EDIT')))
  WITH CHECK (bucket_id = 'transaction-attachments' AND (public.is_manager() OR public.has_activity('DAILY_LEDGER_UPLOAD') OR public.has_activity('DAILY_LEDGER_EDIT')));

DROP POLICY IF EXISTS "Authenticated can delete transaction attachments" ON storage.objects;
CREATE POLICY "Authorized users can delete transaction attachments"
  ON storage.objects FOR DELETE TO authenticated
  USING (bucket_id = 'transaction-attachments' AND (public.is_manager() OR public.has_activity('DAILY_LEDGER_UPLOAD') OR public.has_activity('DAILY_LEDGER_EDIT') OR public.has_activity('DAILY_LEDGER_DELETE')));

-- ---------------------------------------------------------------------------
-- Transaction integrity and receivable calculation
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_transaction_receivable_amount(
  p_payment_mode text,
  p_total_amount numeric,
  p_split_payment_details jsonb DEFAULT '[]'::jsonb
)
RETURNS numeric
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public
AS $$
DECLARE
  receivable_amount numeric := 0;
BEGIN
  IF p_payment_mode IN ('P.O', 'OFFSET') THEN
    RETURN ROUND(COALESCE(p_total_amount, 0), 2);
  END IF;

  IF p_payment_mode = 'SPLIT' THEN
    SELECT COALESCE(SUM(
      CASE
        WHEN jsonb_typeof(item.value) = 'object'
          AND item.value->>'mode' IN ('P.O', 'OFFSET')
          AND (item.value->>'amount') ~ '^[0-9]+(\.[0-9]+)?$'
        THEN (item.value->>'amount')::numeric
        ELSE 0
      END
    ), 0)
    INTO receivable_amount
    FROM jsonb_array_elements(
      CASE WHEN jsonb_typeof(COALESCE(p_split_payment_details, '[]'::jsonb)) = 'array'
        THEN COALESCE(p_split_payment_details, '[]'::jsonb)
        ELSE '[]'::jsonb
      END
    ) item(value);
  END IF;

  RETURN ROUND(receivable_amount, 2);
END;
$$;

CREATE OR REPLACE FUNCTION public.prevent_duplicate_transaction_dr()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NULLIF(TRIM(NEW.dr_number), '') IS NULL THEN
    RETURN NEW;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.transactions existing_transaction
    WHERE lower(trim(existing_transaction.dr_number)) = lower(trim(NEW.dr_number))
      AND existing_transaction.id <> NEW.id
  ) THEN
    RAISE EXCEPTION 'DR number % already exists.', TRIM(NEW.dr_number);
  END IF;

  NEW.dr_number := TRIM(NEW.dr_number);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS prevent_duplicate_transaction_dr ON public.transactions;
CREATE TRIGGER prevent_duplicate_transaction_dr
BEFORE INSERT OR UPDATE OF dr_number ON public.transactions
FOR EACH ROW EXECUTE FUNCTION public.prevent_duplicate_transaction_dr();

CREATE TABLE IF NOT EXISTS public.receivable_settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  transaction_id uuid NOT NULL REFERENCES public.transactions(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  settlement_date date NOT NULL DEFAULT CURRENT_DATE,
  amount numeric NOT NULL CHECK (amount > 0),
  payment_method text NOT NULL CHECK (payment_method IN ('CASH', 'GCASH', 'BANK_TRANSFER', 'CHECK', 'OTHER')),
  reference_no text NOT NULL DEFAULT '',
  remarks text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'VOIDED')),
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  voided_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  voided_at timestamptz,
  void_reason text NOT NULL DEFAULT ''
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_receivable_settlements_active_transaction
  ON public.receivable_settlements(transaction_id) WHERE status = 'ACTIVE';
CREATE INDEX IF NOT EXISTS idx_receivable_settlements_date
  ON public.receivable_settlements(settlement_date DESC, created_at DESC);

ALTER TABLE public.receivable_settlements ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authorized users can view receivable settlements"
  ON public.receivable_settlements FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('ACCOUNTS_RECEIVABLE_VIEW') OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT'));

DROP TRIGGER IF EXISTS set_receivable_settlements_updated_at ON public.receivable_settlements;
CREATE TRIGGER set_receivable_settlements_updated_at
BEFORE UPDATE ON public.receivable_settlements
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_receivable_settlements ON public.receivable_settlements;
CREATE TRIGGER audit_receivable_settlements
AFTER INSERT OR UPDATE OR DELETE ON public.receivable_settlements
FOR EACH ROW EXECUTE FUNCTION public.record_audit_log();

CREATE OR REPLACE FUNCTION public.enforce_transaction_receivable_status()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  receivable_amount numeric;
  computed_total numeric;
  has_active_settlement boolean := false;
BEGIN
  -- total_amount is generated after BEFORE triggers, so calculate the same value
  -- from its source columns here.
  computed_total := ROUND(ROUND((NEW.length_cm * NEW.width_cm * NEW.height_cm) / 1000000.0, 2) * NEW.unit_price, 2)
    + NEW.dr_capitol + NEW.delivery_fee + NEW.passway + NEW.kulot;
  receivable_amount := public.get_transaction_receivable_amount(NEW.payment_mode, computed_total, NEW.split_payment_details);

  IF TG_OP = 'UPDATE' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.receivable_settlements settlement
      WHERE settlement.transaction_id = NEW.id AND settlement.status = 'ACTIVE'
      UNION ALL
      SELECT 1 FROM public.customer_credit_settlements settlement
      WHERE settlement.transaction_id = NEW.id AND settlement.status = 'ACTIVE'
    ) INTO has_active_settlement;

    IF has_active_settlement AND (
      NEW.payment_mode IS DISTINCT FROM OLD.payment_mode
      OR NEW.split_payment_details IS DISTINCT FROM OLD.split_payment_details
      OR NEW.customer_id IS DISTINCT FROM OLD.customer_id
      OR NEW.length_cm IS DISTINCT FROM OLD.length_cm
      OR NEW.width_cm IS DISTINCT FROM OLD.width_cm
      OR NEW.height_cm IS DISTINCT FROM OLD.height_cm
      OR NEW.unit_price IS DISTINCT FROM OLD.unit_price
      OR NEW.dr_capitol IS DISTINCT FROM OLD.dr_capitol
      OR NEW.delivery_fee IS DISTINCT FROM OLD.delivery_fee
      OR NEW.passway IS DISTINCT FROM OLD.passway
      OR NEW.kulot IS DISTINCT FROM OLD.kulot
    ) THEN
      RAISE EXCEPTION 'Void the active receivable settlement before changing payment or amount details.';
    END IF;

    IF OLD.status = 'PENDING' AND NEW.status = 'PAID' AND receivable_amount > 0 AND NOT has_active_settlement THEN
      RAISE EXCEPTION 'Use the Accounts Receivable settlement workflow to mark this transaction paid.';
    END IF;

    IF OLD.status = 'PAID' AND NEW.status = 'PENDING' AND has_active_settlement THEN
      RAISE EXCEPTION 'Void the active receivable settlement before reopening this transaction.';
    END IF;

    IF NEW.payment_mode IS DISTINCT FROM OLD.payment_mode
      OR NEW.split_payment_details IS DISTINCT FROM OLD.split_payment_details
      OR NEW.length_cm IS DISTINCT FROM OLD.length_cm
      OR NEW.width_cm IS DISTINCT FROM OLD.width_cm
      OR NEW.height_cm IS DISTINCT FROM OLD.height_cm
      OR NEW.unit_price IS DISTINCT FROM OLD.unit_price
      OR NEW.dr_capitol IS DISTINCT FROM OLD.dr_capitol
      OR NEW.delivery_fee IS DISTINCT FROM OLD.delivery_fee
      OR NEW.passway IS DISTINCT FROM OLD.passway
      OR NEW.kulot IS DISTINCT FROM OLD.kulot THEN
      NEW.status := CASE WHEN receivable_amount > 0 THEN 'PENDING' ELSE 'PAID' END;
    END IF;
  ELSE
    NEW.status := CASE WHEN receivable_amount > 0 THEN 'PENDING' ELSE 'PAID' END;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS enforce_transaction_receivable_status ON public.transactions;
CREATE TRIGGER enforce_transaction_receivable_status
BEFORE INSERT OR UPDATE ON public.transactions
FOR EACH ROW EXECUTE FUNCTION public.enforce_transaction_receivable_status();

-- Correct historical split rows that have no receivable component. Rows with a
-- P.O/OFFSET component remain in their existing state for manual reconciliation.
UPDATE public.transactions
SET status = 'PAID'
WHERE payment_mode = 'SPLIT'
  AND public.get_transaction_receivable_amount(payment_mode, total_amount, split_payment_details) = 0
  AND status = 'PENDING';

CREATE OR REPLACE FUNCTION public.settle_receivable(
  p_transaction_id uuid,
  p_settlement_date date DEFAULT CURRENT_DATE,
  p_payment_method text DEFAULT 'CASH',
  p_reference_no text DEFAULT '',
  p_remarks text DEFAULT ''
)
RETURNS public.receivable_settlements
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  tx_row public.transactions%ROWTYPE;
  settlement_row public.receivable_settlements%ROWTYPE;
  amount_due numeric;
  normalized_method text := UPPER(TRIM(COALESCE(p_payment_method, '')));
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')) THEN
    RAISE EXCEPTION 'Not authorized to settle receivables.';
  END IF;

  IF normalized_method NOT IN ('CASH', 'GCASH', 'BANK_TRANSFER', 'CHECK', 'OTHER') THEN
    RAISE EXCEPTION 'Unsupported settlement method.';
  END IF;

  SELECT * INTO tx_row FROM public.transactions WHERE id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found.'; END IF;
  IF tx_row.status <> 'PENDING' THEN RAISE EXCEPTION 'Only pending receivables can be settled.'; END IF;
  IF tx_row.customer_id IS NULL THEN RAISE EXCEPTION 'Transaction customer is required.'; END IF;

  amount_due := public.get_transaction_receivable_amount(tx_row.payment_mode, tx_row.total_amount, tx_row.split_payment_details);
  IF amount_due <= 0 THEN RAISE EXCEPTION 'This transaction has no receivable amount.'; END IF;

  IF EXISTS (SELECT 1 FROM public.customer_credit_settlements WHERE transaction_id = tx_row.id AND status = 'ACTIVE')
    OR EXISTS (SELECT 1 FROM public.receivable_settlements WHERE transaction_id = tx_row.id AND status = 'ACTIVE') THEN
    RAISE EXCEPTION 'This transaction already has an active settlement.';
  END IF;

  INSERT INTO public.receivable_settlements (
    transaction_id, customer_id, settlement_date, amount, payment_method,
    reference_no, remarks, created_by
  ) VALUES (
    tx_row.id, tx_row.customer_id, COALESCE(p_settlement_date, CURRENT_DATE),
    amount_due, normalized_method, COALESCE(TRIM(p_reference_no), ''),
    COALESCE(TRIM(p_remarks), ''), auth.uid()
  ) RETURNING * INTO settlement_row;

  UPDATE public.transactions SET status = 'PAID' WHERE id = tx_row.id;
  RETURN settlement_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.void_receivable_settlement(p_settlement_id uuid, p_reason text)
RETURNS public.receivable_settlements
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE settlement_row public.receivable_settlements%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')) THEN
    RAISE EXCEPTION 'Not authorized to void receivable settlements.';
  END IF;
  IF NULLIF(TRIM(COALESCE(p_reason, '')), '') IS NULL THEN RAISE EXCEPTION 'Void reason is required.'; END IF;

  UPDATE public.receivable_settlements
  SET status = 'VOIDED', voided_by = auth.uid(), voided_at = now(), void_reason = TRIM(p_reason)
  WHERE id = p_settlement_id AND status = 'ACTIVE'
  RETURNING * INTO settlement_row;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active settlement not found.'; END IF;

  UPDATE public.transactions SET status = 'PENDING' WHERE id = settlement_row.transaction_id;
  RETURN settlement_row;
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
  available_balance numeric := 0;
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
  available_balance := public.get_customer_credit_balance(tx_row.customer_id);
  IF amount_due > available_balance + 0.005 THEN
    RAISE EXCEPTION 'Insufficient customer credit balance. Available: %, required: %.', ROUND(available_balance, 2), ROUND(amount_due, 2);
  END IF;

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

CREATE OR REPLACE FUNCTION public.void_customer_credit_settlement(p_settlement_id uuid, p_reason text)
RETURNS public.customer_credit_settlements
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE settlement_row public.customer_credit_settlements%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT') OR public.has_activity('CUSTOMER_CREDIT_ADJUST')) THEN
    RAISE EXCEPTION 'Not authorized to void customer credit settlements.';
  END IF;
  IF NULLIF(TRIM(COALESCE(p_reason, '')), '') IS NULL THEN RAISE EXCEPTION 'Void reason is required.'; END IF;

  UPDATE public.customer_credit_settlements
  SET status = 'VOIDED', voided_by = auth.uid(), voided_at = now(), remarks = TRIM(CONCAT_WS(' ', remarks, 'Void reason: ' || TRIM(p_reason)))
  WHERE id = p_settlement_id AND status = 'ACTIVE'
  RETURNING * INTO settlement_row;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active customer credit settlement not found.'; END IF;

  UPDATE public.customer_credit_entries
  SET status = 'VOIDED', voided_by = auth.uid(), voided_at = now(), remarks = TRIM(CONCAT_WS(' ', remarks, 'Settlement voided: ' || TRIM(p_reason)))
  WHERE source_table = 'customer_credit_settlements' AND source_id = settlement_row.id AND status = 'ACTIVE';

  UPDATE public.transactions SET status = 'PENDING' WHERE id = settlement_row.transaction_id;
  RETURN settlement_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_receivable_settlement_history(p_limit integer DEFAULT 50)
RETURNS TABLE (
  settlement_id uuid,
  settlement_kind text,
  transaction_id uuid,
  dr_number text,
  customer_name text,
  settlement_date date,
  amount numeric,
  payment_method text,
  reference_no text,
  remarks text,
  status text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('ACCOUNTS_RECEIVABLE_VIEW') OR public.has_activity('ACCOUNTS_RECEIVABLE_EDIT')) THEN
    RAISE EXCEPTION 'Not authorized to view receivable settlements.';
  END IF;

  RETURN QUERY
  SELECT history.* FROM (
    SELECT s.id, 'EXTERNAL'::text, s.transaction_id, t.dr_number, c.name,
      s.settlement_date, s.amount, s.payment_method, s.reference_no, s.remarks,
      s.status, s.created_at
    FROM public.receivable_settlements s
    JOIN public.transactions t ON t.id = s.transaction_id
    JOIN public.customers c ON c.id = s.customer_id
    UNION ALL
    SELECT s.id, 'CUSTOMER_CREDIT'::text, s.transaction_id, t.dr_number, c.name,
      s.settlement_date, s.amount, 'CUSTOMER_CREDIT'::text, ''::text, s.remarks,
      s.status, s.created_at
    FROM public.customer_credit_settlements s
    JOIN public.transactions t ON t.id = s.transaction_id
    JOIN public.customers c ON c.id = s.customer_id
  ) history
  ORDER BY history.settlement_date DESC, history.created_at DESC
  LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 500);
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_transaction_receivable_amount(text, numeric, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.settle_receivable(uuid, date, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.void_receivable_settlement(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.void_customer_credit_settlement(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_receivable_settlement_history(integer) TO authenticated;

-- ---------------------------------------------------------------------------
-- Fuel purchase to expense reconciliation
-- ---------------------------------------------------------------------------

ALTER TABLE public.expenses
  ADD COLUMN IF NOT EXISTS source_table text,
  ADD COLUMN IF NOT EXISTS source_id uuid;

CREATE UNIQUE INDEX IF NOT EXISTS uq_expenses_source
  ON public.expenses(source_table, source_id)
  WHERE source_table IS NOT NULL AND source_id IS NOT NULL;

ALTER TABLE public.fuel_purchases
  ADD COLUMN IF NOT EXISTS expense_id uuid REFERENCES public.expenses(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.post_fuel_purchase_to_expenses(p_purchase_id uuid)
RETURNS public.fuel_purchases
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  purchase_row public.fuel_purchases%ROWTYPE;
  diesel_category_id uuid;
  linked_expense_id uuid;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_PURCHASE_ADD')) THEN
    RAISE EXCEPTION 'Not authorized to post fuel purchases to expenses.';
  END IF;

  SELECT * INTO purchase_row FROM public.fuel_purchases WHERE id = p_purchase_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fuel purchase not found.'; END IF;
  IF purchase_row.expense_id IS NOT NULL THEN RETURN purchase_row; END IF;

  SELECT id INTO diesel_category_id FROM public.expense_categories WHERE lower(name) = 'diesel' ORDER BY is_default DESC LIMIT 1;
  IF diesel_category_id IS NULL THEN
    INSERT INTO public.expense_categories (name, is_default, "order") VALUES ('Diesel', true, 1) RETURNING id INTO diesel_category_id;
  END IF;

  INSERT INTO public.expenses (expense_date, category_id, amount, payee_supplier, description, liters_counter, source_table, source_id)
  VALUES (
    purchase_row.purchase_date, diesel_category_id, purchase_row.total_amount,
    purchase_row.supplier,
    CONCAT_WS(' ', 'Fuel purchase', NULLIF(purchase_row.reference_no, '')),
    purchase_row.liters, 'fuel_purchases', purchase_row.id
  )
  ON CONFLICT (source_table, source_id) WHERE source_table IS NOT NULL AND source_id IS NOT NULL
  DO UPDATE SET
    expense_date = EXCLUDED.expense_date,
    category_id = EXCLUDED.category_id,
    amount = EXCLUDED.amount,
    payee_supplier = EXCLUDED.payee_supplier,
    description = EXCLUDED.description,
    liters_counter = EXCLUDED.liters_counter
  RETURNING id INTO linked_expense_id;

  UPDATE public.fuel_purchases SET expense_id = linked_expense_id WHERE id = purchase_row.id RETURNING * INTO purchase_row;
  RETURN purchase_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_fuel_purchase(
  p_branch_id uuid,
  p_purchase_date date,
  p_supplier text,
  p_reference_no text,
  p_liters numeric,
  p_unit_cost numeric,
  p_remarks text DEFAULT '',
  p_post_to_expenses boolean DEFAULT true
)
RETURNS public.fuel_purchases
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  state_row public.fuel_inventory_state%ROWTYPE;
  purchase_row public.fuel_purchases%ROWTYPE;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
  movement_value numeric;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_PURCHASE_ADD')) THEN
    RAISE EXCEPTION 'Not authorized to create fuel purchases.';
  END IF;
  IF p_liters <= 0 OR p_unit_cost < 0 THEN RAISE EXCEPTION 'Fuel liters and unit cost are invalid.'; END IF;

  state_row := public.ensure_fuel_state(p_branch_id);
  movement_value := ROUND(p_liters * p_unit_cost, 2);
  next_liters := state_row.current_liters + p_liters;
  next_value := state_row.inventory_value + movement_value;
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

  INSERT INTO public.fuel_purchases (branch_id, purchase_date, supplier, reference_no, liters, unit_cost, total_amount, remarks, created_by)
  VALUES (p_branch_id, COALESCE(p_purchase_date, CURRENT_DATE), TRIM(p_supplier), COALESCE(TRIM(p_reference_no), ''), p_liters, p_unit_cost, movement_value, COALESCE(p_remarks, ''), auth.uid())
  RETURNING * INTO purchase_row;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters, inventory_value = next_value, weighted_average_cost = next_average
  WHERE branch_id = p_branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no,
    description, liters_delta, unit_cost, value_delta, balance_liters_after,
    weighted_average_cost_after, inventory_value_after, created_by
  ) VALUES (
    p_branch_id, purchase_row.purchase_date, 'PURCHASE', 'fuel_purchases', purchase_row.id,
    purchase_row.reference_no, 'Fuel purchase from ' || purchase_row.supplier,
    p_liters, p_unit_cost, movement_value, next_liters, next_average, next_value, auth.uid()
  );

  IF COALESCE(p_post_to_expenses, true) THEN
    purchase_row := public.post_fuel_purchase_to_expenses(purchase_row.id);
  END IF;
  RETURN purchase_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_fuel_expense_reversal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE original_row public.fuel_inventory_ledger%ROWTYPE;
BEGIN
  IF NEW.movement_type <> 'REVERSAL' OR NEW.reversal_of_ledger_id IS NULL THEN RETURN NEW; END IF;
  SELECT * INTO original_row FROM public.fuel_inventory_ledger WHERE id = NEW.reversal_of_ledger_id;
  IF original_row.source_table = 'fuel_purchases' AND original_row.source_id IS NOT NULL THEN
    DELETE FROM public.expenses WHERE source_table = 'fuel_purchases' AND source_id = original_row.source_id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_fuel_expense_reversal ON public.fuel_inventory_ledger;
CREATE TRIGGER guard_fuel_expense_reversal
AFTER INSERT ON public.fuel_inventory_ledger
FOR EACH ROW EXECUTE FUNCTION public.guard_fuel_expense_reversal();

-- Replace manager-only checks in existing inventory adjustment functions with
-- activity-aware checks without changing their calculation logic.
CREATE OR REPLACE FUNCTION public.create_fuel_adjustment(
  p_branch_id uuid,
  p_movement_date date,
  p_liters_delta numeric,
  p_unit_cost numeric,
  p_reference_no text DEFAULT '',
  p_description text DEFAULT '',
  p_is_opening_balance boolean DEFAULT false
)
RETURNS public.fuel_inventory_ledger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  state_row public.fuel_inventory_state%ROWTYPE;
  ledger_row public.fuel_inventory_ledger%ROWTYPE;
  movement_value numeric;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
  movement_kind text;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_ADJUST')) THEN
    RAISE EXCEPTION 'Not authorized to adjust fuel inventory.';
  END IF;
  IF p_liters_delta = 0 THEN RAISE EXCEPTION 'Adjustment liters cannot be zero.'; END IF;

  state_row := public.ensure_fuel_state(p_branch_id);
  movement_value := ROUND(p_liters_delta * GREATEST(p_unit_cost, 0), 2);
  next_liters := state_row.current_liters + p_liters_delta;
  IF next_liters < 0 THEN RAISE EXCEPTION 'Adjustment would create negative fuel inventory.'; END IF;

  next_value := GREATEST(state_row.inventory_value + movement_value, 0);
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;
  movement_kind := CASE WHEN p_is_opening_balance THEN 'OPENING_BALANCE' ELSE 'ADJUSTMENT' END;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters, inventory_value = next_value, weighted_average_cost = next_average
  WHERE branch_id = p_branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no,
    description, liters_delta, unit_cost, value_delta, balance_liters_after,
    weighted_average_cost_after, inventory_value_after, created_by
  ) VALUES (
    p_branch_id, COALESCE(p_movement_date, CURRENT_DATE), movement_kind,
    'fuel_inventory_adjustments', NULL, COALESCE(TRIM(p_reference_no), ''),
    COALESCE(NULLIF(TRIM(p_description), ''), movement_kind), p_liters_delta,
    GREATEST(p_unit_cost, 0), movement_value, next_liters, next_average, next_value, auth.uid()
  ) RETURNING * INTO ledger_row;
  RETURN ledger_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_fuel_movement(p_ledger_id uuid, p_reason text DEFAULT 'Reversal')
RETURNS public.fuel_inventory_ledger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  original_row public.fuel_inventory_ledger%ROWTYPE;
  state_row public.fuel_inventory_state%ROWTYPE;
  ledger_row public.fuel_inventory_ledger%ROWTYPE;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_ADJUST')) THEN
    RAISE EXCEPTION 'Not authorized to reverse fuel movements.';
  END IF;

  SELECT * INTO original_row FROM public.fuel_inventory_ledger WHERE id = p_ledger_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fuel movement not found.'; END IF;
  IF original_row.movement_type = 'REVERSAL' THEN RAISE EXCEPTION 'Reversal movements cannot be reversed.'; END IF;
  IF EXISTS (SELECT 1 FROM public.fuel_inventory_ledger WHERE reversal_of_ledger_id = p_ledger_id) THEN
    RAISE EXCEPTION 'Fuel movement has already been reversed.';
  END IF;

  state_row := public.ensure_fuel_state(original_row.branch_id);
  next_liters := state_row.current_liters - original_row.liters_delta;
  next_value := GREATEST(state_row.inventory_value - original_row.value_delta, 0);
  IF next_liters < 0 THEN RAISE EXCEPTION 'Reversal would create negative fuel inventory.'; END IF;
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters, inventory_value = next_value, weighted_average_cost = next_average
  WHERE branch_id = original_row.branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no,
    description, liters_delta, unit_cost, value_delta, balance_liters_after,
    weighted_average_cost_after, inventory_value_after, reversal_of_ledger_id, created_by
  ) VALUES (
    original_row.branch_id, CURRENT_DATE, 'REVERSAL', 'fuel_inventory_ledger',
    original_row.id, original_row.reference_no,
    COALESCE(NULLIF(TRIM(p_reason), ''), 'Reversal'), -original_row.liters_delta,
    original_row.unit_cost, -original_row.value_delta, next_liters, next_average,
    next_value, original_row.id, auth.uid()
  ) RETURNING * INTO ledger_row;
  RETURN ledger_row;
END;
$$;

REVOKE ALL ON FUNCTION public.ensure_fuel_state(uuid) FROM PUBLIC, anon, authenticated;
DROP FUNCTION IF EXISTS public.create_fuel_purchase(uuid, date, text, text, numeric, numeric, text);
GRANT EXECUTE ON FUNCTION public.create_fuel_purchase(uuid, date, text, text, numeric, numeric, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_fuel_purchase_to_expenses(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_fuel_adjustment(uuid, date, numeric, numeric, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_fuel_movement(uuid, text) TO authenticated;

NOTIFY pgrst, 'reload schema';
