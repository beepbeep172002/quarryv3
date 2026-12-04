/*
  # Company equipment fuel targets

  Adds a DB-backed company equipment masterlist and lets fuel issuances point to
  structured equipment records when the category is Company Equipment.
*/

CREATE TABLE IF NOT EXISTS public.company_equipment (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  branch_id uuid REFERENCES public.fuel_branches(id) ON DELETE SET NULL,
  name text NOT NULL,
  equipment_type text NOT NULL DEFAULT 'Other',
  plate_or_code text NOT NULL DEFAULT '',
  operator_name text NOT NULL DEFAULT '',
  notes text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.fuel_issuances
  ADD COLUMN IF NOT EXISTS company_equipment_id uuid REFERENCES public.company_equipment(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_company_equipment_branch_active
  ON public.company_equipment(branch_id, is_active, equipment_type, name);

CREATE INDEX IF NOT EXISTS idx_company_equipment_name
  ON public.company_equipment(name);

CREATE INDEX IF NOT EXISTS idx_fuel_issuances_company_equipment
  ON public.fuel_issuances(company_equipment_id);

ALTER TABLE public.company_equipment ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view company equipment" ON public.company_equipment;
CREATE POLICY "Users can view company equipment"
  ON public.company_equipment FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('FUEL_VIEW')
    OR public.has_activity('FUEL_ISSUANCE_ADD')
    OR public.has_activity('FUEL_EQUIPMENT_MANAGE')
  );

DROP POLICY IF EXISTS "Users can insert company equipment" ON public.company_equipment;
CREATE POLICY "Users can insert company equipment"
  ON public.company_equipment FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('FUEL_EQUIPMENT_MANAGE')
  );

DROP POLICY IF EXISTS "Users can update company equipment" ON public.company_equipment;
CREATE POLICY "Users can update company equipment"
  ON public.company_equipment FOR UPDATE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('FUEL_EQUIPMENT_MANAGE')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('FUEL_EQUIPMENT_MANAGE')
  );

DROP TRIGGER IF EXISTS set_company_equipment_updated_at ON public.company_equipment;
CREATE TRIGGER set_company_equipment_updated_at
BEFORE UPDATE ON public.company_equipment
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_company_equipment ON public.company_equipment;
CREATE TRIGGER audit_company_equipment
AFTER INSERT OR UPDATE OR DELETE ON public.company_equipment
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

CREATE OR REPLACE FUNCTION public.validate_fuel_issuance_target()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  normalized_category text;
BEGIN
  normalized_category := LOWER(TRIM(COALESCE(NEW.category, '')));

  IF normalized_category = 'hauler offset' THEN
    IF NEW.truck_id IS NULL THEN
      RAISE EXCEPTION 'Hauler Offset fuel issuances require a hauler truck.';
    END IF;

    IF NEW.company_equipment_id IS NOT NULL THEN
      RAISE EXCEPTION 'Hauler Offset fuel issuances cannot use company equipment.';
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
  ELSIF normalized_category = 'company truck' THEN
    IF NEW.truck_id IS NULL THEN
      RAISE EXCEPTION 'Company Truck fuel issuances require a company truck.';
    END IF;

    IF NEW.company_equipment_id IS NOT NULL THEN
      RAISE EXCEPTION 'Company Truck fuel issuances cannot use company equipment.';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.trucks
      WHERE id = NEW.truck_id
        AND is_hauler = false
    ) THEN
      RAISE EXCEPTION 'Selected truck is not a company truck.';
    END IF;
  ELSIF normalized_category = 'company equipment' THEN
    IF NEW.company_equipment_id IS NULL THEN
      RAISE EXCEPTION 'Company Equipment fuel issuances require company equipment.';
    END IF;

    IF NEW.truck_id IS NOT NULL THEN
      RAISE EXCEPTION 'Company Equipment fuel issuances cannot use a truck.';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.company_equipment equipment
      WHERE equipment.id = NEW.company_equipment_id
        AND equipment.is_active = true
        AND (equipment.branch_id IS NULL OR equipment.branch_id = NEW.branch_id)
    ) THEN
      RAISE EXCEPTION 'Selected company equipment is inactive or not available for this branch.';
    END IF;
  ELSE
    IF NEW.company_equipment_id IS NOT NULL THEN
      RAISE EXCEPTION 'This fuel issuance category cannot use company equipment.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS validate_hauler_offset_fuel_issuance ON public.fuel_issuances;
DROP TRIGGER IF EXISTS validate_fuel_issuance_target ON public.fuel_issuances;
CREATE TRIGGER validate_fuel_issuance_target
BEFORE INSERT OR UPDATE OF category, truck_id, company_equipment_id, branch_id ON public.fuel_issuances
FOR EACH ROW
EXECUTE FUNCTION public.validate_fuel_issuance_target();

DROP FUNCTION IF EXISTS public.create_fuel_issuance(uuid, date, text, text, uuid, text, numeric, text);
CREATE OR REPLACE FUNCTION public.create_fuel_issuance(
  p_branch_id uuid,
  p_issuance_date date,
  p_category text,
  p_issued_to text,
  p_truck_id uuid,
  p_reference_no text,
  p_liters numeric,
  p_remarks text DEFAULT '',
  p_company_equipment_id uuid DEFAULT NULL
)
RETURNS public.fuel_issuances
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  state_row public.fuel_inventory_state%ROWTYPE;
  issuance_row public.fuel_issuances%ROWTYPE;
  equipment_row public.company_equipment%ROWTYPE;
  truck_row public.trucks%ROWTYPE;
  movement_value numeric;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
  normalized_category text;
  target_issued_to text;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_ISSUANCE_ADD')) THEN
    RAISE EXCEPTION 'Not authorized to issue fuel.';
  END IF;

  normalized_category := LOWER(TRIM(COALESCE(p_category, '')));

  IF p_liters <= 0 THEN
    RAISE EXCEPTION 'Fuel liters are invalid.';
  END IF;

  state_row := public.ensure_fuel_state(p_branch_id);
  target_issued_to := TRIM(COALESCE(p_issued_to, ''));

  IF normalized_category = 'company equipment' THEN
    IF p_company_equipment_id IS NULL THEN
      RAISE EXCEPTION 'Select company equipment before saving this fuel issuance.';
    END IF;

    SELECT *
      INTO equipment_row
    FROM public.company_equipment
    WHERE id = p_company_equipment_id
      AND is_active = true
      AND (branch_id IS NULL OR branch_id = p_branch_id);

    IF equipment_row.id IS NULL THEN
      RAISE EXCEPTION 'Selected company equipment is inactive or not available for this branch.';
    END IF;

    target_issued_to := TRIM(
      equipment_row.name ||
      CASE WHEN equipment_row.plate_or_code <> '' THEN ' / ' || equipment_row.plate_or_code ELSE '' END ||
      CASE WHEN equipment_row.operator_name <> '' THEN ' (' || equipment_row.operator_name || ')' ELSE '' END
    );
    p_truck_id := NULL;
  ELSIF normalized_category IN ('hauler offset', 'company truck') THEN
    IF p_truck_id IS NULL THEN
      RAISE EXCEPTION 'Select a truck before saving this fuel issuance.';
    END IF;

    SELECT *
      INTO truck_row
    FROM public.trucks
    WHERE id = p_truck_id;

    IF truck_row.id IS NULL THEN
      RAISE EXCEPTION 'Selected truck was not found.';
    END IF;

    IF normalized_category = 'hauler offset' AND (truck_row.is_hauler = false OR truck_row.customer_id IS NULL) THEN
      RAISE EXCEPTION 'Selected truck is not linked to a hauler customer.';
    END IF;

    IF normalized_category = 'company truck' AND truck_row.is_hauler = true THEN
      RAISE EXCEPTION 'Selected truck is not a company truck.';
    END IF;

    IF target_issued_to = '' THEN
      target_issued_to := TRIM(
        truck_row.plate_number ||
        CASE WHEN COALESCE(truck_row.driver_name, '') <> '' THEN ' - ' || truck_row.driver_name ELSE '' END
      );
    END IF;
    p_company_equipment_id := NULL;
  ELSE
    p_truck_id := NULL;
    p_company_equipment_id := NULL;
  END IF;

  IF target_issued_to = '' THEN
    RAISE EXCEPTION 'Issued To is required.';
  END IF;

  IF state_row.current_liters < p_liters THEN
    RAISE EXCEPTION 'Insufficient fuel inventory. Available: % L', state_row.current_liters;
  END IF;

  movement_value := ROUND(p_liters * state_row.weighted_average_cost, 2);
  next_liters := state_row.current_liters - p_liters;
  next_value := GREATEST(state_row.inventory_value - movement_value, 0);
  next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

  INSERT INTO public.fuel_issuances (
    branch_id, issuance_date, category, issued_to, truck_id, company_equipment_id, reference_no,
    liters, unit_cost_snapshot, total_value, remarks, created_by
  )
  VALUES (
    p_branch_id,
    COALESCE(p_issuance_date, CURRENT_DATE),
    TRIM(p_category),
    target_issued_to,
    p_truck_id,
    p_company_equipment_id,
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

GRANT EXECUTE ON FUNCTION public.create_fuel_issuance(uuid, date, text, text, uuid, text, numeric, text, uuid) TO authenticated;

DO $$
DECLARE
  fuel_sub_module_id uuid;
  manager_group_id uuid;
  selected_activity_id uuid;
BEGIN
  IF to_regclass('public.sys_sub_module') IS NULL
    OR to_regclass('public.sys_activity') IS NULL
    OR to_regclass('public.sys_user_group') IS NULL
    OR to_regclass('public.sys_map_user_group_activity') IS NULL THEN
    RETURN;
  END IF;

  SELECT id INTO fuel_sub_module_id FROM public.sys_sub_module WHERE code = 'FUEL_MANAGEMENT_MAIN' LIMIT 1;

  IF fuel_sub_module_id IS NOT NULL THEN
    INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
    SELECT fuel_sub_module_id, 'FUEL_EQUIPMENT_MANAGE', 'Manage Company Equipment', 'manage', 6, true
    WHERE NOT EXISTS (
      SELECT 1 FROM public.sys_activity WHERE code = 'FUEL_EQUIPMENT_MANAGE'
    )
    RETURNING id INTO selected_activity_id;

    IF selected_activity_id IS NULL THEN
      SELECT id INTO selected_activity_id FROM public.sys_activity WHERE code = 'FUEL_EQUIPMENT_MANAGE' LIMIT 1;
    END IF;
  END IF;

  SELECT id INTO manager_group_id FROM public.sys_user_group WHERE code = 'manager' LIMIT 1;

  IF manager_group_id IS NOT NULL AND selected_activity_id IS NOT NULL THEN
    INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
    SELECT manager_group_id, selected_activity_id, true
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.sys_map_user_group_activity mapping
      WHERE mapping.user_group_id = manager_group_id
        AND mapping.activity_id = selected_activity_id
    );
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
