/*
  # Hauler Offset Ledger

  Creates a small manual source table for hauler-only events that do not already
  exist elsewhere, then exposes a unified ledger RPC that combines:
  - manual hauling/opening/cash/adjustment entries
  - product offsets from transactions
  - diesel offsets from fuel issuances
*/

CREATE TABLE IF NOT EXISTS public.hauler_offset_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  hauler_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  transaction_date date NOT NULL DEFAULT CURRENT_DATE,
  transaction_type text NOT NULL CHECK (transaction_type IN ('OPENING_BALANCE', 'HAULING_SERVICE', 'CASH_PAYMENT', 'ADJUSTMENT')),
  reference_no text NOT NULL DEFAULT '',
  description text NOT NULL DEFAULT '',
  debit_amount numeric NOT NULL DEFAULT 0 CHECK (debit_amount >= 0),
  credit_amount numeric NOT NULL DEFAULT 0 CHECK (credit_amount >= 0),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'VOIDED')),
  remarks text NOT NULL DEFAULT '',
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  voided_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  voided_at timestamptz,
  CONSTRAINT hauler_offset_entries_one_sided_amount CHECK (
    (debit_amount > 0 AND credit_amount = 0)
    OR (credit_amount > 0 AND debit_amount = 0)
  )
);

CREATE INDEX IF NOT EXISTS idx_hauler_offset_entries_hauler_date
  ON public.hauler_offset_entries(hauler_id, transaction_date, created_at);

CREATE INDEX IF NOT EXISTS idx_hauler_offset_entries_type_status
  ON public.hauler_offset_entries(transaction_type, status);

CREATE OR REPLACE FUNCTION public.validate_hauler_offset_fuel_issuance()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF LOWER(COALESCE(NEW.category, '')) = 'hauler offset' THEN
    IF NEW.truck_id IS NULL THEN
      RAISE EXCEPTION 'Hauler Offset fuel issuances require a hauler truck.';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.trucks
      WHERE id = NEW.truck_id
        AND is_hauler = true
        AND customer_id IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'Selected truck is not linked to a hauler customer.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS validate_hauler_offset_fuel_issuance ON public.fuel_issuances;
CREATE TRIGGER validate_hauler_offset_fuel_issuance
BEFORE INSERT OR UPDATE OF category, truck_id ON public.fuel_issuances
FOR EACH ROW
EXECUTE FUNCTION public.validate_hauler_offset_fuel_issuance();

ALTER TABLE public.hauler_offset_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view hauler offset entries" ON public.hauler_offset_entries;
CREATE POLICY "Users can view hauler offset entries"
  ON public.hauler_offset_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')
    OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW_DETAIL')
  );

DROP TRIGGER IF EXISTS set_hauler_offset_entries_updated_at ON public.hauler_offset_entries;
CREATE TRIGGER set_hauler_offset_entries_updated_at
BEFORE UPDATE ON public.hauler_offset_entries
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_hauler_offset_entries ON public.hauler_offset_entries;
CREATE TRIGGER audit_hauler_offset_entries
AFTER INSERT OR UPDATE OR DELETE ON public.hauler_offset_entries
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

CREATE OR REPLACE FUNCTION public.create_hauler_offset_entry(
  p_hauler_id uuid,
  p_transaction_date date,
  p_transaction_type text,
  p_reference_no text,
  p_description text,
  p_amount numeric,
  p_entry_side text DEFAULT NULL,
  p_remarks text DEFAULT '',
  p_details jsonb DEFAULT '{}'::jsonb
)
RETURNS public.hauler_offset_entries
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  entry_row public.hauler_offset_entries%ROWTYPE;
  normalized_type text := UPPER(TRIM(COALESCE(p_transaction_type, '')));
  normalized_side text := UPPER(TRIM(COALESCE(p_entry_side, '')));
  debit_value numeric := 0;
  credit_value numeric := 0;
BEGIN
  IF p_hauler_id IS NULL THEN
    RAISE EXCEPTION 'Hauler is required.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.customers WHERE id = p_hauler_id) THEN
    RAISE EXCEPTION 'Hauler not found.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.trucks
    WHERE customer_id = p_hauler_id
      AND is_hauler = true
  ) THEN
    RAISE EXCEPTION 'Selected customer is not linked to a hauler truck.';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Amount must be greater than zero.';
  END IF;

  IF normalized_type IN ('HAULING_SERVICE', 'CASH_PAYMENT') THEN
    IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_ADD')) THEN
      RAISE EXCEPTION 'Not authorized to add hauler offset entries.';
    END IF;
  ELSIF normalized_type IN ('OPENING_BALANCE', 'ADJUSTMENT') THEN
    IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_ADJUST')) THEN
      RAISE EXCEPTION 'Not authorized to adjust hauler offset balances.';
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported hauler offset transaction type: %', normalized_type;
  END IF;

  IF normalized_type = 'HAULING_SERVICE' THEN
    credit_value := ROUND(p_amount, 2);
  ELSIF normalized_type = 'CASH_PAYMENT' THEN
    debit_value := ROUND(p_amount, 2);
  ELSE
    IF normalized_side NOT IN ('DEBIT', 'CREDIT') THEN
      RAISE EXCEPTION 'Debit or credit side is required for opening balances and adjustments.';
    END IF;

    IF normalized_side = 'DEBIT' THEN
      debit_value := ROUND(p_amount, 2);
    ELSE
      credit_value := ROUND(p_amount, 2);
    END IF;
  END IF;

  INSERT INTO public.hauler_offset_entries (
    hauler_id,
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
    p_hauler_id,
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

CREATE OR REPLACE FUNCTION public.void_hauler_offset_entry(
  p_entry_id uuid,
  p_reason text DEFAULT ''
)
RETURNS public.hauler_offset_entries
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  entry_row public.hauler_offset_entries%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_ADJUST')) THEN
    RAISE EXCEPTION 'Not authorized to void hauler offset entries.';
  END IF;

  UPDATE public.hauler_offset_entries
  SET status = 'VOIDED',
      remarks = TRIM(CONCAT_WS(' ', remarks, NULLIF('Void reason: ' || COALESCE(p_reason, ''), 'Void reason: '))),
      voided_by = auth.uid(),
      voided_at = now()
  WHERE id = p_entry_id
    AND status = 'ACTIVE'
  RETURNING * INTO entry_row;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active hauler offset entry not found.';
  END IF;

  RETURN entry_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_hauler_offset_ledger(
  p_hauler_id uuid,
  p_date_from date,
  p_date_to date
)
RETURNS TABLE (
  row_kind text,
  line_no integer,
  hauler_id uuid,
  hauler_name text,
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
  hauling_earnings numeric,
  product_offsets numeric,
  diesel_offsets numeric,
  cash_payments numeric,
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
  IF p_hauler_id IS NULL THEN
    RAISE EXCEPTION 'Hauler is required.';
  END IF;

  IF range_start > range_end THEN
    RAISE EXCEPTION 'Date From cannot be later than Date To.';
  END IF;

  IF NOT (public.is_manager() OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW')) THEN
    RAISE EXCEPTION 'Not authorized to view hauler offset ledger.';
  END IF;

  RETURN QUERY
  WITH selected_hauler AS (
    SELECT c.id, c.name
    FROM public.customers c
    WHERE c.id = p_hauler_id
  ),
  transaction_offsets AS (
    SELECT
      t.*,
      CASE
        WHEN t.payment_mode = 'OFFSET' THEN COALESCE(t.total_amount, 0)
        WHEN t.payment_mode = 'SPLIT' THEN COALESCE((
          SELECT SUM(
            CASE
              WHEN jsonb_typeof(item.value) = 'object'
                AND item.value->>'mode' = 'OFFSET'
                AND (item.value->>'amount') ~ '^-?[0-9]+(\.[0-9]+)?$'
              THEN (item.value->>'amount')::numeric
              ELSE 0
            END
          )
          FROM jsonb_array_elements(
            CASE
              WHEN jsonb_typeof(COALESCE(t.split_payment_details, '[]'::jsonb)) = 'array'
              THEN COALESCE(t.split_payment_details, '[]'::jsonb)
              ELSE '[]'::jsonb
            END
          ) AS item(value)
        ), 0)
        ELSE 0
      END AS offset_amount
    FROM public.transactions t
    WHERE t.customer_id = p_hauler_id
  ),
  all_entries AS (
    SELECT
      e.hauler_id,
      e.transaction_date,
      e.transaction_type,
      'hauler_offset_entries'::text AS source_module,
      e.id AS source_id,
      e.reference_no,
      e.description,
      e.debit_amount,
      e.credit_amount,
      e.details || jsonb_build_object(
        'remarks', e.remarks,
        'status', e.status,
        'created_by', e.created_by
      ) AS source_payload,
      e.created_at
    FROM public.hauler_offset_entries e
    WHERE e.hauler_id = p_hauler_id
      AND e.status = 'ACTIVE'

    UNION ALL

    SELECT
      t.customer_id AS hauler_id,
      t.transaction_date,
      'PRODUCT_OFFSET'::text AS transaction_type,
      'transactions'::text AS source_module,
      t.id AS source_id,
      t.dr_number AS reference_no,
      CONCAT_WS(' ', t.material_type, '- product offset') AS description,
      ROUND(t.offset_amount, 2) AS debit_amount,
      0::numeric AS credit_amount,
      jsonb_build_object(
        'dr_number', t.dr_number,
        'material_type', t.material_type,
        'volume_m3', t.volume_m3,
        'unit_price', t.unit_price,
        'amount', t.amount,
        'total_amount', t.total_amount,
        'payment_mode', t.payment_mode,
        'status', t.status,
        'truck_id', t.truck_id,
        'notes', t.notes,
        'attachment_urls', t.attachment_urls
      ) AS source_payload,
      t.created_at
    FROM transaction_offsets t
    WHERE t.offset_amount > 0
      AND t.status IN ('PENDING', 'PAID')

    UNION ALL

    SELECT
      tr.customer_id AS hauler_id,
      fi.issuance_date AS transaction_date,
      'DIESEL_OFFSET'::text AS transaction_type,
      'fuel_issuances'::text AS source_module,
      fi.id AS source_id,
      fi.reference_no,
      CONCAT('Diesel issued to ', fi.issued_to) AS description,
      ROUND(fi.total_value, 2) AS debit_amount,
      0::numeric AS credit_amount,
      jsonb_build_object(
        'category', fi.category,
        'issued_to', fi.issued_to,
        'truck_id', fi.truck_id,
        'truck_plate', tr.plate_number,
        'driver_name', tr.driver_name,
        'liters', fi.liters,
        'unit_cost_snapshot', fi.unit_cost_snapshot,
        'total_value', fi.total_value,
        'remarks', fi.remarks
      ) AS source_payload,
      fi.created_at
    FROM public.fuel_issuances fi
    JOIN public.trucks tr ON tr.id = fi.truck_id
    WHERE tr.customer_id = p_hauler_id
      AND tr.is_hauler = true
      AND LOWER(fi.category) = 'hauler offset'
      AND NOT EXISTS (
        SELECT 1
        FROM public.fuel_inventory_ledger original_ledger
        JOIN public.fuel_inventory_ledger reversal_ledger
          ON reversal_ledger.reversal_of_ledger_id = original_ledger.id
        WHERE original_ledger.source_table = 'fuel_issuances'
          AND original_ledger.source_id = fi.id
      )
  ),
  opening AS (
    SELECT COALESCE(SUM(ae.credit_amount - ae.debit_amount), 0) AS balance
    FROM all_entries ae
    WHERE ae.transaction_date < range_start
  ),
  period_entries AS (
    SELECT ae.*
    FROM all_entries ae
    WHERE ae.transaction_date BETWEEN range_start AND range_end
  ),
  summary AS (
    SELECT
      opening.balance AS opening_balance,
      COALESCE(SUM(pe.credit_amount) FILTER (WHERE pe.transaction_type = 'HAULING_SERVICE'), 0) AS hauling_earnings,
      COALESCE(SUM(pe.debit_amount) FILTER (WHERE pe.transaction_type = 'PRODUCT_OFFSET'), 0) AS product_offsets,
      COALESCE(SUM(pe.debit_amount) FILTER (WHERE pe.transaction_type = 'DIESEL_OFFSET'), 0) AS diesel_offsets,
      COALESCE(SUM(pe.debit_amount) FILTER (WHERE pe.transaction_type = 'CASH_PAYMENT'), 0) AS cash_payments,
      COALESCE(SUM(pe.debit_amount) FILTER (WHERE pe.transaction_type IN ('OPENING_BALANCE', 'ADJUSTMENT')), 0) AS adjustments_debit,
      COALESCE(SUM(pe.credit_amount) FILTER (WHERE pe.transaction_type IN ('OPENING_BALANCE', 'ADJUSTMENT')), 0) AS adjustments_credit,
      opening.balance + COALESCE(SUM(pe.credit_amount - pe.debit_amount), 0) AS closing_balance
    FROM opening
    LEFT JOIN period_entries pe ON true
    GROUP BY opening.balance
  ),
  ordered_entries AS (
    SELECT
      ROW_NUMBER() OVER (ORDER BY pe.transaction_date, pe.created_at, pe.source_module, pe.source_id) AS rn,
      pe.*,
      summary.opening_balance
        + SUM(pe.credit_amount - pe.debit_amount) OVER (
            ORDER BY pe.transaction_date, pe.created_at, pe.source_module, pe.source_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
          ) AS balance_after
    FROM period_entries pe
    CROSS JOIN summary
  )
  SELECT *
  FROM (
    SELECT
      'SUMMARY'::text AS row_kind,
      0::integer AS line_no,
      selected_hauler.id AS hauler_id,
      selected_hauler.name AS hauler_name,
      NULL::date AS transaction_date,
      NULL::text AS transaction_type,
      NULL::text AS source_module,
      NULL::uuid AS source_id,
      ''::text AS reference_no,
      ''::text AS description,
      0::numeric AS debit_amount,
      0::numeric AS credit_amount,
      summary.closing_balance AS running_balance,
      summary.opening_balance AS opening_balance,
      summary.hauling_earnings AS hauling_earnings,
      summary.product_offsets AS product_offsets,
      summary.diesel_offsets AS diesel_offsets,
      summary.cash_payments AS cash_payments,
      summary.adjustments_debit AS adjustments_debit,
      summary.adjustments_credit AS adjustments_credit,
      summary.closing_balance AS closing_balance,
      '{}'::jsonb AS source_payload,
      now() AS created_at
    FROM selected_hauler
    CROSS JOIN summary

    UNION ALL

    SELECT
      'ENTRY'::text AS row_kind,
      ordered_entries.rn::integer AS line_no,
      selected_hauler.id AS hauler_id,
      selected_hauler.name AS hauler_name,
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
      summary.hauling_earnings,
      summary.product_offsets,
      summary.diesel_offsets,
      summary.cash_payments,
      summary.adjustments_debit,
      summary.adjustments_credit,
      summary.closing_balance,
      ordered_entries.source_payload,
      ordered_entries.created_at
    FROM ordered_entries
    CROSS JOIN selected_hauler
    CROSS JOIN summary
  ) AS ledger_output
  ORDER BY ledger_output.line_no;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_hauler_offset_entry(uuid, date, text, text, text, numeric, text, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.void_hauler_offset_entry(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_hauler_offset_ledger(uuid, date, date) TO authenticated;

DO $$
DECLARE
  hauler_module_id uuid;
  hauler_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'HAULER_OFFSET_LEDGER_VIEW',
    'HAULER_OFFSET_LEDGER_ADD',
    'HAULER_OFFSET_LEDGER_EXPORT',
    'HAULER_OFFSET_LEDGER_VIEW_DETAIL',
    'HAULER_OFFSET_LEDGER_ADJUST',
    'HAULER_STATEMENT_VIEW',
    'HAULER_STATEMENT_EXPORT'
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

  SELECT id INTO hauler_module_id
  FROM public.sys_module
  WHERE code = 'HAULER_OFFSET_LEDGER'
  LIMIT 1;

  IF hauler_module_id IS NULL THEN
    INSERT INTO public.sys_module (code, name, sort_order, is_active)
    VALUES ('HAULER_OFFSET_LEDGER', 'Hauler Offset Ledger', 70, true)
    RETURNING id INTO hauler_module_id;
  ELSE
    UPDATE public.sys_module
    SET name = 'Hauler Offset Ledger',
        sort_order = 70,
        is_active = true,
        updated_at = now()
    WHERE id = hauler_module_id;
  END IF;

  SELECT id INTO hauler_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'HAULER_OFFSET_LEDGER_MAIN'
     OR nav_section = 'hauler-offset-ledger'
  LIMIT 1;

  IF hauler_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (hauler_module_id, 'HAULER_OFFSET_LEDGER_MAIN', 'Hauler Offset Ledger', 'hauler-offset-ledger', 10, true)
    RETURNING id INTO hauler_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = hauler_module_id,
        code = 'HAULER_OFFSET_LEDGER_MAIN',
        name = 'Hauler Offset Ledger',
        nav_section = 'hauler-offset-ledger',
        is_active = true,
        updated_at = now()
    WHERE id = hauler_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id
    FROM public.sys_activity
    WHERE code = activity_code
    LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        hauler_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'HAULER_OFFSET_LEDGER_VIEW' THEN 'View Hauler Offset Ledger'
          WHEN 'HAULER_OFFSET_LEDGER_ADD' THEN 'Add Hauler Offset Entries'
          WHEN 'HAULER_OFFSET_LEDGER_EXPORT' THEN 'Export Hauler Offset Ledger'
          WHEN 'HAULER_OFFSET_LEDGER_VIEW_DETAIL' THEN 'View Hauler Offset Details'
          WHEN 'HAULER_OFFSET_LEDGER_ADJUST' THEN 'Adjust Hauler Offset Ledger'
          WHEN 'HAULER_STATEMENT_VIEW' THEN 'View Hauler Statement'
          WHEN 'HAULER_STATEMENT_EXPORT' THEN 'Export Hauler Statement'
          ELSE activity_code
        END,
        CASE activity_code
          WHEN 'HAULER_OFFSET_LEDGER_VIEW' THEN 'view'
          WHEN 'HAULER_OFFSET_LEDGER_ADD' THEN 'add'
          WHEN 'HAULER_OFFSET_LEDGER_EXPORT' THEN 'export'
          WHEN 'HAULER_OFFSET_LEDGER_VIEW_DETAIL' THEN 'view_detail'
          WHEN 'HAULER_OFFSET_LEDGER_ADJUST' THEN 'adjust'
          WHEN 'HAULER_STATEMENT_VIEW' THEN 'view_statement'
          WHEN 'HAULER_STATEMENT_EXPORT' THEN 'export_statement'
          ELSE 'manage'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = hauler_sub_module_id,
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
