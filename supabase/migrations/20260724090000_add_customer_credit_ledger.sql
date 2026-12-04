/*
  # Customer Credit Ledger

  Adds customer advance/credit balance support and protects CUSTOMER_CREDIT
  transaction payments from overdrawing a customer's available balance.
*/

ALTER TABLE public.transactions
  DROP CONSTRAINT IF EXISTS transactions_payment_mode_check;

ALTER TABLE public.transactions
  ADD CONSTRAINT transactions_payment_mode_check
  CHECK (payment_mode IN ('CASH', 'P.O', 'OFFSET', 'GCASH', 'BANK_TRANSFER', 'DONATION', 'SPLIT', 'CUSTOMER_CREDIT'));

CREATE TABLE IF NOT EXISTS public.customer_credit_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  transaction_date date NOT NULL DEFAULT CURRENT_DATE,
  transaction_type text NOT NULL CHECK (transaction_type IN ('OPENING_BALANCE', 'ADVANCE_PAYMENT', 'PURCHASE_DEDUCTION', 'ADJUSTMENT', 'REVERSAL')),
  reference_no text NOT NULL DEFAULT '',
  description text NOT NULL DEFAULT '',
  debit_amount numeric NOT NULL DEFAULT 0 CHECK (debit_amount >= 0),
  credit_amount numeric NOT NULL DEFAULT 0 CHECK (credit_amount >= 0),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'VOIDED')),
  source_table text,
  source_id uuid,
  remarks text NOT NULL DEFAULT '',
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  voided_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  voided_at timestamptz,
  CONSTRAINT customer_credit_entries_one_sided_amount CHECK (
    (debit_amount > 0 AND credit_amount = 0)
    OR (credit_amount > 0 AND debit_amount = 0)
  )
);

CREATE INDEX IF NOT EXISTS idx_customer_credit_entries_customer_date
  ON public.customer_credit_entries(customer_id, transaction_date, created_at);

CREATE INDEX IF NOT EXISTS idx_customer_credit_entries_type_status
  ON public.customer_credit_entries(transaction_type, status);

CREATE UNIQUE INDEX IF NOT EXISTS uq_customer_credit_entries_active_source
  ON public.customer_credit_entries(source_table, source_id, transaction_type)
  WHERE status = 'ACTIVE' AND source_table IS NOT NULL AND source_id IS NOT NULL;

ALTER TABLE public.customer_credit_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view customer credit entries" ON public.customer_credit_entries;
CREATE POLICY "Users can view customer credit entries"
  ON public.customer_credit_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
    OR public.has_activity('CUSTOMER_CREDIT_VIEW')
  );

DROP TRIGGER IF EXISTS set_customer_credit_entries_updated_at ON public.customer_credit_entries;
CREATE TRIGGER set_customer_credit_entries_updated_at
BEFORE UPDATE ON public.customer_credit_entries
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_customer_credit_entries ON public.customer_credit_entries;
CREATE TRIGGER audit_customer_credit_entries
AFTER INSERT OR UPDATE OR DELETE ON public.customer_credit_entries
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

CREATE OR REPLACE FUNCTION public.customer_credit_lock_key(p_customer_id uuid)
RETURNS bigint
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT ('x' || substr(md5(p_customer_id::text), 1, 16))::bit(64)::bigint;
$$;

CREATE OR REPLACE FUNCTION public.get_transaction_customer_credit_amount(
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
  credit_amount numeric := 0;
BEGIN
  IF p_payment_mode = 'CUSTOMER_CREDIT' THEN
    RETURN ROUND(COALESCE(p_total_amount, 0), 2);
  END IF;

  IF p_payment_mode = 'SPLIT' THEN
    SELECT COALESCE(SUM(
      CASE
        WHEN jsonb_typeof(item.value) = 'object'
          AND item.value->>'mode' = 'CUSTOMER_CREDIT'
          AND (item.value->>'amount') ~ '^-?[0-9]+(\.[0-9]+)?$'
        THEN (item.value->>'amount')::numeric
        ELSE 0
      END
    ), 0)
    INTO credit_amount
    FROM jsonb_array_elements(
      CASE
        WHEN jsonb_typeof(COALESCE(p_split_payment_details, '[]'::jsonb)) = 'array'
        THEN COALESCE(p_split_payment_details, '[]'::jsonb)
        ELSE '[]'::jsonb
      END
    ) AS item(value);

    RETURN ROUND(credit_amount, 2);
  END IF;

  RETURN 0;
END;
$$;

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
  balance_without_entry numeric := 0;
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
      balance_without_entry := public.get_customer_credit_balance(p_customer_id);
      IF debit_value > balance_without_entry + 0.005 THEN
        RAISE EXCEPTION 'Insufficient customer credit balance. Available: %, required: %.', ROUND(balance_without_entry, 2), debit_value;
      END IF;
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
  balance_after_void numeric := 0;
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
    balance_after_void := public.get_customer_credit_balance(entry_row.customer_id) - entry_row.credit_amount;
    IF balance_after_void < -0.005 THEN
      RAISE EXCEPTION 'Cannot void this credit because it has already been consumed by transactions.';
    END IF;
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
  available_balance numeric := 0;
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

  available_balance := public.get_customer_credit_balance(NEW.customer_id, 'transactions', NEW.id);
  IF credit_payment_amount > available_balance + 0.005 THEN
    RAISE EXCEPTION 'Insufficient customer credit balance. Available: %, required: %.', ROUND(available_balance, 2), ROUND(credit_payment_amount, 2);
  END IF;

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

DROP TRIGGER IF EXISTS sync_customer_credit_from_transaction ON public.transactions;
CREATE TRIGGER sync_customer_credit_from_transaction
AFTER INSERT OR UPDATE OR DELETE ON public.transactions
FOR EACH ROW
EXECUTE FUNCTION public.sync_customer_credit_from_transaction();

CREATE OR REPLACE FUNCTION public.get_customer_credit_ledger(
  p_customer_id uuid,
  p_date_from date,
  p_date_to date
)
RETURNS TABLE (
  row_kind text,
  line_no integer,
  customer_id uuid,
  customer_name text,
  transaction_date date,
  transaction_type text,
  source_module text,
  source_id uuid,
  reference_no text,
  description text,
  debit_amount numeric,
  credit_amount numeric,
  running_balance numeric,
  opening_balance numeric,
  advances numeric,
  purchases numeric,
  adjustments_debit numeric,
  adjustments_credit numeric,
  closing_balance numeric,
  source_payload jsonb,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  range_start date := COALESCE(p_date_from, DATE '1900-01-01');
  range_end date := COALESCE(p_date_to, CURRENT_DATE);
BEGIN
  IF p_customer_id IS NULL THEN
    RAISE EXCEPTION 'Customer is required.';
  END IF;

  IF range_start > range_end THEN
    RAISE EXCEPTION 'Date From cannot be later than Date To.';
  END IF;

  IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW') OR public.has_activity('CUSTOMER_CREDIT_VIEW')) THEN
    RAISE EXCEPTION 'Not authorized to view customer credit ledger.';
  END IF;

  RETURN QUERY
  WITH selected_customer AS (
    SELECT customer_row.id, customer_row.name
    FROM public.customers customer_row
    WHERE customer_row.id = p_customer_id
  ),
  all_entries AS (
    SELECT
      entry.customer_id,
      entry.transaction_date,
      entry.transaction_type,
      COALESCE(entry.source_table, 'customer_credit_entries') AS source_module,
      COALESCE(entry.source_id, entry.id) AS source_id,
      entry.reference_no,
      entry.description,
      entry.debit_amount,
      entry.credit_amount,
      entry.details || jsonb_build_object(
        'remarks', entry.remarks,
        'status', entry.status,
        'created_by', entry.created_by,
        'entry_id', entry.id,
        'source_table', entry.source_table
      ) AS source_payload,
      entry.created_at
    FROM public.customer_credit_entries entry
    WHERE entry.customer_id = p_customer_id
      AND entry.status = 'ACTIVE'
  ),
  opening AS (
    SELECT COALESCE(SUM(all_entries.credit_amount - all_entries.debit_amount), 0) AS balance
    FROM all_entries
    WHERE all_entries.transaction_date < range_start
  ),
  period_entries AS (
    SELECT all_entries.*
    FROM all_entries
    WHERE all_entries.transaction_date BETWEEN range_start AND range_end
  ),
  summary AS (
    SELECT
      opening.balance AS opening_balance,
      COALESCE(SUM(period_entries.credit_amount) FILTER (WHERE period_entries.transaction_type = 'ADVANCE_PAYMENT'), 0) AS advances,
      COALESCE(SUM(period_entries.debit_amount) FILTER (WHERE period_entries.transaction_type = 'PURCHASE_DEDUCTION'), 0) AS purchases,
      COALESCE(SUM(period_entries.debit_amount) FILTER (WHERE period_entries.transaction_type IN ('OPENING_BALANCE', 'ADJUSTMENT', 'REVERSAL')), 0) AS adjustments_debit,
      COALESCE(SUM(period_entries.credit_amount) FILTER (WHERE period_entries.transaction_type IN ('OPENING_BALANCE', 'ADJUSTMENT', 'REVERSAL')), 0) AS adjustments_credit,
      opening.balance + COALESCE(SUM(period_entries.credit_amount - period_entries.debit_amount), 0) AS closing_balance
    FROM opening
    LEFT JOIN period_entries ON true
    GROUP BY opening.balance
  ),
  ordered_entries AS (
    SELECT
      ROW_NUMBER() OVER (ORDER BY period_entries.transaction_date, period_entries.created_at, period_entries.source_module, period_entries.source_id) AS rn,
      period_entries.*,
      summary.opening_balance
        + SUM(period_entries.credit_amount - period_entries.debit_amount) OVER (
            ORDER BY period_entries.transaction_date, period_entries.created_at, period_entries.source_module, period_entries.source_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
          ) AS balance_after
    FROM period_entries
    CROSS JOIN summary
  )
  SELECT *
  FROM (
    SELECT
      'SUMMARY'::text AS row_kind,
      0::integer AS line_no,
      selected_customer.id AS customer_id,
      selected_customer.name AS customer_name,
      NULL::date AS transaction_date,
      NULL::text AS transaction_type,
      NULL::text AS source_module,
      NULL::uuid AS source_id,
      ''::text AS reference_no,
      ''::text AS description,
      0::numeric AS debit_amount,
      0::numeric AS credit_amount,
      summary.closing_balance AS running_balance,
      summary.opening_balance,
      summary.advances,
      summary.purchases,
      summary.adjustments_debit,
      summary.adjustments_credit,
      summary.closing_balance,
      '{}'::jsonb AS source_payload,
      now() AS created_at
    FROM selected_customer
    CROSS JOIN summary

    UNION ALL

    SELECT
      'ENTRY'::text AS row_kind,
      ordered_entries.rn::integer AS line_no,
      selected_customer.id AS customer_id,
      selected_customer.name AS customer_name,
      ordered_entries.transaction_date,
      ordered_entries.transaction_type,
      ordered_entries.source_module,
      ordered_entries.source_id,
      ordered_entries.reference_no,
      ordered_entries.description,
      ordered_entries.debit_amount,
      ordered_entries.credit_amount,
      ordered_entries.balance_after AS running_balance,
      summary.opening_balance,
      summary.advances,
      summary.purchases,
      summary.adjustments_debit,
      summary.adjustments_credit,
      summary.closing_balance,
      ordered_entries.source_payload,
      ordered_entries.created_at
    FROM ordered_entries
    CROSS JOIN selected_customer
    CROSS JOIN summary
  ) AS ledger_output
  ORDER BY ledger_output.line_no;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_transaction_customer_credit_amount(text, numeric, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_credit_balance(uuid, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer_credit_entry(uuid, date, text, text, text, numeric, text, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.void_customer_credit_entry(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_credit_ledger(uuid, date, date) TO authenticated;

DO $$
DECLARE
  target_module_id uuid;
  target_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'CUSTOMER_CREDIT_VIEW',
    'CUSTOMER_CREDIT_ADD',
    'CUSTOMER_CREDIT_ADJUST',
    'CUSTOMER_CREDIT_EXPORT'
  ];
  activity_code text;
  selected_activity_id uuid;
BEGIN
  IF to_regclass('public.sys_module') IS NULL
    OR to_regclass('public.sys_sub_module') IS NULL
    OR to_regclass('public.sys_activity') IS NULL
    OR to_regclass('public.sys_user_group') IS NULL
    OR to_regclass('public.sys_map_user_group_activity') IS NULL THEN
    RETURN;
  END IF;

  SELECT id INTO target_module_id
  FROM public.sys_module
  WHERE code = 'HAULER_OFFSET_LEDGER'
  LIMIT 1;

  IF target_module_id IS NULL THEN
    INSERT INTO public.sys_module (code, name, sort_order, is_active)
    VALUES ('HAULER_OFFSET_LEDGER', 'Offset Ledger', 70, true)
    RETURNING id INTO target_module_id;
  END IF;

  SELECT id INTO target_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'CUSTOMER_CREDIT_LEDGER'
  LIMIT 1;

  IF target_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (target_module_id, 'CUSTOMER_CREDIT_LEDGER', 'Customer Credit Ledger', 'hauler-offset-ledger', 20, true)
    RETURNING id INTO target_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = target_module_id,
        name = 'Customer Credit Ledger',
        nav_section = 'hauler-offset-ledger',
        is_active = true,
        updated_at = now()
    WHERE id = target_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id
    FROM public.sys_activity
    WHERE code = activity_code
    LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        target_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'CUSTOMER_CREDIT_VIEW' THEN 'View Customer Credit Ledger'
          WHEN 'CUSTOMER_CREDIT_ADD' THEN 'Add Customer Credit'
          WHEN 'CUSTOMER_CREDIT_ADJUST' THEN 'Adjust Customer Credit'
          WHEN 'CUSTOMER_CREDIT_EXPORT' THEN 'Export Customer Credit Ledger'
          ELSE activity_code
        END,
        CASE activity_code
          WHEN 'CUSTOMER_CREDIT_VIEW' THEN 'view'
          WHEN 'CUSTOMER_CREDIT_ADD' THEN 'add'
          WHEN 'CUSTOMER_CREDIT_ADJUST' THEN 'adjust'
          WHEN 'CUSTOMER_CREDIT_EXPORT' THEN 'export'
          ELSE 'manage'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = target_sub_module_id,
          is_active = true,
          updated_at = now()
      WHERE id = selected_activity_id;
    END IF;
  END LOOP;

  SELECT id INTO manager_group_id
  FROM public.sys_user_group
  WHERE code = 'manager'
  LIMIT 1;

  IF manager_group_id IS NOT NULL THEN
    FOR selected_activity_id IN SELECT id FROM public.sys_activity WHERE code = ANY(activity_codes) LOOP
      INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
      SELECT manager_group_id, selected_activity_id, true
      WHERE NOT EXISTS (
        SELECT 1
        FROM public.sys_map_user_group_activity mapping
        WHERE mapping.user_group_id = manager_group_id
          AND mapping.activity_id = selected_activity_id
      );
    END LOOP;
  END IF;
END;
$$;
