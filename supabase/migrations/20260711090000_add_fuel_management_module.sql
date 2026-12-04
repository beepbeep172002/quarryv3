/*
  # Phase 1.2 Fuel Management

  Independent fuel inventory module. Fuel purchases intentionally do not create
  expense records; the fuel ledger is the source of truth for fuel stock.
*/

ALTER TABLE public.trucks
  ADD COLUMN IF NOT EXISTS is_hauler boolean NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS idx_trucks_is_hauler ON public.trucks(is_hauler);

CREATE TABLE IF NOT EXISTS public.fuel_branches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  company_name text NOT NULL DEFAULT 'JAFCOR',
  is_default boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.fuel_inventory_state (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id uuid NOT NULL REFERENCES public.fuel_branches(id),
  current_liters numeric NOT NULL DEFAULT 0 CHECK (current_liters >= 0),
  weighted_average_cost numeric NOT NULL DEFAULT 0 CHECK (weighted_average_cost >= 0),
  inventory_value numeric NOT NULL DEFAULT 0 CHECK (inventory_value >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (branch_id)
);

CREATE TABLE IF NOT EXISTS public.fuel_purchases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id uuid NOT NULL REFERENCES public.fuel_branches(id),
  purchase_date date NOT NULL DEFAULT CURRENT_DATE,
  supplier text NOT NULL,
  reference_no text NOT NULL DEFAULT '',
  liters numeric NOT NULL CHECK (liters > 0),
  unit_cost numeric NOT NULL CHECK (unit_cost >= 0),
  total_amount numeric NOT NULL CHECK (total_amount >= 0),
  remarks text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.fuel_issuances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id uuid NOT NULL REFERENCES public.fuel_branches(id),
  issuance_date date NOT NULL DEFAULT CURRENT_DATE,
  category text NOT NULL,
  issued_to text NOT NULL,
  truck_id uuid REFERENCES public.trucks(id) ON DELETE SET NULL,
  reference_no text NOT NULL DEFAULT '',
  liters numeric NOT NULL CHECK (liters > 0),
  unit_cost_snapshot numeric NOT NULL CHECK (unit_cost_snapshot >= 0),
  total_value numeric NOT NULL CHECK (total_value >= 0),
  remarks text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.fuel_inventory_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id uuid NOT NULL REFERENCES public.fuel_branches(id),
  movement_date date NOT NULL DEFAULT CURRENT_DATE,
  movement_type text NOT NULL CHECK (movement_type IN ('OPENING_BALANCE', 'PURCHASE', 'ISSUANCE', 'ADJUSTMENT', 'REVERSAL')),
  source_table text,
  source_id uuid,
  reference_no text NOT NULL DEFAULT '',
  description text NOT NULL DEFAULT '',
  liters_delta numeric NOT NULL,
  unit_cost numeric NOT NULL DEFAULT 0 CHECK (unit_cost >= 0),
  value_delta numeric NOT NULL DEFAULT 0,
  balance_liters_after numeric NOT NULL CHECK (balance_liters_after >= 0),
  weighted_average_cost_after numeric NOT NULL CHECK (weighted_average_cost_after >= 0),
  inventory_value_after numeric NOT NULL CHECK (inventory_value_after >= 0),
  reversal_of_ledger_id uuid REFERENCES public.fuel_inventory_ledger(id),
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_fuel_purchases_branch_date ON public.fuel_purchases(branch_id, purchase_date DESC);
CREATE INDEX IF NOT EXISTS idx_fuel_issuances_branch_date ON public.fuel_issuances(branch_id, issuance_date DESC);
CREATE INDEX IF NOT EXISTS idx_fuel_issuances_truck ON public.fuel_issuances(truck_id);
CREATE INDEX IF NOT EXISTS idx_fuel_inventory_ledger_branch_date ON public.fuel_inventory_ledger(branch_id, movement_date DESC, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_fuel_inventory_ledger_source ON public.fuel_inventory_ledger(source_table, source_id);

ALTER TABLE public.fuel_branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fuel_inventory_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fuel_purchases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fuel_issuances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fuel_inventory_ledger ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "App users can view fuel branches" ON public.fuel_branches;
CREATE POLICY "App users can view fuel branches"
  ON public.fuel_branches FOR SELECT
  TO authenticated
  USING (EXISTS (SELECT 1 FROM public.app_users WHERE id = auth.uid()));

DROP POLICY IF EXISTS "App users can view fuel inventory state" ON public.fuel_inventory_state;
CREATE POLICY "App users can view fuel inventory state"
  ON public.fuel_inventory_state FOR SELECT
  TO authenticated
  USING (EXISTS (SELECT 1 FROM public.app_users WHERE id = auth.uid()));

DROP POLICY IF EXISTS "App users can view fuel purchases" ON public.fuel_purchases;
CREATE POLICY "App users can view fuel purchases"
  ON public.fuel_purchases FOR SELECT
  TO authenticated
  USING (EXISTS (SELECT 1 FROM public.app_users WHERE id = auth.uid()));

DROP POLICY IF EXISTS "App users can view fuel issuances" ON public.fuel_issuances;
CREATE POLICY "App users can view fuel issuances"
  ON public.fuel_issuances FOR SELECT
  TO authenticated
  USING (EXISTS (SELECT 1 FROM public.app_users WHERE id = auth.uid()));

DROP POLICY IF EXISTS "App users can view fuel ledger" ON public.fuel_inventory_ledger;
CREATE POLICY "App users can view fuel ledger"
  ON public.fuel_inventory_ledger FOR SELECT
  TO authenticated
  USING (EXISTS (SELECT 1 FROM public.app_users WHERE id = auth.uid()));

DROP TRIGGER IF EXISTS set_fuel_branches_updated_at ON public.fuel_branches;
CREATE TRIGGER set_fuel_branches_updated_at
BEFORE UPDATE ON public.fuel_branches
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS set_fuel_inventory_state_updated_at ON public.fuel_inventory_state;
CREATE TRIGGER set_fuel_inventory_state_updated_at
BEFORE UPDATE ON public.fuel_inventory_state
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS set_fuel_purchases_updated_at ON public.fuel_purchases;
CREATE TRIGGER set_fuel_purchases_updated_at
BEFORE UPDATE ON public.fuel_purchases
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS set_fuel_issuances_updated_at ON public.fuel_issuances;
CREATE TRIGGER set_fuel_issuances_updated_at
BEFORE UPDATE ON public.fuel_issuances
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_fuel_branches ON public.fuel_branches;
CREATE TRIGGER audit_fuel_branches
AFTER INSERT OR UPDATE OR DELETE ON public.fuel_branches
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DROP TRIGGER IF EXISTS audit_fuel_inventory_state ON public.fuel_inventory_state;
CREATE TRIGGER audit_fuel_inventory_state
AFTER INSERT OR UPDATE OR DELETE ON public.fuel_inventory_state
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DROP TRIGGER IF EXISTS audit_fuel_purchases ON public.fuel_purchases;
CREATE TRIGGER audit_fuel_purchases
AFTER INSERT OR UPDATE OR DELETE ON public.fuel_purchases
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DROP TRIGGER IF EXISTS audit_fuel_issuances ON public.fuel_issuances;
CREATE TRIGGER audit_fuel_issuances
AFTER INSERT OR UPDATE OR DELETE ON public.fuel_issuances
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DROP TRIGGER IF EXISTS audit_fuel_inventory_ledger ON public.fuel_inventory_ledger;
CREATE TRIGGER audit_fuel_inventory_ledger
AFTER INSERT OR UPDATE OR DELETE ON public.fuel_inventory_ledger
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

INSERT INTO public.fuel_branches (name, company_name, is_default)
SELECT 'Main Branch', 'JAFCOR', true
WHERE NOT EXISTS (SELECT 1 FROM public.fuel_branches);

INSERT INTO public.fuel_inventory_state (branch_id)
SELECT id
FROM public.fuel_branches branch
WHERE NOT EXISTS (
  SELECT 1
  FROM public.fuel_inventory_state state
  WHERE state.branch_id = branch.id
);

CREATE OR REPLACE FUNCTION public.ensure_fuel_state(target_branch_id uuid)
RETURNS public.fuel_inventory_state
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  state_row public.fuel_inventory_state%ROWTYPE;
BEGIN
  INSERT INTO public.fuel_inventory_state (branch_id)
  VALUES (target_branch_id)
  ON CONFLICT (branch_id) DO NOTHING;

  SELECT *
    INTO state_row
  FROM public.fuel_inventory_state
  WHERE branch_id = target_branch_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fuel branch not found.';
  END IF;

  RETURN state_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_fuel_purchase(
  p_branch_id uuid,
  p_purchase_date date,
  p_supplier text,
  p_reference_no text,
  p_liters numeric,
  p_unit_cost numeric,
  p_remarks text DEFAULT ''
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
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Not authorized to create fuel purchases.';
  END IF;

  IF p_liters <= 0 OR p_unit_cost < 0 THEN
    RAISE EXCEPTION 'Fuel liters and unit cost are invalid.';
  END IF;

  state_row := public.ensure_fuel_state(p_branch_id);
  movement_value := ROUND(p_liters * p_unit_cost, 2);
  next_liters := state_row.current_liters + p_liters;
  next_value := state_row.inventory_value + movement_value;
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

  INSERT INTO public.fuel_purchases (
    branch_id, purchase_date, supplier, reference_no, liters, unit_cost, total_amount, remarks, created_by
  )
  VALUES (
    p_branch_id,
    COALESCE(p_purchase_date, CURRENT_DATE),
    TRIM(p_supplier),
    COALESCE(TRIM(p_reference_no), ''),
    p_liters,
    p_unit_cost,
    movement_value,
    COALESCE(p_remarks, ''),
    auth.uid()
  )
  RETURNING * INTO purchase_row;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters,
      inventory_value = next_value,
      weighted_average_cost = next_average
  WHERE branch_id = p_branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
    liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
    inventory_value_after, created_by
  )
  VALUES (
    p_branch_id,
    purchase_row.purchase_date,
    'PURCHASE',
    'fuel_purchases',
    purchase_row.id,
    purchase_row.reference_no,
    'Fuel purchase from ' || purchase_row.supplier,
    p_liters,
    p_unit_cost,
    movement_value,
    next_liters,
    next_average,
    next_value,
    auth.uid()
  );

  RETURN purchase_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_fuel_issuance(
  p_branch_id uuid,
  p_issuance_date date,
  p_category text,
  p_issued_to text,
  p_truck_id uuid,
  p_reference_no text,
  p_liters numeric,
  p_remarks text DEFAULT ''
)
RETURNS public.fuel_issuances
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  state_row public.fuel_inventory_state%ROWTYPE;
  issuance_row public.fuel_issuances%ROWTYPE;
  movement_value numeric;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Not authorized to issue fuel.';
  END IF;

  IF p_liters <= 0 THEN
    RAISE EXCEPTION 'Fuel liters are invalid.';
  END IF;

  state_row := public.ensure_fuel_state(p_branch_id);

  IF state_row.current_liters < p_liters THEN
    RAISE EXCEPTION 'Insufficient fuel inventory. Available: % L', state_row.current_liters;
  END IF;

  movement_value := ROUND(p_liters * state_row.weighted_average_cost, 2);
  next_liters := state_row.current_liters - p_liters;
  next_value := GREATEST(state_row.inventory_value - movement_value, 0);
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

  INSERT INTO public.fuel_issuances (
    branch_id, issuance_date, category, issued_to, truck_id, reference_no, liters,
    unit_cost_snapshot, total_value, remarks, created_by
  )
  VALUES (
    p_branch_id,
    COALESCE(p_issuance_date, CURRENT_DATE),
    TRIM(p_category),
    TRIM(p_issued_to),
    p_truck_id,
    COALESCE(TRIM(p_reference_no), ''),
    p_liters,
    state_row.weighted_average_cost,
    movement_value,
    COALESCE(p_remarks, ''),
    auth.uid()
  )
  RETURNING * INTO issuance_row;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters,
      inventory_value = next_value,
      weighted_average_cost = next_average
  WHERE branch_id = p_branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
    liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
    inventory_value_after, created_by
  )
  VALUES (
    p_branch_id,
    issuance_row.issuance_date,
    'ISSUANCE',
    'fuel_issuances',
    issuance_row.id,
    issuance_row.reference_no,
    'Fuel issued to ' || issuance_row.issued_to,
    -p_liters,
    state_row.weighted_average_cost,
    -movement_value,
    next_liters,
    next_average,
    next_value,
    auth.uid()
  );

  RETURN issuance_row;
END;
$$;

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
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Not authorized to adjust fuel inventory.';
  END IF;

  IF p_liters_delta = 0 THEN
    RAISE EXCEPTION 'Adjustment liters cannot be zero.';
  END IF;

  state_row := public.ensure_fuel_state(p_branch_id);
  movement_value := ROUND(p_liters_delta * GREATEST(p_unit_cost, 0), 2);
  next_liters := state_row.current_liters + p_liters_delta;

  IF next_liters < 0 THEN
    RAISE EXCEPTION 'Adjustment would create negative fuel inventory.';
  END IF;

  next_value := GREATEST(state_row.inventory_value + movement_value, 0);
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;
  movement_kind := CASE WHEN p_is_opening_balance THEN 'OPENING_BALANCE' ELSE 'ADJUSTMENT' END;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters,
      inventory_value = next_value,
      weighted_average_cost = next_average
  WHERE branch_id = p_branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
    liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
    inventory_value_after, created_by
  )
  VALUES (
    p_branch_id,
    COALESCE(p_movement_date, CURRENT_DATE),
    movement_kind,
    'fuel_inventory_adjustments',
    NULL,
    COALESCE(TRIM(p_reference_no), ''),
    COALESCE(NULLIF(TRIM(p_description), ''), movement_kind),
    p_liters_delta,
    GREATEST(p_unit_cost, 0),
    movement_value,
    next_liters,
    next_average,
    next_value,
    auth.uid()
  )
  RETURNING * INTO ledger_row;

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
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Not authorized to reverse fuel movements.';
  END IF;

  SELECT *
    INTO original_row
  FROM public.fuel_inventory_ledger
  WHERE id = p_ledger_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fuel movement not found.';
  END IF;

  IF original_row.movement_type = 'REVERSAL' THEN
    RAISE EXCEPTION 'Reversal movements cannot be reversed.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.fuel_inventory_ledger WHERE reversal_of_ledger_id = p_ledger_id) THEN
    RAISE EXCEPTION 'Fuel movement has already been reversed.';
  END IF;

  state_row := public.ensure_fuel_state(original_row.branch_id);
  next_liters := state_row.current_liters - original_row.liters_delta;
  next_value := GREATEST(state_row.inventory_value - original_row.value_delta, 0);

  IF next_liters < 0 THEN
    RAISE EXCEPTION 'Reversal would create negative fuel inventory.';
  END IF;

  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

  UPDATE public.fuel_inventory_state
  SET current_liters = next_liters,
      inventory_value = next_value,
      weighted_average_cost = next_average
  WHERE branch_id = original_row.branch_id;

  INSERT INTO public.fuel_inventory_ledger (
    branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
    liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
    inventory_value_after, reversal_of_ledger_id, created_by
  )
  VALUES (
    original_row.branch_id,
    CURRENT_DATE,
    'REVERSAL',
    'fuel_inventory_ledger',
    original_row.id,
    original_row.reference_no,
    COALESCE(NULLIF(TRIM(p_reason), ''), 'Reversal'),
    -original_row.liters_delta,
    original_row.unit_cost,
    -original_row.value_delta,
    next_liters,
    next_average,
    next_value,
    original_row.id,
    auth.uid()
  )
  RETURNING * INTO ledger_row;

  RETURN ledger_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_fuel_purchase(uuid, date, text, text, numeric, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_fuel_issuance(uuid, date, text, text, uuid, text, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_fuel_adjustment(uuid, date, numeric, numeric, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_fuel_movement(uuid, text) TO authenticated;

DO $$
DECLARE
  fuel_module_id uuid;
  fuel_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'FUEL_VIEW',
    'FUEL_PURCHASE_ADD',
    'FUEL_ISSUANCE_ADD',
    'FUEL_ADJUST',
    'FUEL_EXPORT'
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

  SELECT id INTO fuel_module_id FROM public.sys_module WHERE code = 'FUEL_MANAGEMENT' LIMIT 1;
  IF fuel_module_id IS NULL THEN
    INSERT INTO public.sys_module (code, name, sort_order, is_active)
    VALUES ('FUEL_MANAGEMENT', 'Fuel Management', 60, true)
    RETURNING id INTO fuel_module_id;
  END IF;

  SELECT id INTO fuel_sub_module_id FROM public.sys_sub_module WHERE code = 'FUEL_MANAGEMENT_MAIN' LIMIT 1;
  IF fuel_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (fuel_module_id, 'FUEL_MANAGEMENT_MAIN', 'Fuel Management', 'fuel-management', 10, true)
    RETURNING id INTO fuel_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id FROM public.sys_activity WHERE code = activity_code LIMIT 1;
    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        fuel_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'FUEL_VIEW' THEN 'View Fuel Management'
          WHEN 'FUEL_PURCHASE_ADD' THEN 'Add Fuel Purchases'
          WHEN 'FUEL_ISSUANCE_ADD' THEN 'Issue Fuel'
          WHEN 'FUEL_ADJUST' THEN 'Adjust Fuel Inventory'
          ELSE 'Export Fuel Data'
        END,
        CASE activity_code
          WHEN 'FUEL_VIEW' THEN 'view'
          WHEN 'FUEL_PURCHASE_ADD' THEN 'create'
          WHEN 'FUEL_ISSUANCE_ADD' THEN 'create'
          WHEN 'FUEL_ADJUST' THEN 'update'
          ELSE 'export'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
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
