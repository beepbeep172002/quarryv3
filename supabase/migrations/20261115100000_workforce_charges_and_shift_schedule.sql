/*
  # Workforce - charges (cafeteria tab) and shift schedule

  1. Charges
     Workers run a tab at the site cafeteria (food, drinks, etc.) that is taken
     from their pay. wf_charge_entries is a ledger like cash advances:
       - charge      what the employee took (positive)
       - adjustment  corrections, e.g. paid in cash (signed)
       - deduction   written only by wf_lock_payroll (negative)
     charge_type says what it was for ("Cafeteria" by default), so other site
     charges can use the same ledger. Payroll lines get a charge_deduction
     column; locking the payroll writes it to the ledger and unlocking removes it.
     Permissions follow cash advances (WF_CASH_ADVANCE_VIEW / _MANAGE).

  2. Shift schedule
     An employee can change shifts (day week / night week). wf_employee_shifts
     keeps each shift with the date it starts, so changing someone's shift no
     longer changes how their past days are computed. Rows are written only by
     wf_set_employee_shift / wf_remove_employee_shift, which refuse dates inside
     a locked payroll. wf_employees.shift_id stays as the current shift (used
     when an employee has no schedule rows, e.g. right after an import).

  3. Odd punch setting
     wf_settings.odd_punch_mode decides what happens on a day with 3 or 5 punches:
       - review      (default) credit 0 and flag it until someone overrides it
       - first_last  count first punch to last punch like a normal day
*/

ALTER TABLE public.wf_settings
  ADD COLUMN IF NOT EXISTS odd_punch_mode text NOT NULL DEFAULT 'review'
  CHECK (odd_punch_mode IN ('review', 'first_last'));

COMMENT ON COLUMN public.wf_settings.odd_punch_mode IS 'Days with an odd number of punches (3, 5): review = credit 0 until overridden, first_last = count first to last punch.';

-- ---------------------------------------------------------------------------
-- 1. Charges ledger
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_charge_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE RESTRICT,
  entry_date date NOT NULL,
  type text NOT NULL CHECK (type IN ('charge', 'deduction', 'adjustment')),
  charge_type text NOT NULL DEFAULT 'Cafeteria' CHECK (length(btrim(charge_type)) > 0),
  amount numeric NOT NULL CHECK (amount <> 0),
  payroll_period_id uuid REFERENCES public.wf_payroll_periods(id) ON DELETE RESTRICT,
  description text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (type <> 'charge' OR amount > 0),
  CHECK (type <> 'deduction' OR (amount < 0 AND payroll_period_id IS NOT NULL))
);

COMMENT ON COLUMN public.wf_charge_entries.amount IS 'Signed: positive increases what the employee owes, negative reduces it.';

CREATE INDEX IF NOT EXISTS idx_wf_charge_entries_employee ON public.wf_charge_entries(employee_id, entry_date DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_wf_charge_payroll_deduction
  ON public.wf_charge_entries(payroll_period_id, employee_id)
  WHERE type = 'deduction';

CREATE OR REPLACE VIEW public.wf_charge_balances
WITH (security_invoker = true) AS
SELECT
  entry.employee_id,
  ROUND(SUM(entry.amount), 2) AS balance,
  MAX(entry.entry_date) AS last_entry_date,
  COUNT(*)::integer AS entry_count
FROM public.wf_charge_entries entry
GROUP BY entry.employee_id;

ALTER TABLE public.wf_charge_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Cash advance users can view charges" ON public.wf_charge_entries;
CREATE POLICY "Cash advance users can view charges"
  ON public.wf_charge_entries FOR SELECT TO authenticated
  USING (
    public.wf_has_payroll_access()
    OR public.has_activity('WF_CASH_ADVANCE_VIEW')
    OR public.has_activity('WF_CASH_ADVANCE_MANAGE')
  );

DROP POLICY IF EXISTS "Cash advance managers can insert charges" ON public.wf_charge_entries;
CREATE POLICY "Cash advance managers can insert charges"
  ON public.wf_charge_entries FOR INSERT TO authenticated
  WITH CHECK (
    type IN ('charge', 'adjustment')
    AND payroll_period_id IS NULL
    AND (public.is_manager() OR public.has_activity('WF_CASH_ADVANCE_MANAGE'))
  );

DROP TRIGGER IF EXISTS audit_wf_charge_entries ON public.wf_charge_entries;
CREATE TRIGGER audit_wf_charge_entries
AFTER INSERT OR UPDATE OR DELETE ON public.wf_charge_entries
FOR EACH ROW EXECUTE FUNCTION public.record_audit_log();

ALTER TABLE public.wf_payroll_lines
  ADD COLUMN IF NOT EXISTS charge_deduction numeric NOT NULL DEFAULT 0 CHECK (charge_deduction >= 0);

COMMENT ON COLUMN public.wf_payroll_lines.charge_deduction IS 'Charges (cafeteria tab, etc.) taken from this pay. Written to wf_charge_entries on lock.';

-- Save: same as before, plus charge_deduction in the net-pay check and the insert.
CREATE OR REPLACE FUNCTION public.wf_save_payroll_lines(p_period_id uuid, p_lines jsonb, p_rules_snapshot jsonb DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  period_row public.wf_payroll_periods%ROWTYPE;
  bad_line record;
  saved_count integer;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('WF_PAYROLL_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to edit payroll.';
  END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' THEN
    RAISE EXCEPTION 'Payroll lines must be a list.';
  END IF;

  SELECT * INTO period_row FROM public.wf_payroll_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payroll period not found.'; END IF;
  IF period_row.status <> 'draft' THEN
    RAISE EXCEPTION 'Payroll period is locked. Ask a manager to unlock it before editing.';
  END IF;

  -- Amounts come from the shared payroll engine; the server checks they add up.
  SELECT * INTO bad_line
  FROM jsonb_to_recordset(p_lines) AS line(
    employee_name text, basic_pay numeric, ot_pay numeric, nd_pay numeric, holiday_pay numeric,
    gross_pay numeric, ca_deduction numeric, charge_deduction numeric, sss numeric, philhealth numeric, pagibig numeric,
    other_deductions numeric, net_pay numeric
  )
  WHERE abs(COALESCE(line.gross_pay, 0) - (COALESCE(line.basic_pay, 0) + COALESCE(line.ot_pay, 0) + COALESCE(line.nd_pay, 0) + COALESCE(line.holiday_pay, 0))) > 0.011
     OR abs(COALESCE(line.net_pay, 0) - (COALESCE(line.gross_pay, 0) - COALESCE(line.ca_deduction, 0) - COALESCE(line.charge_deduction, 0)
          - COALESCE(line.sss, 0) - COALESCE(line.philhealth, 0) - COALESCE(line.pagibig, 0) - COALESCE(line.other_deductions, 0))) > 0.011
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'Payroll totals for % do not add up. Recompute and save again.', bad_line.employee_name;
  END IF;

  DELETE FROM public.wf_payroll_lines WHERE period_id = p_period_id;

  INSERT INTO public.wf_payroll_lines (
    period_id, employee_id, employee_name, biometric_id, pay_type, daily_rate,
    days, ot_hours, nd_hours, reg_holidays, special_holidays_worked,
    basic_pay, ot_pay, nd_pay, holiday_pay, gross_pay,
    ca_deduction, charge_deduction, sss, philhealth, pagibig, other_deductions, net_pay, remarks
  )
  SELECT
    p_period_id, line.employee_id, COALESCE(NULLIF(trim(line.employee_name), ''), employee.full_name),
    COALESCE(line.biometric_id, employee.biometric_id), COALESCE(line.pay_type, employee.pay_type),
    COALESCE(line.daily_rate, 0),
    COALESCE(line.days, 0), COALESCE(line.ot_hours, 0), COALESCE(line.nd_hours, 0),
    COALESCE(line.reg_holidays, 0), COALESCE(line.special_holidays_worked, 0),
    ROUND(COALESCE(line.basic_pay, 0), 2), ROUND(COALESCE(line.ot_pay, 0), 2), ROUND(COALESCE(line.nd_pay, 0), 2),
    ROUND(COALESCE(line.holiday_pay, 0), 2), ROUND(COALESCE(line.gross_pay, 0), 2),
    ROUND(COALESCE(line.ca_deduction, 0), 2), ROUND(COALESCE(line.charge_deduction, 0), 2),
    ROUND(COALESCE(line.sss, 0), 2), ROUND(COALESCE(line.philhealth, 0), 2),
    ROUND(COALESCE(line.pagibig, 0), 2), ROUND(COALESCE(line.other_deductions, 0), 2), ROUND(COALESCE(line.net_pay, 0), 2),
    COALESCE(line.remarks, '')
  FROM jsonb_to_recordset(p_lines) AS line(
    employee_id uuid, employee_name text, biometric_id text, pay_type text, daily_rate numeric,
    days numeric, ot_hours numeric, nd_hours numeric, reg_holidays numeric, special_holidays_worked numeric,
    basic_pay numeric, ot_pay numeric, nd_pay numeric, holiday_pay numeric, gross_pay numeric,
    ca_deduction numeric, charge_deduction numeric, sss numeric, philhealth numeric, pagibig numeric, other_deductions numeric,
    net_pay numeric, remarks text
  )
  JOIN public.wf_employees employee ON employee.id = line.employee_id;
  GET DIAGNOSTICS saved_count = ROW_COUNT;

  IF saved_count <> jsonb_array_length(p_lines) THEN
    RAISE EXCEPTION 'Some payroll lines refer to unknown employees.';
  END IF;

  UPDATE public.wf_payroll_periods
  SET rules_snapshot = COALESCE(p_rules_snapshot, rules_snapshot)
  WHERE id = p_period_id;

  RETURN saved_count;
END;
$$;

-- Lock: same as before, plus the charge deductions.
CREATE OR REPLACE FUNCTION public.wf_lock_payroll(p_period_id uuid)
RETURNS public.wf_payroll_periods
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  period_row public.wf_payroll_periods%ROWTYPE;
  salary_category_id uuid;
  linked_expense_id uuid;
  total_net numeric;
  line_count integer;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('WF_PAYROLL_LOCK')) THEN
    RAISE EXCEPTION 'Not authorized to lock payroll.';
  END IF;

  SELECT * INTO period_row FROM public.wf_payroll_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payroll period not found.'; END IF;
  IF period_row.status = 'locked' THEN RETURN period_row; END IF;

  SELECT COUNT(*), COALESCE(ROUND(SUM(net_pay), 2), 0)
  INTO line_count, total_net
  FROM public.wf_payroll_lines
  WHERE period_id = p_period_id;

  IF line_count = 0 THEN RAISE EXCEPTION 'Save the payroll register before locking it.'; END IF;
  IF EXISTS (SELECT 1 FROM public.wf_payroll_lines WHERE period_id = p_period_id AND net_pay < 0) THEN
    RAISE EXCEPTION 'Some employees have a negative net pay. Reduce their deductions before locking.';
  END IF;

  INSERT INTO public.wf_cash_advance_entries (employee_id, entry_date, type, amount, payroll_period_id, description, created_by)
  SELECT line.employee_id, period_row.date_to, 'deduction', -line.ca_deduction, period_row.id,
         format('Payroll deduction %s to %s', period_row.date_from, period_row.date_to), auth.uid()
  FROM public.wf_payroll_lines line
  WHERE line.period_id = p_period_id AND line.ca_deduction > 0
  ON CONFLICT (payroll_period_id, employee_id) WHERE type = 'deduction' DO NOTHING;

  INSERT INTO public.wf_charge_entries (employee_id, entry_date, type, charge_type, amount, payroll_period_id, description, created_by)
  SELECT line.employee_id, period_row.date_to, 'deduction', 'Payroll', -line.charge_deduction, period_row.id,
         format('Payroll deduction %s to %s', period_row.date_from, period_row.date_to), auth.uid()
  FROM public.wf_payroll_lines line
  WHERE line.period_id = p_period_id AND line.charge_deduction > 0
  ON CONFLICT (payroll_period_id, employee_id) WHERE type = 'deduction' DO NOTHING;

  SELECT id INTO salary_category_id
  FROM public.expense_categories
  WHERE lower(name) = 'salary/advances'
  ORDER BY is_default DESC
  LIMIT 1;
  IF salary_category_id IS NULL THEN
    INSERT INTO public.expense_categories (name, is_default, "order") VALUES ('Salary/Advances', true, 2)
    RETURNING id INTO salary_category_id;
  END IF;

  INSERT INTO public.expenses (expense_date, category_id, amount, payee_supplier, description, source_table, source_id)
  VALUES (
    period_row.date_to, salary_category_id, total_net, 'Payroll',
    format('Payroll %s to %s (%s employees)', period_row.date_from, period_row.date_to, line_count),
    'wf_payroll_periods', period_row.id
  )
  ON CONFLICT (source_table, source_id) WHERE source_table IS NOT NULL AND source_id IS NOT NULL
  DO UPDATE SET
    expense_date = EXCLUDED.expense_date,
    category_id = EXCLUDED.category_id,
    amount = EXCLUDED.amount,
    payee_supplier = EXCLUDED.payee_supplier,
    description = EXCLUDED.description
  RETURNING id INTO linked_expense_id;

  UPDATE public.wf_payroll_periods
  SET status = 'locked',
      expense_id = linked_expense_id,
      locked_by = auth.uid(),
      locked_at = now()
  WHERE id = p_period_id
  RETURNING * INTO period_row;

  RETURN period_row;
END;
$$;

-- Unlock: same as before, plus removing the charge deductions.
CREATE OR REPLACE FUNCTION public.wf_unlock_payroll(p_period_id uuid)
RETURNS public.wf_payroll_periods
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  period_row public.wf_payroll_periods%ROWTYPE;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Not authorized: only managers can unlock payroll.';
  END IF;

  SELECT * INTO period_row FROM public.wf_payroll_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payroll period not found.'; END IF;
  IF period_row.status = 'draft' THEN RETURN period_row; END IF;

  DELETE FROM public.wf_cash_advance_entries
  WHERE payroll_period_id = p_period_id AND type = 'deduction';

  DELETE FROM public.wf_charge_entries
  WHERE payroll_period_id = p_period_id AND type = 'deduction';

  DELETE FROM public.expenses
  WHERE source_table = 'wf_payroll_periods' AND source_id = p_period_id;

  UPDATE public.wf_payroll_periods
  SET status = 'draft',
      expense_id = NULL,
      locked_by = NULL,
      locked_at = NULL
  WHERE id = p_period_id
  RETURNING * INTO period_row;

  RETURN period_row;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Shift schedule
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_employee_shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE CASCADE,
  shift_id uuid NOT NULL REFERENCES public.wf_shifts(id) ON DELETE RESTRICT,
  effective_from date NOT NULL,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (employee_id, effective_from)
);

COMMENT ON TABLE public.wf_employee_shifts IS 'Shift of an employee from effective_from until the next row. Written only by wf_set_employee_shift / wf_remove_employee_shift.';

ALTER TABLE public.wf_employee_shifts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Workforce users can view shift schedule" ON public.wf_employee_shifts;
CREATE POLICY "Workforce users can view shift schedule"
  ON public.wf_employee_shifts FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP TRIGGER IF EXISTS set_wf_employee_shifts_updated_at ON public.wf_employee_shifts;
CREATE TRIGGER set_wf_employee_shifts_updated_at
BEFORE UPDATE ON public.wf_employee_shifts
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_wf_employee_shifts ON public.wf_employee_shifts;
CREATE TRIGGER audit_wf_employee_shifts
AFTER INSERT OR UPDATE OR DELETE ON public.wf_employee_shifts
FOR EACH ROW EXECUTE FUNCTION public.record_audit_log();

-- Last date covered by a locked payroll (NULL when nothing is locked).
CREATE OR REPLACE FUNCTION public.wf_locked_through()
RETURNS date
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT MAX(date_to) FROM public.wf_payroll_periods WHERE status = 'locked';
$$;

-- Keeps wf_employees.shift_id equal to the shift in effect today (Manila).
CREATE OR REPLACE FUNCTION public.wf_sync_current_shift(p_employee_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  current_shift uuid;
BEGIN
  SELECT schedule.shift_id INTO current_shift
  FROM public.wf_employee_shifts schedule
  WHERE schedule.employee_id = p_employee_id
    AND schedule.effective_from <= (now() AT TIME ZONE 'Asia/Manila')::date
  ORDER BY schedule.effective_from DESC
  LIMIT 1;

  IF current_shift IS NOT NULL THEN
    UPDATE public.wf_employees
    SET shift_id = current_shift
    WHERE id = p_employee_id AND shift_id IS DISTINCT FROM current_shift;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.wf_set_employee_shift(p_employee_ids uuid[], p_shift_id uuid, p_effective_from date)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  locked_date date;
  target_id uuid;
  employee_row public.wf_employees%ROWTYPE;
  changed integer := 0;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to change shifts.';
  END IF;
  IF p_employee_ids IS NULL OR cardinality(p_employee_ids) = 0 THEN
    RAISE EXCEPTION 'Choose at least one employee.';
  END IF;
  IF p_effective_from IS NULL THEN RAISE EXCEPTION 'Choose the date the shift starts.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.wf_shifts WHERE id = p_shift_id AND is_active) THEN
    RAISE EXCEPTION 'Shift not found or inactive.';
  END IF;

  locked_date := public.wf_locked_through();
  IF locked_date IS NOT NULL AND p_effective_from <= locked_date THEN
    RAISE EXCEPTION 'Payroll is locked up to %. Choose a start date after it, or unlock that payroll first.', to_char(locked_date, 'Mon DD, YYYY');
  END IF;

  FOREACH target_id IN ARRAY p_employee_ids LOOP
    SELECT * INTO employee_row FROM public.wf_employees WHERE id = target_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Employee not found.'; END IF;

    -- First change: keep the old shift for every earlier day.
    IF employee_row.shift_id IS NOT NULL
      AND employee_row.shift_id <> p_shift_id
      AND NOT EXISTS (SELECT 1 FROM public.wf_employee_shifts WHERE employee_id = target_id) THEN
      INSERT INTO public.wf_employee_shifts (employee_id, shift_id, effective_from)
      VALUES (target_id, employee_row.shift_id, DATE '2000-01-01');
    END IF;

    INSERT INTO public.wf_employee_shifts (employee_id, shift_id, effective_from)
    VALUES (target_id, p_shift_id, p_effective_from)
    ON CONFLICT (employee_id, effective_from) DO UPDATE SET shift_id = EXCLUDED.shift_id;

    -- An employee who never had a shift gets this one as current right away.
    IF employee_row.shift_id IS NULL THEN
      UPDATE public.wf_employees SET shift_id = p_shift_id WHERE id = target_id;
    END IF;
    PERFORM public.wf_sync_current_shift(target_id);
    changed := changed + 1;
  END LOOP;

  RETURN changed;
END;
$$;

CREATE OR REPLACE FUNCTION public.wf_remove_employee_shift(p_entry_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  entry_row public.wf_employee_shifts%ROWTYPE;
  locked_date date;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to change shifts.';
  END IF;

  SELECT * INTO entry_row FROM public.wf_employee_shifts WHERE id = p_entry_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Shift change not found.'; END IF;

  locked_date := public.wf_locked_through();
  IF locked_date IS NOT NULL AND entry_row.effective_from <= locked_date THEN
    RAISE EXCEPTION 'This shift change is inside a locked payroll (up to %). Unlock that payroll first.', to_char(locked_date, 'Mon DD, YYYY');
  END IF;

  DELETE FROM public.wf_employee_shifts WHERE id = p_entry_id;
  PERFORM public.wf_sync_current_shift(entry_row.employee_id);
END;
$$;

REVOKE ALL ON FUNCTION public.wf_locked_through() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.wf_sync_current_shift(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.wf_set_employee_shift(uuid[], uuid, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.wf_remove_employee_shift(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.wf_locked_through() TO authenticated;
GRANT EXECUTE ON FUNCTION public.wf_set_employee_shift(uuid[], uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.wf_remove_employee_shift(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
