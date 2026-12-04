/*
  # Phase 3 - Workforce (attendance + payroll)

  Imports biometric punches from the "Time Master Timekeeping System" PDF,
  computes timecards in the browser, and keeps a weekly payroll register that
  posts net pay to Expenses (Salary/Advances) when locked.

  Defaults follow the client's current manual process. Every pay rule lives in
  wf_settings / wf_shifts so it can be changed without code.

  Security notes
  - Daily rates live in wf_employee_rates, readable only by payroll users,
    employee managers and managers. Attendance-only users never see rates.
  - Punches are written only by wf_import_punches and can never be updated.
  - Payroll lines and payroll deductions are written only by the RPCs below.
*/

-- ---------------------------------------------------------------------------
-- Settings (single row)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  singleton boolean NOT NULL DEFAULT true UNIQUE CHECK (singleton),
  ot_multiplier numeric NOT NULL DEFAULT 1.00 CHECK (ot_multiplier >= 0),
  nd_rate numeric NOT NULL DEFAULT 0.10 CHECK (nd_rate >= 0),
  nd_start time NOT NULL DEFAULT '21:00',
  nd_end time NOT NULL DEFAULT '06:00',
  special_holiday_premium numeric NOT NULL DEFAULT 0.30 CHECK (special_holiday_premium >= 0),
  punch_dedupe_minutes integer NOT NULL DEFAULT 5 CHECK (punch_dedupe_minutes BETWEEN 0 AND 120),
  min_daily_wage numeric NOT NULL DEFAULT 600 CHECK (min_daily_wage >= 0),
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON COLUMN public.wf_settings.ot_multiplier IS 'Client practice 1.00. Labor Code minimum for ordinary-day overtime is 1.25.';
COMMENT ON COLUMN public.wf_settings.nd_start IS 'Client counts night differential from 9 PM. Labor Code minimum window starts at 10 PM.';
COMMENT ON COLUMN public.wf_settings.min_daily_wage IS 'Tarlac non-agriculture minimum (Wage Order RBIII-26). Used for warnings only.';

INSERT INTO public.wf_settings (singleton) VALUES (true)
ON CONFLICT (singleton) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Shifts
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE CHECK (length(trim(name)) > 0),
  start_time time NOT NULL DEFAULT '07:00',
  end_time time NOT NULL DEFAULT '16:00',
  break_start time NOT NULL DEFAULT '12:00',
  break_minutes integer NOT NULL DEFAULT 60 CHECK (break_minutes BETWEEN 0 AND 240),
  half_day_min_hours numeric NOT NULL DEFAULT 5 CHECK (half_day_min_hours > 0 AND half_day_min_hours <= 24),
  ot_rounding text NOT NULL DEFAULT 'nearest_hour'
    CHECK (ot_rounding IN ('nearest_hour', 'floor_hour', 'floor_half_hour', 'exact')),
  crosses_midnight boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.wf_shifts (name, start_time, end_time, break_start, break_minutes, half_day_min_hours, ot_rounding, crosses_midnight)
VALUES ('Day 7AM-4PM', '07:00', '16:00', '12:00', 60, 5, 'nearest_hour', false)
ON CONFLICT (name) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Employees (no rates here) and rate history (restricted)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_employees (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  biometric_id text NOT NULL UNIQUE CHECK (biometric_id ~ '^[0-9A-Za-z-]+$'),
  full_name text NOT NULL CHECK (length(trim(full_name)) > 0),
  department text NOT NULL DEFAULT '',
  position text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  pay_type text NOT NULL DEFAULT 'daily' CHECK (pay_type IN ('daily', 'fixed')),
  ot_eligible boolean NOT NULL DEFAULT true,
  shift_id uuid REFERENCES public.wf_shifts(id) ON DELETE SET NULL,
  ca_deduction_per_payroll numeric NOT NULL DEFAULT 0 CHECK (ca_deduction_per_payroll >= 0),
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON COLUMN public.wf_employees.biometric_id IS 'Time Master ID without leading zeros. Always the matching key; names differ between the device and the Excel sheets.';

CREATE INDEX IF NOT EXISTS idx_wf_employees_status ON public.wf_employees(status, full_name);

CREATE TABLE IF NOT EXISTS public.wf_employee_rates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE CASCADE,
  daily_rate numeric NOT NULL CHECK (daily_rate > 0),
  effective_from date NOT NULL,
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (employee_id, effective_from)
);

CREATE INDEX IF NOT EXISTS idx_wf_employee_rates_employee ON public.wf_employee_rates(employee_id, effective_from DESC);

-- ---------------------------------------------------------------------------
-- Holidays (admins add them; nothing is seeded)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_holidays (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  holiday_date date NOT NULL UNIQUE,
  name text NOT NULL CHECK (length(trim(name)) > 0),
  type text NOT NULL CHECK (type IN ('regular', 'special')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- Attendance imports and punches
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_attendance_imports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  file_name text NOT NULL,
  file_sha256 text NOT NULL UNIQUE CHECK (file_sha256 ~ '^[0-9a-f]{64}$'),
  date_from date,
  date_to date,
  page_count integer NOT NULL DEFAULT 0,
  unparsed_pages integer NOT NULL DEFAULT 0,
  employee_count integer NOT NULL DEFAULT 0,
  employees_created integer NOT NULL DEFAULT 0,
  punch_count integer NOT NULL DEFAULT 0,
  punches_inserted integer NOT NULL DEFAULT 0,
  imported_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_wf_attendance_imports_created ON public.wf_attendance_imports(created_at DESC);

CREATE TABLE IF NOT EXISTS public.wf_punches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE RESTRICT,
  punched_at timestamp without time zone NOT NULL,
  import_id uuid REFERENCES public.wf_attendance_imports(id) ON DELETE SET NULL,
  source text NOT NULL DEFAULT 'pdf' CHECK (source IN ('pdf')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (employee_id, punched_at)
);

COMMENT ON COLUMN public.wf_punches.punched_at IS 'Philippine local wall-clock time exactly as printed by the biometric device.';

CREATE INDEX IF NOT EXISTS idx_wf_punches_punched_at ON public.wf_punches(punched_at);

CREATE OR REPLACE FUNCTION public.wf_block_punch_update()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'Biometric punches cannot be edited. Use a timecard override instead.';
END;
$$;

DROP TRIGGER IF EXISTS wf_block_punch_update ON public.wf_punches;
CREATE TRIGGER wf_block_punch_update
BEFORE UPDATE ON public.wf_punches
FOR EACH ROW
EXECUTE FUNCTION public.wf_block_punch_update();

-- ---------------------------------------------------------------------------
-- Timecard overrides
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_timecard_overrides (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE CASCADE,
  work_date date NOT NULL,
  days_credit numeric CHECK (days_credit IS NULL OR days_credit BETWEEN 0 AND 1),
  ot_hours numeric CHECK (ot_hours IS NULL OR ot_hours BETWEEN 0 AND 24),
  nd_hours numeric CHECK (nd_hours IS NULL OR nd_hours BETWEEN 0 AND 24),
  reason text NOT NULL CHECK (length(trim(reason)) > 0),
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (employee_id, work_date)
);

-- ---------------------------------------------------------------------------
-- Payroll periods and lines
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_payroll_periods (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  date_from date NOT NULL,
  date_to date NOT NULL,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'locked')),
  rules_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
  expense_id uuid REFERENCES public.expenses(id) ON DELETE SET NULL,
  locked_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  locked_at timestamptz,
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (date_to >= date_from),
  CHECK (date_to - date_from <= 31)
);

CREATE INDEX IF NOT EXISTS idx_wf_payroll_periods_dates ON public.wf_payroll_periods(date_from DESC, date_to DESC);

CREATE OR REPLACE FUNCTION public.wf_guard_payroll_period_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.wf_payroll_periods other
    WHERE other.id <> NEW.id
      AND other.date_from <= NEW.date_to
      AND other.date_to >= NEW.date_from
  ) THEN
    RAISE EXCEPTION 'This payroll period overlaps an existing period.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS wf_guard_payroll_period_overlap ON public.wf_payroll_periods;
CREATE TRIGGER wf_guard_payroll_period_overlap
BEFORE INSERT OR UPDATE OF date_from, date_to ON public.wf_payroll_periods
FOR EACH ROW
EXECUTE FUNCTION public.wf_guard_payroll_period_overlap();

CREATE TABLE IF NOT EXISTS public.wf_payroll_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  period_id uuid NOT NULL REFERENCES public.wf_payroll_periods(id) ON DELETE CASCADE,
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE RESTRICT,
  employee_name text NOT NULL,
  biometric_id text NOT NULL DEFAULT '',
  pay_type text NOT NULL DEFAULT 'daily',
  daily_rate numeric NOT NULL DEFAULT 0 CHECK (daily_rate >= 0),
  days numeric NOT NULL DEFAULT 0 CHECK (days >= 0),
  ot_hours numeric NOT NULL DEFAULT 0 CHECK (ot_hours >= 0),
  nd_hours numeric NOT NULL DEFAULT 0 CHECK (nd_hours >= 0),
  reg_holidays numeric NOT NULL DEFAULT 0 CHECK (reg_holidays >= 0),
  special_holidays_worked numeric NOT NULL DEFAULT 0 CHECK (special_holidays_worked >= 0),
  basic_pay numeric NOT NULL DEFAULT 0,
  ot_pay numeric NOT NULL DEFAULT 0,
  nd_pay numeric NOT NULL DEFAULT 0,
  holiday_pay numeric NOT NULL DEFAULT 0,
  gross_pay numeric NOT NULL DEFAULT 0,
  ca_deduction numeric NOT NULL DEFAULT 0 CHECK (ca_deduction >= 0),
  sss numeric NOT NULL DEFAULT 0 CHECK (sss >= 0),
  philhealth numeric NOT NULL DEFAULT 0 CHECK (philhealth >= 0),
  pagibig numeric NOT NULL DEFAULT 0 CHECK (pagibig >= 0),
  other_deductions numeric NOT NULL DEFAULT 0 CHECK (other_deductions >= 0),
  net_pay numeric NOT NULL DEFAULT 0,
  remarks text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (period_id, employee_id)
);

-- ---------------------------------------------------------------------------
-- Cash advances (vale). Balance is always computed from entries.
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.wf_cash_advance_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL REFERENCES public.wf_employees(id) ON DELETE RESTRICT,
  entry_date date NOT NULL,
  type text NOT NULL CHECK (type IN ('advance', 'deduction', 'adjustment')),
  amount numeric NOT NULL CHECK (amount <> 0),
  payroll_period_id uuid REFERENCES public.wf_payroll_periods(id) ON DELETE RESTRICT,
  description text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (type <> 'advance' OR amount > 0),
  CHECK (type <> 'deduction' OR (amount < 0 AND payroll_period_id IS NOT NULL))
);

COMMENT ON COLUMN public.wf_cash_advance_entries.amount IS 'Signed: positive increases what the employee owes, negative reduces it.';

CREATE INDEX IF NOT EXISTS idx_wf_cash_advance_entries_employee ON public.wf_cash_advance_entries(employee_id, entry_date DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_wf_cash_advance_payroll_deduction
  ON public.wf_cash_advance_entries(payroll_period_id, employee_id)
  WHERE type = 'deduction';

-- ---------------------------------------------------------------------------
-- Views (security_invoker so the table RLS still applies)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW public.wf_employee_current_rates
WITH (security_invoker = true) AS
SELECT DISTINCT ON (rate.employee_id)
  rate.employee_id,
  rate.daily_rate,
  rate.effective_from
FROM public.wf_employee_rates rate
WHERE rate.effective_from <= (now() AT TIME ZONE 'Asia/Manila')::date
ORDER BY rate.employee_id, rate.effective_from DESC;

CREATE OR REPLACE VIEW public.wf_cash_advance_balances
WITH (security_invoker = true) AS
SELECT
  entry.employee_id,
  ROUND(SUM(entry.amount), 2) AS balance,
  MAX(entry.entry_date) AS last_entry_date,
  COUNT(*)::integer AS entry_count
FROM public.wf_cash_advance_entries entry
GROUP BY entry.employee_id;

-- ---------------------------------------------------------------------------
-- Permission helpers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.wf_has_any_access()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_manager()
    OR public.has_activity('WF_EMPLOYEES_VIEW')
    OR public.has_activity('WF_EMPLOYEES_MANAGE')
    OR public.has_activity('WF_ATTENDANCE_VIEW')
    OR public.has_activity('WF_ATTENDANCE_IMPORT')
    OR public.has_activity('WF_ATTENDANCE_ADJUST')
    OR public.has_activity('WF_PAYROLL_VIEW')
    OR public.has_activity('WF_PAYROLL_MANAGE')
    OR public.has_activity('WF_PAYROLL_LOCK')
    OR public.has_activity('WF_CASH_ADVANCE_VIEW')
    OR public.has_activity('WF_CASH_ADVANCE_MANAGE')
    OR public.has_activity('WF_SETTINGS_MANAGE');
$$;

CREATE OR REPLACE FUNCTION public.wf_has_payroll_access()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.is_manager()
    OR public.has_activity('WF_PAYROLL_VIEW')
    OR public.has_activity('WF_PAYROLL_MANAGE')
    OR public.has_activity('WF_PAYROLL_LOCK');
$$;

CREATE OR REPLACE FUNCTION public.wf_has_attendance_access()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.wf_has_payroll_access()
    OR public.has_activity('WF_ATTENDANCE_VIEW')
    OR public.has_activity('WF_ATTENDANCE_IMPORT')
    OR public.has_activity('WF_ATTENDANCE_ADJUST');
$$;

-- Overrides inside a locked payroll period would silently disagree with the
-- posted payroll, so they are blocked until a manager unlocks the period.
CREATE OR REPLACE FUNCTION public.wf_guard_locked_override()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  checked_dates date[];
BEGIN
  IF TG_OP = 'INSERT' THEN
    checked_dates := ARRAY[NEW.work_date];
  ELSIF TG_OP = 'UPDATE' THEN
    checked_dates := ARRAY[OLD.work_date, NEW.work_date];
  ELSE
    checked_dates := ARRAY[OLD.work_date];
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.wf_payroll_periods period, unnest(checked_dates) AS checked(work_date)
    WHERE period.status = 'locked'
      AND checked.work_date BETWEEN period.date_from AND period.date_to
  ) THEN
    RAISE EXCEPTION 'This date belongs to a locked payroll period. Ask a manager to unlock it first.';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS wf_guard_locked_override ON public.wf_timecard_overrides;
CREATE TRIGGER wf_guard_locked_override
BEFORE INSERT OR UPDATE OR DELETE ON public.wf_timecard_overrides
FOR EACH ROW
EXECUTE FUNCTION public.wf_guard_locked_override();

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------

ALTER TABLE public.wf_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_shifts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_employees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_employee_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_holidays ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_attendance_imports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_punches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_timecard_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_payroll_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_payroll_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_cash_advance_entries ENABLE ROW LEVEL SECURITY;

-- Settings, shifts and holidays: readable by any workforce user, managed by settings admins.
DROP POLICY IF EXISTS "Workforce users can view settings" ON public.wf_settings;
CREATE POLICY "Workforce users can view settings"
  ON public.wf_settings FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP POLICY IF EXISTS "Settings admins can update settings" ON public.wf_settings;
CREATE POLICY "Settings admins can update settings"
  ON public.wf_settings FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

DROP POLICY IF EXISTS "Workforce users can view shifts" ON public.wf_shifts;
CREATE POLICY "Workforce users can view shifts"
  ON public.wf_shifts FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP POLICY IF EXISTS "Settings admins can insert shifts" ON public.wf_shifts;
CREATE POLICY "Settings admins can insert shifts"
  ON public.wf_shifts FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

DROP POLICY IF EXISTS "Settings admins can update shifts" ON public.wf_shifts;
CREATE POLICY "Settings admins can update shifts"
  ON public.wf_shifts FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

DROP POLICY IF EXISTS "Settings admins can delete shifts" ON public.wf_shifts;
CREATE POLICY "Settings admins can delete shifts"
  ON public.wf_shifts FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

DROP POLICY IF EXISTS "Workforce users can view holidays" ON public.wf_holidays;
CREATE POLICY "Workforce users can view holidays"
  ON public.wf_holidays FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP POLICY IF EXISTS "Settings admins can insert holidays" ON public.wf_holidays;
CREATE POLICY "Settings admins can insert holidays"
  ON public.wf_holidays FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

DROP POLICY IF EXISTS "Settings admins can update holidays" ON public.wf_holidays;
CREATE POLICY "Settings admins can update holidays"
  ON public.wf_holidays FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

DROP POLICY IF EXISTS "Settings admins can delete holidays" ON public.wf_holidays;
CREATE POLICY "Settings admins can delete holidays"
  ON public.wf_holidays FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_SETTINGS_MANAGE'));

-- Employees: names and shifts are visible to every workforce user. No delete (deactivate instead).
DROP POLICY IF EXISTS "Workforce users can view employees" ON public.wf_employees;
CREATE POLICY "Workforce users can view employees"
  ON public.wf_employees FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP POLICY IF EXISTS "Employee managers can insert employees" ON public.wf_employees;
CREATE POLICY "Employee managers can insert employees"
  ON public.wf_employees FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Employee managers can update employees" ON public.wf_employees;
CREATE POLICY "Employee managers can update employees"
  ON public.wf_employees FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

-- Rates: payroll users and employee managers only.
DROP POLICY IF EXISTS "Payroll users can view employee rates" ON public.wf_employee_rates;
CREATE POLICY "Payroll users can view employee rates"
  ON public.wf_employee_rates FOR SELECT TO authenticated
  USING (public.wf_has_payroll_access() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Employee managers can insert employee rates" ON public.wf_employee_rates;
CREATE POLICY "Employee managers can insert employee rates"
  ON public.wf_employee_rates FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Managers can update employee rates" ON public.wf_employee_rates;
CREATE POLICY "Managers can update employee rates"
  ON public.wf_employee_rates FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

DROP POLICY IF EXISTS "Managers can delete employee rates" ON public.wf_employee_rates;
CREATE POLICY "Managers can delete employee rates"
  ON public.wf_employee_rates FOR DELETE TO authenticated
  USING (public.is_manager());

-- Imports and punches: read-only to users; written only by wf_import_punches.
DROP POLICY IF EXISTS "Attendance users can view imports" ON public.wf_attendance_imports;
CREATE POLICY "Attendance users can view imports"
  ON public.wf_attendance_imports FOR SELECT TO authenticated
  USING (public.wf_has_attendance_access());

DROP POLICY IF EXISTS "Attendance users can view punches" ON public.wf_punches;
CREATE POLICY "Attendance users can view punches"
  ON public.wf_punches FOR SELECT TO authenticated
  USING (public.wf_has_attendance_access());

-- Overrides
DROP POLICY IF EXISTS "Attendance users can view overrides" ON public.wf_timecard_overrides;
CREATE POLICY "Attendance users can view overrides"
  ON public.wf_timecard_overrides FOR SELECT TO authenticated
  USING (public.wf_has_attendance_access());

DROP POLICY IF EXISTS "Attendance adjusters can insert overrides" ON public.wf_timecard_overrides;
CREATE POLICY "Attendance adjusters can insert overrides"
  ON public.wf_timecard_overrides FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_ATTENDANCE_ADJUST'));

DROP POLICY IF EXISTS "Attendance adjusters can update overrides" ON public.wf_timecard_overrides;
CREATE POLICY "Attendance adjusters can update overrides"
  ON public.wf_timecard_overrides FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_ATTENDANCE_ADJUST'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_ATTENDANCE_ADJUST'));

DROP POLICY IF EXISTS "Attendance adjusters can delete overrides" ON public.wf_timecard_overrides;
CREATE POLICY "Attendance adjusters can delete overrides"
  ON public.wf_timecard_overrides FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_ATTENDANCE_ADJUST'));

-- Payroll: readable only with WF_PAYROLL_* or manager. Status changes go through RPCs.
DROP POLICY IF EXISTS "Payroll users can view periods" ON public.wf_payroll_periods;
CREATE POLICY "Payroll users can view periods"
  ON public.wf_payroll_periods FOR SELECT TO authenticated
  USING (public.wf_has_payroll_access());

DROP POLICY IF EXISTS "Payroll managers can insert draft periods" ON public.wf_payroll_periods;
CREATE POLICY "Payroll managers can insert draft periods"
  ON public.wf_payroll_periods FOR INSERT TO authenticated
  WITH CHECK (
    status = 'draft' AND expense_id IS NULL AND locked_at IS NULL
    AND (public.is_manager() OR public.has_activity('WF_PAYROLL_MANAGE'))
  );

DROP POLICY IF EXISTS "Payroll managers can update draft periods" ON public.wf_payroll_periods;
CREATE POLICY "Payroll managers can update draft periods"
  ON public.wf_payroll_periods FOR UPDATE TO authenticated
  USING (status = 'draft' AND (public.is_manager() OR public.has_activity('WF_PAYROLL_MANAGE')))
  WITH CHECK (
    status = 'draft' AND expense_id IS NULL AND locked_at IS NULL
    AND (public.is_manager() OR public.has_activity('WF_PAYROLL_MANAGE'))
  );

DROP POLICY IF EXISTS "Payroll managers can delete draft periods" ON public.wf_payroll_periods;
CREATE POLICY "Payroll managers can delete draft periods"
  ON public.wf_payroll_periods FOR DELETE TO authenticated
  USING (status = 'draft' AND (public.is_manager() OR public.has_activity('WF_PAYROLL_MANAGE')));

DROP POLICY IF EXISTS "Payroll users can view lines" ON public.wf_payroll_lines;
CREATE POLICY "Payroll users can view lines"
  ON public.wf_payroll_lines FOR SELECT TO authenticated
  USING (public.wf_has_payroll_access());

-- Cash advances: users add advances and adjustments; payroll deductions come only from wf_lock_payroll.
DROP POLICY IF EXISTS "Cash advance users can view entries" ON public.wf_cash_advance_entries;
CREATE POLICY "Cash advance users can view entries"
  ON public.wf_cash_advance_entries FOR SELECT TO authenticated
  USING (
    public.wf_has_payroll_access()
    OR public.has_activity('WF_CASH_ADVANCE_VIEW')
    OR public.has_activity('WF_CASH_ADVANCE_MANAGE')
  );

DROP POLICY IF EXISTS "Cash advance managers can insert entries" ON public.wf_cash_advance_entries;
CREATE POLICY "Cash advance managers can insert entries"
  ON public.wf_cash_advance_entries FOR INSERT TO authenticated
  WITH CHECK (
    type IN ('advance', 'adjustment')
    AND payroll_period_id IS NULL
    AND (public.is_manager() OR public.has_activity('WF_CASH_ADVANCE_MANAGE'))
  );

-- ---------------------------------------------------------------------------
-- updated_at + audit triggers (punches are excluded: thousands of immutable rows per import)
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  table_name_value text;
BEGIN
  FOREACH table_name_value IN ARRAY ARRAY[
    'wf_settings', 'wf_shifts', 'wf_employees', 'wf_employee_rates', 'wf_holidays',
    'wf_timecard_overrides', 'wf_payroll_periods'
  ] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS set_%1$s_updated_at ON public.%1$I', table_name_value);
    EXECUTE format(
      'CREATE TRIGGER set_%1$s_updated_at BEFORE UPDATE ON public.%1$I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at()',
      table_name_value
    );
  END LOOP;

  FOREACH table_name_value IN ARRAY ARRAY[
    'wf_settings', 'wf_shifts', 'wf_employees', 'wf_employee_rates', 'wf_holidays',
    'wf_attendance_imports', 'wf_timecard_overrides', 'wf_payroll_periods',
    'wf_payroll_lines', 'wf_cash_advance_entries'
  ] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS audit_%1$s ON public.%1$I', table_name_value);
    EXECUTE format(
      'CREATE TRIGGER audit_%1$s AFTER INSERT OR UPDATE OR DELETE ON public.%1$I FOR EACH ROW EXECUTE FUNCTION public.record_audit_log()',
      table_name_value
    );
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- RPC: import punches parsed in the browser
-- p_records: [{ "biometric_id": "2", "name": "DAVID, ALBERT", "dept": "NONE",
--               "days": [{ "date": "2026-10-01", "punches": ["07:05", "16:10"] }] }]
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.wf_normalize_biometric_id(p_value text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN btrim(COALESCE(p_value, '')) = '' THEN ''
    ELSE COALESCE(NULLIF(ltrim(btrim(p_value), '0'), ''), '0')
  END;
$$;

CREATE OR REPLACE FUNCTION public.wf_import_punches(
  p_file_name text,
  p_file_sha256 text,
  p_records jsonb,
  p_page_count integer DEFAULT 0,
  p_unparsed_pages integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  import_row public.wf_attendance_imports%ROWTYPE;
  record_item jsonb;
  day_item jsonb;
  punch_item jsonb;
  bio_id text;
  employee_name text;
  employee_dept text;
  selected_employee_id uuid;
  inserted_count integer;
  created_count integer := 0;
  employee_total integer := 0;
  punch_total integer := 0;
  punch_inserted integer := 0;
  min_date date;
  max_date date;
  day_value date;
  punch_text text;
  existing_import public.wf_attendance_imports%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('WF_ATTENDANCE_IMPORT')) THEN
    RAISE EXCEPTION 'Not authorized to import attendance.';
  END IF;
  IF p_file_sha256 IS NULL OR p_file_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invalid file fingerprint.';
  END IF;
  IF p_records IS NULL OR jsonb_typeof(p_records) <> 'array' OR jsonb_array_length(p_records) = 0 THEN
    RAISE EXCEPTION 'The file has no employee records to import.';
  END IF;

  SELECT * INTO existing_import FROM public.wf_attendance_imports WHERE file_sha256 = p_file_sha256;
  IF FOUND THEN
    RAISE EXCEPTION 'This file was already imported on % (%).',
      to_char(existing_import.created_at AT TIME ZONE 'Asia/Manila', 'YYYY-MM-DD HH24:MI'),
      existing_import.file_name;
  END IF;

  INSERT INTO public.wf_attendance_imports (file_name, file_sha256, page_count, unparsed_pages, imported_by)
  VALUES (left(COALESCE(NULLIF(trim(p_file_name), ''), 'attendance.pdf'), 255), p_file_sha256,
          GREATEST(COALESCE(p_page_count, 0), 0), GREATEST(COALESCE(p_unparsed_pages, 0), 0), auth.uid())
  RETURNING * INTO import_row;

  FOR record_item IN SELECT value FROM jsonb_array_elements(p_records) LOOP
    bio_id := public.wf_normalize_biometric_id(record_item->>'biometric_id');
    IF bio_id = '' OR bio_id !~ '^[0-9A-Za-z-]+$' THEN
      RAISE EXCEPTION 'Invalid biometric ID "%".', record_item->>'biometric_id';
    END IF;
    employee_name := COALESCE(NULLIF(trim(record_item->>'name'), ''), 'Biometric ' || bio_id);
    employee_dept := COALESCE(NULLIF(trim(record_item->>'dept'), ''), '');
    IF upper(employee_dept) = 'NONE' THEN employee_dept := ''; END IF;
    employee_total := employee_total + 1;

    -- Never overwrite an existing employee: names differ between sources.
    INSERT INTO public.wf_employees (biometric_id, full_name, department, created_by)
    VALUES (bio_id, employee_name, employee_dept, auth.uid())
    ON CONFLICT (biometric_id) DO NOTHING;
    GET DIAGNOSTICS inserted_count = ROW_COUNT;
    created_count := created_count + inserted_count;

    SELECT id INTO selected_employee_id FROM public.wf_employees WHERE biometric_id = bio_id;

    FOR day_item IN SELECT value FROM jsonb_array_elements(COALESCE(record_item->'days', '[]'::jsonb)) LOOP
      IF COALESCE(day_item->>'date', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN
        RAISE EXCEPTION 'Invalid attendance date "%".', day_item->>'date';
      END IF;
      day_value := (day_item->>'date')::date;
      min_date := LEAST(COALESCE(min_date, day_value), day_value);
      max_date := GREATEST(COALESCE(max_date, day_value), day_value);

      FOR punch_item IN SELECT value FROM jsonb_array_elements(COALESCE(day_item->'punches', '[]'::jsonb)) LOOP
        punch_text := punch_item #>> '{}';
        IF punch_text !~ '^([01]?\d|2[0-3]):[0-5]\d$' THEN
          RAISE EXCEPTION 'Invalid punch time "%" on %.', punch_text, day_value;
        END IF;
        punch_total := punch_total + 1;
        INSERT INTO public.wf_punches (employee_id, punched_at, import_id, source)
        VALUES (selected_employee_id, day_value + punch_text::time, import_row.id, 'pdf')
        ON CONFLICT (employee_id, punched_at) DO NOTHING;
        GET DIAGNOSTICS inserted_count = ROW_COUNT;
        punch_inserted := punch_inserted + inserted_count;
      END LOOP;
    END LOOP;
  END LOOP;

  UPDATE public.wf_attendance_imports
  SET date_from = min_date,
      date_to = max_date,
      employee_count = employee_total,
      employees_created = created_count,
      punch_count = punch_total,
      punches_inserted = punch_inserted
  WHERE id = import_row.id
  RETURNING * INTO import_row;

  RETURN jsonb_build_object(
    'import_id', import_row.id,
    'date_from', import_row.date_from,
    'date_to', import_row.date_to,
    'employees', employee_total,
    'employees_created', created_count,
    'punches', punch_total,
    'punches_inserted', punch_inserted,
    'punches_skipped', punch_total - punch_inserted
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- RPC: save the editable payroll register (draft only, atomic replace)
-- ---------------------------------------------------------------------------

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
    gross_pay numeric, ca_deduction numeric, sss numeric, philhealth numeric, pagibig numeric,
    other_deductions numeric, net_pay numeric
  )
  WHERE abs(COALESCE(line.gross_pay, 0) - (COALESCE(line.basic_pay, 0) + COALESCE(line.ot_pay, 0) + COALESCE(line.nd_pay, 0) + COALESCE(line.holiday_pay, 0))) > 0.011
     OR abs(COALESCE(line.net_pay, 0) - (COALESCE(line.gross_pay, 0) - COALESCE(line.ca_deduction, 0) - COALESCE(line.sss, 0)
          - COALESCE(line.philhealth, 0) - COALESCE(line.pagibig, 0) - COALESCE(line.other_deductions, 0))) > 0.011
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'Payroll totals for % do not add up. Recompute and save again.', bad_line.employee_name;
  END IF;

  DELETE FROM public.wf_payroll_lines WHERE period_id = p_period_id;

  INSERT INTO public.wf_payroll_lines (
    period_id, employee_id, employee_name, biometric_id, pay_type, daily_rate,
    days, ot_hours, nd_hours, reg_holidays, special_holidays_worked,
    basic_pay, ot_pay, nd_pay, holiday_pay, gross_pay,
    ca_deduction, sss, philhealth, pagibig, other_deductions, net_pay, remarks
  )
  SELECT
    p_period_id, line.employee_id, COALESCE(NULLIF(trim(line.employee_name), ''), employee.full_name),
    COALESCE(line.biometric_id, employee.biometric_id), COALESCE(line.pay_type, employee.pay_type),
    COALESCE(line.daily_rate, 0),
    COALESCE(line.days, 0), COALESCE(line.ot_hours, 0), COALESCE(line.nd_hours, 0),
    COALESCE(line.reg_holidays, 0), COALESCE(line.special_holidays_worked, 0),
    ROUND(COALESCE(line.basic_pay, 0), 2), ROUND(COALESCE(line.ot_pay, 0), 2), ROUND(COALESCE(line.nd_pay, 0), 2),
    ROUND(COALESCE(line.holiday_pay, 0), 2), ROUND(COALESCE(line.gross_pay, 0), 2),
    ROUND(COALESCE(line.ca_deduction, 0), 2), ROUND(COALESCE(line.sss, 0), 2), ROUND(COALESCE(line.philhealth, 0), 2),
    ROUND(COALESCE(line.pagibig, 0), 2), ROUND(COALESCE(line.other_deductions, 0), 2), ROUND(COALESCE(line.net_pay, 0), 2),
    COALESCE(line.remarks, '')
  FROM jsonb_to_recordset(p_lines) AS line(
    employee_id uuid, employee_name text, biometric_id text, pay_type text, daily_rate numeric,
    days numeric, ot_hours numeric, nd_hours numeric, reg_holidays numeric, special_holidays_worked numeric,
    basic_pay numeric, ot_pay numeric, nd_pay numeric, holiday_pay numeric, gross_pay numeric,
    ca_deduction numeric, sss numeric, philhealth numeric, pagibig numeric, other_deductions numeric,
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

-- ---------------------------------------------------------------------------
-- RPC: lock payroll, deduct cash advances and post net pay to Expenses
-- ---------------------------------------------------------------------------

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

-- ---------------------------------------------------------------------------
-- RPC: unlock payroll (manager only) - removes its deductions and expense
-- ---------------------------------------------------------------------------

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

REVOKE ALL ON FUNCTION public.wf_import_punches(text, text, jsonb, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.wf_save_payroll_lines(uuid, jsonb, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.wf_lock_payroll(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.wf_unlock_payroll(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.wf_import_punches(text, text, jsonb, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.wf_save_payroll_lines(uuid, jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.wf_lock_payroll(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.wf_unlock_payroll(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Access control registration (module WORKFORCE)
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  workforce_module_id uuid;
  manager_group_id uuid;
  sub_module_spec record;
  selected_sub_module_id uuid;
  activity_spec record;
  selected_activity_id uuid;
  activity_codes text[] := ARRAY[
    'WF_EMPLOYEES_VIEW', 'WF_EMPLOYEES_MANAGE',
    'WF_ATTENDANCE_VIEW', 'WF_ATTENDANCE_IMPORT', 'WF_ATTENDANCE_ADJUST',
    'WF_PAYROLL_VIEW', 'WF_PAYROLL_MANAGE', 'WF_PAYROLL_LOCK',
    'WF_CASH_ADVANCE_VIEW', 'WF_CASH_ADVANCE_MANAGE',
    'WF_SETTINGS_MANAGE'
  ];
BEGIN
  IF to_regclass('public.sys_module') IS NULL
    OR to_regclass('public.sys_sub_module') IS NULL
    OR to_regclass('public.sys_activity') IS NULL
    OR to_regclass('public.sys_user_group') IS NULL
    OR to_regclass('public.sys_map_user_group_activity') IS NULL THEN
    RETURN;
  END IF;

  SELECT id INTO workforce_module_id FROM public.sys_module WHERE code = 'WORKFORCE' LIMIT 1;

  IF workforce_module_id IS NULL THEN
    INSERT INTO public.sys_module (code, name, sort_order, is_active)
    VALUES ('WORKFORCE', 'Workforce', 90, true)
    RETURNING id INTO workforce_module_id;
  ELSE
    UPDATE public.sys_module
    SET name = 'Workforce', sort_order = 90, is_active = true, updated_at = now()
    WHERE id = workforce_module_id;
  END IF;

  FOR sub_module_spec IN
    SELECT * FROM (VALUES
      ('WF_EMPLOYEES', 'Employees', 'workforce-employees', 10),
      ('WF_ATTENDANCE', 'Attendance', 'workforce-attendance', 20),
      ('WF_PAYROLL', 'Payroll', 'workforce-payroll', 30),
      ('WF_CASH_ADVANCES', 'Cash Advances', 'workforce-cash-advances', 40),
      ('WF_SETTINGS', 'Workforce Settings', 'workforce-settings', 50)
    ) AS spec(code, name, nav_section, sort_order)
  LOOP
    SELECT id INTO selected_sub_module_id
    FROM public.sys_sub_module
    WHERE code = sub_module_spec.code OR nav_section = sub_module_spec.nav_section
    LIMIT 1;

    IF selected_sub_module_id IS NULL THEN
      INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
      VALUES (workforce_module_id, sub_module_spec.code, sub_module_spec.name, sub_module_spec.nav_section, sub_module_spec.sort_order, true);
    ELSE
      UPDATE public.sys_sub_module
      SET module_id = workforce_module_id,
          code = sub_module_spec.code,
          name = sub_module_spec.name,
          nav_section = sub_module_spec.nav_section,
          sort_order = sub_module_spec.sort_order,
          is_active = true,
          updated_at = now()
      WHERE id = selected_sub_module_id;
    END IF;
  END LOOP;

  FOR activity_spec IN
    SELECT * FROM (VALUES
      ('WF_EMPLOYEES_VIEW', 'WF_EMPLOYEES', 'View Employees', 'view'),
      ('WF_EMPLOYEES_MANAGE', 'WF_EMPLOYEES', 'Manage Employees and Rates', 'manage'),
      ('WF_ATTENDANCE_VIEW', 'WF_ATTENDANCE', 'View Attendance and Timecards', 'view'),
      ('WF_ATTENDANCE_IMPORT', 'WF_ATTENDANCE', 'Import Biometric Attendance', 'add'),
      ('WF_ATTENDANCE_ADJUST', 'WF_ATTENDANCE', 'Adjust Timecards', 'edit'),
      ('WF_PAYROLL_VIEW', 'WF_PAYROLL', 'View Payroll', 'view'),
      ('WF_PAYROLL_MANAGE', 'WF_PAYROLL', 'Prepare Payroll', 'edit'),
      ('WF_PAYROLL_LOCK', 'WF_PAYROLL', 'Lock and Post Payroll', 'manage'),
      ('WF_CASH_ADVANCE_VIEW', 'WF_CASH_ADVANCES', 'View Cash Advances', 'view'),
      ('WF_CASH_ADVANCE_MANAGE', 'WF_CASH_ADVANCES', 'Record Cash Advances', 'add'),
      ('WF_SETTINGS_MANAGE', 'WF_SETTINGS', 'Manage Pay Rules, Shifts and Holidays', 'manage')
    ) AS spec(code, sub_module_code, name, action)
  LOOP
    SELECT id INTO selected_sub_module_id FROM public.sys_sub_module WHERE code = activity_spec.sub_module_code LIMIT 1;
    SELECT id INTO selected_activity_id FROM public.sys_activity WHERE code = activity_spec.code LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (selected_sub_module_id, activity_spec.code, activity_spec.name, activity_spec.action,
              array_position(activity_codes, activity_spec.code), true);
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = selected_sub_module_id,
          is_active = true,
          updated_at = now()
      WHERE id = selected_activity_id;
    END IF;
  END LOOP;

  SELECT id INTO manager_group_id FROM public.sys_user_group WHERE code = 'manager' LIMIT 1;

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

NOTIFY pgrst, 'reload schema';
