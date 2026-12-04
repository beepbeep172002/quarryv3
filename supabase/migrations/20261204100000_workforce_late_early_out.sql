/*
  # Workforce: late and early-out deduction (client note, Nov 27)

  - Late: first punch 10 minutes or more after the shift start takes 1 hour off the hours
    worked (Jeffrey 7:15 AM to 4:00 PM = 7 hours). Lateness over an hour takes the hours
    started (1h 20m late = 2 hours).
  - Early out: last punch 10 minutes or more before the shift end takes 1 hour off too.
  - Only full days of daily-pay employees. A timecard override of the day clears it.
  - Both minute limits are in Pay Rules & Holidays. Empty = rule off.

  wf_payroll_lines keeps the hours (late_hours) and the amount (late_deduction =
  hours x rate / 8), which is taken off the total salary. wf_save_payroll_lines
  checks gross = basic + OT + ND + holiday - late.
*/

ALTER TABLE public.wf_settings
  ADD COLUMN IF NOT EXISTS late_grace_minutes integer DEFAULT 10
    CHECK (late_grace_minutes IS NULL OR late_grace_minutes BETWEEN 1 AND 240),
  ADD COLUMN IF NOT EXISTS early_out_grace_minutes integer DEFAULT 10
    CHECK (early_out_grace_minutes IS NULL OR early_out_grace_minutes BETWEEN 1 AND 240);

COMMENT ON COLUMN public.wf_settings.late_grace_minutes IS 'Late when the first punch is this many minutes or more after the shift start: 1 hour off (hours started if over an hour). NULL = off.';
COMMENT ON COLUMN public.wf_settings.early_out_grace_minutes IS 'Early out when the last punch is this many minutes or more before the shift end: 1 hour off. NULL = off.';

ALTER TABLE public.wf_payroll_lines
  ADD COLUMN IF NOT EXISTS late_hours numeric(6,2) NOT NULL DEFAULT 0 CHECK (late_hours >= 0),
  ADD COLUMN IF NOT EXISTS late_deduction numeric(12,2) NOT NULL DEFAULT 0 CHECK (late_deduction >= 0);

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
    employee_name text, basic_pay numeric, ot_pay numeric, nd_pay numeric, holiday_pay numeric, late_deduction numeric,
    gross_pay numeric, ca_deduction numeric, charge_deduction numeric, sss numeric, philhealth numeric, pagibig numeric,
    other_deductions numeric, net_pay numeric, late_hours numeric
  )
  WHERE abs(COALESCE(line.gross_pay, 0) - (COALESCE(line.basic_pay, 0) + COALESCE(line.ot_pay, 0) + COALESCE(line.nd_pay, 0) + COALESCE(line.holiday_pay, 0)
          - COALESCE(line.late_deduction, 0))) > 0.011
     OR COALESCE(line.late_hours, 0) < 0 OR COALESCE(line.late_deduction, 0) < 0
     OR abs(COALESCE(line.net_pay, 0) - (COALESCE(line.gross_pay, 0) - COALESCE(line.ca_deduction, 0) - COALESCE(line.charge_deduction, 0)
          - COALESCE(line.sss, 0) - COALESCE(line.philhealth, 0) - COALESCE(line.pagibig, 0) - COALESCE(line.other_deductions, 0))) > 0.011
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'Payroll totals for % do not add up. Recompute and save again.', bad_line.employee_name;
  END IF;

  DELETE FROM public.wf_payroll_lines WHERE period_id = p_period_id;

  INSERT INTO public.wf_payroll_lines (
    period_id, employee_id, employee_name, biometric_id, pay_type, daily_rate,
    days, ot_hours, nd_hours, reg_holidays, special_holidays_worked, late_hours,
    basic_pay, ot_pay, nd_pay, holiday_pay, late_deduction, gross_pay,
    ca_deduction, charge_deduction, sss, philhealth, pagibig, other_deductions, net_pay, remarks
  )
  SELECT
    p_period_id, line.employee_id, COALESCE(NULLIF(trim(line.employee_name), ''), employee.full_name),
    COALESCE(line.biometric_id, employee.biometric_id), COALESCE(line.pay_type, employee.pay_type),
    COALESCE(line.daily_rate, 0),
    COALESCE(line.days, 0), COALESCE(line.ot_hours, 0), COALESCE(line.nd_hours, 0),
    COALESCE(line.reg_holidays, 0), COALESCE(line.special_holidays_worked, 0), COALESCE(line.late_hours, 0),
    ROUND(COALESCE(line.basic_pay, 0), 2), ROUND(COALESCE(line.ot_pay, 0), 2), ROUND(COALESCE(line.nd_pay, 0), 2),
    ROUND(COALESCE(line.holiday_pay, 0), 2), ROUND(COALESCE(line.late_deduction, 0), 2), ROUND(COALESCE(line.gross_pay, 0), 2),
    ROUND(COALESCE(line.ca_deduction, 0), 2), ROUND(COALESCE(line.charge_deduction, 0), 2),
    ROUND(COALESCE(line.sss, 0), 2), ROUND(COALESCE(line.philhealth, 0), 2),
    ROUND(COALESCE(line.pagibig, 0), 2), ROUND(COALESCE(line.other_deductions, 0), 2), ROUND(COALESCE(line.net_pay, 0), 2),
    COALESCE(line.remarks, '')
  FROM jsonb_to_recordset(p_lines) AS line(
    employee_id uuid, employee_name text, biometric_id text, pay_type text, daily_rate numeric,
    days numeric, ot_hours numeric, nd_hours numeric, reg_holidays numeric, special_holidays_worked numeric, late_hours numeric,
    basic_pay numeric, ot_pay numeric, nd_pay numeric, holiday_pay numeric, late_deduction numeric, gross_pay numeric,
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

NOTIFY pgrst, 'reload schema';
