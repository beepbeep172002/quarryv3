/*
  Edit fuel purchases and fuel issuances.

  New permissions (Access Control → Fuel Management):
    FUEL_PURCHASE_EDIT  "Edit Fuel Purchases"
    FUEL_ISSUANCE_EDIT  "Edit Fuel Issuances"
  Managers get both automatically.

  How an edit keeps inventory correct
  - The purchase/issuance row is updated in place (same id, so expense and
    hauler links stay).
  - Any change in liters or value is posted to the inventory ledger as a
    correction movement (type ADJUSTMENT, source_table 'fuel_purchase_edits' /
    'fuel_issuance_edits', source_id = the edited record). The original movement
    keeps its amounts; only its date/reference/description follow the edit.
  - Issuances keep their original cost per liter (unit_cost_snapshot), so a
    liters change is valued at the cost used when the fuel was issued.
  - A linked Diesel expense is updated to the new purchase amount/date/liters.
  - Hauler Offset issuances: the Hauler Offset Ledger reads the issuance row,
    so the hauler's statement follows the edit automatically.
  - Reversed records cannot be edited. Correction movements cannot be reversed
    on their own; reversing the original purchase/issuance now reverses the
    original plus all of its corrections.
*/

-- 1. Permissions --------------------------------------------------------------
DO $$
DECLARE
  fuel_sub_module_id uuid;
  manager_group_id uuid;
  new_activity record;
  selected_id uuid;
BEGIN
  IF to_regclass('public.sys_activity') IS NULL THEN RETURN; END IF;
  SELECT id INTO fuel_sub_module_id FROM public.sys_sub_module WHERE code = 'FUEL_MANAGEMENT_MAIN' LIMIT 1;
  IF fuel_sub_module_id IS NULL THEN RETURN; END IF;
  SELECT id INTO manager_group_id FROM public.sys_user_group WHERE code = 'manager' LIMIT 1;

  FOR new_activity IN
    SELECT * FROM (VALUES
      ('FUEL_PURCHASE_EDIT', 'Edit Fuel Purchases', 7),
      ('FUEL_ISSUANCE_EDIT', 'Edit Fuel Issuances', 8)
    ) AS v(code, name, sort_order)
  LOOP
    SELECT id INTO selected_id FROM public.sys_activity WHERE code = new_activity.code LIMIT 1;
    IF selected_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (fuel_sub_module_id, new_activity.code, new_activity.name, 'update', new_activity.sort_order, true)
      RETURNING id INTO selected_id;
    END IF;

    IF manager_group_id IS NOT NULL THEN
      INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
      SELECT manager_group_id, selected_id, true
      WHERE NOT EXISTS (
        SELECT 1 FROM public.sys_map_user_group_activity m
        WHERE m.user_group_id = manager_group_id AND m.activity_id = selected_id
      );
    END IF;
  END LOOP;
END;
$$;

-- 2. Helper: is a purchase/issuance reversed? -----------------------------------
CREATE OR REPLACE FUNCTION public.fuel_source_is_reversed(p_source_table text, p_source_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.fuel_inventory_ledger original_movement
    JOIN public.fuel_inventory_ledger reversal_movement ON reversal_movement.reversal_of_ledger_id = original_movement.id
    WHERE original_movement.source_table = p_source_table
      AND original_movement.source_id = p_source_id
      AND original_movement.movement_type IN ('PURCHASE', 'ISSUANCE')
  );
$$;

-- 3. Edit a fuel purchase ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_fuel_purchase(
  p_purchase_id uuid,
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
  old_row public.fuel_purchases%ROWTYPE;
  new_row public.fuel_purchases%ROWTYPE;
  state_row public.fuel_inventory_state%ROWTYPE;
  new_total numeric;
  liters_change numeric;
  value_change numeric;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_PURCHASE_EDIT')) THEN
    RAISE EXCEPTION 'Not authorized to edit fuel purchases.';
  END IF;
  IF p_liters IS NULL OR p_liters <= 0 OR p_unit_cost IS NULL OR p_unit_cost < 0 THEN
    RAISE EXCEPTION 'Fuel liters and unit cost are invalid.';
  END IF;
  IF COALESCE(TRIM(p_supplier), '') = '' THEN
    RAISE EXCEPTION 'Supplier is required.';
  END IF;

  SELECT * INTO old_row FROM public.fuel_purchases WHERE id = p_purchase_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fuel purchase not found.'; END IF;
  IF public.fuel_source_is_reversed('fuel_purchases', old_row.id) THEN
    RAISE EXCEPTION 'This fuel purchase was reversed and can no longer be edited.';
  END IF;

  state_row := public.ensure_fuel_state(old_row.branch_id);
  new_total := ROUND(p_liters * p_unit_cost, 2);
  liters_change := p_liters - old_row.liters;
  value_change := new_total - old_row.total_amount;

  UPDATE public.fuel_purchases
  SET purchase_date = COALESCE(p_purchase_date, old_row.purchase_date),
      supplier = TRIM(p_supplier),
      reference_no = COALESCE(TRIM(p_reference_no), ''),
      liters = p_liters,
      unit_cost = p_unit_cost,
      total_amount = new_total,
      remarks = COALESCE(p_remarks, '')
  WHERE id = old_row.id
  RETURNING * INTO new_row;

  IF liters_change <> 0 OR value_change <> 0 THEN
    next_liters := state_row.current_liters + liters_change;
    IF next_liters < 0 THEN
      RAISE EXCEPTION 'Cannot reduce this purchase by % L: only % L left in inventory (the rest was already issued).',
        -liters_change, state_row.current_liters;
    END IF;
    next_value := GREATEST(state_row.inventory_value + value_change, 0);
    next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

    UPDATE public.fuel_inventory_state
    SET current_liters = next_liters, inventory_value = next_value, weighted_average_cost = next_average
    WHERE branch_id = old_row.branch_id;

    INSERT INTO public.fuel_inventory_ledger (
      branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
      liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
      inventory_value_after, created_by
    ) VALUES (
      old_row.branch_id, new_row.purchase_date, 'ADJUSTMENT', 'fuel_purchase_edits', old_row.id, new_row.reference_no,
      'Edit of purchase from ' || new_row.supplier || ': ' || old_row.liters || ' L @ ' || old_row.unit_cost
        || ' -> ' || new_row.liters || ' L @ ' || new_row.unit_cost,
      liters_change, p_unit_cost, value_change, next_liters, next_average, next_value, auth.uid()
    );
  END IF;

  UPDATE public.fuel_inventory_ledger
  SET movement_date = new_row.purchase_date,
      reference_no = new_row.reference_no,
      description = 'Fuel purchase from ' || new_row.supplier
  WHERE source_table = 'fuel_purchases' AND source_id = old_row.id AND movement_type = 'PURCHASE';

  IF new_row.expense_id IS NOT NULL THEN
    UPDATE public.expenses
    SET expense_date = new_row.purchase_date,
        amount = new_row.total_amount,
        payee_supplier = new_row.supplier,
        description = CONCAT_WS(' ', 'Fuel purchase', NULLIF(new_row.reference_no, '')),
        liters_counter = new_row.liters
    WHERE id = new_row.expense_id;
  END IF;

  RETURN new_row;
END;
$$;

-- 4. Edit a fuel issuance ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_fuel_issuance(
  p_issuance_id uuid,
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
  old_row public.fuel_issuances%ROWTYPE;
  new_row public.fuel_issuances%ROWTYPE;
  state_row public.fuel_inventory_state%ROWTYPE;
  equipment_row public.company_equipment%ROWTYPE;
  truck_row public.trucks%ROWTYPE;
  normalized_category text;
  target_issued_to text;
  new_total numeric;
  liters_change numeric;
  value_change numeric;
  next_liters numeric;
  next_value numeric;
  next_average numeric;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_ISSUANCE_EDIT')) THEN
    RAISE EXCEPTION 'Not authorized to edit fuel issuances.';
  END IF;
  IF p_liters IS NULL OR p_liters <= 0 THEN
    RAISE EXCEPTION 'Fuel liters are invalid.';
  END IF;

  SELECT * INTO old_row FROM public.fuel_issuances WHERE id = p_issuance_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fuel issuance not found.'; END IF;
  IF public.fuel_source_is_reversed('fuel_issuances', old_row.id) THEN
    RAISE EXCEPTION 'This fuel issuance was reversed and can no longer be edited.';
  END IF;

  state_row := public.ensure_fuel_state(old_row.branch_id);
  normalized_category := LOWER(TRIM(COALESCE(p_category, '')));
  target_issued_to := TRIM(COALESCE(p_issued_to, ''));

  -- Same target rules as create_fuel_issuance.
  IF normalized_category = 'company equipment' THEN
    IF p_company_equipment_id IS NULL THEN
      RAISE EXCEPTION 'Select company equipment before saving this fuel issuance.';
    END IF;
    SELECT * INTO equipment_row FROM public.company_equipment
    WHERE id = p_company_equipment_id
      AND (is_active = true OR id = old_row.company_equipment_id)
      AND (branch_id IS NULL OR branch_id = old_row.branch_id);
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
    SELECT * INTO truck_row FROM public.trucks WHERE id = p_truck_id;
    IF truck_row.id IS NULL THEN RAISE EXCEPTION 'Selected truck was not found.'; END IF;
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

  -- Keep the cost per liter used when the fuel was issued.
  new_total := ROUND(p_liters * old_row.unit_cost_snapshot, 2);
  liters_change := -(p_liters - old_row.liters);
  value_change := -(new_total - old_row.total_value);

  IF liters_change < 0 AND state_row.current_liters + liters_change < 0 THEN
    RAISE EXCEPTION 'Insufficient fuel inventory for the extra % L. Available: % L', -liters_change, state_row.current_liters;
  END IF;

  UPDATE public.fuel_issuances
  SET issuance_date = COALESCE(p_issuance_date, old_row.issuance_date),
      category = TRIM(p_category),
      issued_to = target_issued_to,
      truck_id = p_truck_id,
      company_equipment_id = p_company_equipment_id,
      reference_no = COALESCE(TRIM(p_reference_no), ''),
      liters = p_liters,
      total_value = new_total,
      remarks = COALESCE(p_remarks, '')
  WHERE id = old_row.id
  RETURNING * INTO new_row;

  IF liters_change <> 0 OR value_change <> 0 THEN
    next_liters := state_row.current_liters + liters_change;
    next_value := GREATEST(state_row.inventory_value + value_change, 0);
    next_average := CASE WHEN next_liters > 0 THEN ROUND(next_value / next_liters, 4) ELSE 0 END;

    UPDATE public.fuel_inventory_state
    SET current_liters = next_liters, inventory_value = next_value, weighted_average_cost = next_average
    WHERE branch_id = old_row.branch_id;

    INSERT INTO public.fuel_inventory_ledger (
      branch_id, movement_date, movement_type, source_table, source_id, reference_no, description,
      liters_delta, unit_cost, value_delta, balance_liters_after, weighted_average_cost_after,
      inventory_value_after, created_by
    ) VALUES (
      old_row.branch_id, new_row.issuance_date, 'ADJUSTMENT', 'fuel_issuance_edits', old_row.id, new_row.reference_no,
      'Edit of issuance to ' || new_row.issued_to || ': ' || old_row.liters || ' L -> ' || new_row.liters || ' L',
      liters_change, old_row.unit_cost_snapshot, value_change, next_liters, next_average, next_value, auth.uid()
    );
  END IF;

  UPDATE public.fuel_inventory_ledger
  SET movement_date = new_row.issuance_date,
      reference_no = new_row.reference_no,
      description = 'Fuel issued to ' || new_row.issued_to
  WHERE source_table = 'fuel_issuances' AND source_id = old_row.id AND movement_type = 'ISSUANCE';

  RETURN new_row;
END;
$$;

-- 5. Reversal now includes edit corrections; corrections cannot be reversed alone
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
  reverse_liters numeric;
  reverse_value numeric;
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
  IF original_row.source_table IN ('fuel_purchase_edits', 'fuel_issuance_edits') THEN
    RAISE EXCEPTION 'Edit corrections cannot be reversed on their own. Edit the record again, or reverse the original purchase/issuance.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.fuel_inventory_ledger WHERE reversal_of_ledger_id = p_ledger_id) THEN
    RAISE EXCEPTION 'Fuel movement has already been reversed.';
  END IF;

  -- Original amounts plus any edit corrections of the same purchase/issuance.
  SELECT original_row.liters_delta + COALESCE(sum(e.liters_delta), 0),
         original_row.value_delta + COALESCE(sum(e.value_delta), 0)
    INTO reverse_liters, reverse_value
  FROM public.fuel_inventory_ledger e
  WHERE original_row.source_id IS NOT NULL
    AND e.source_id = original_row.source_id
    AND e.source_table = CASE original_row.source_table
      WHEN 'fuel_purchases' THEN 'fuel_purchase_edits'
      WHEN 'fuel_issuances' THEN 'fuel_issuance_edits'
      ELSE '-' END;

  state_row := public.ensure_fuel_state(original_row.branch_id);
  next_liters := state_row.current_liters - reverse_liters;
  next_value := GREATEST(state_row.inventory_value - reverse_value, 0);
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
    COALESCE(NULLIF(TRIM(p_reason), ''), 'Reversal'), -reverse_liters,
    original_row.unit_cost, -reverse_value, next_liters, next_average,
    next_value, original_row.id, auth.uid()
  ) RETURNING * INTO ledger_row;
  RETURN ledger_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_fuel_purchase(uuid, date, text, text, numeric, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_fuel_issuance(uuid, date, text, text, uuid, text, numeric, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_fuel_movement(uuid, text) TO authenticated;

-- 6. Users with only the new Edit permissions can still read fuel records ------
DROP POLICY IF EXISTS "Authorized users can view fuel branches" ON public.fuel_branches;
CREATE POLICY "Authorized users can view fuel branches"
  ON public.fuel_branches FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('FUEL_VIEW')
    OR public.has_activity('FUEL_PURCHASE_ADD')
    OR public.has_activity('FUEL_ISSUANCE_ADD')
    OR public.has_activity('FUEL_PURCHASE_EDIT')
    OR public.has_activity('FUEL_ISSUANCE_EDIT')
    OR public.has_activity('FUEL_ADJUST')
    OR public.has_activity('FUEL_EXPORT')
    OR public.has_activity('FUEL_EQUIPMENT_MANAGE')
  );

DROP POLICY IF EXISTS "Authorized users can view fuel inventory state" ON public.fuel_inventory_state;
CREATE POLICY "Authorized users can view fuel inventory state"
  ON public.fuel_inventory_state FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_PURCHASE_ADD') OR public.has_activity('FUEL_ISSUANCE_ADD') OR public.has_activity('FUEL_PURCHASE_EDIT') OR public.has_activity('FUEL_ISSUANCE_EDIT') OR public.has_activity('FUEL_ADJUST'));

DROP POLICY IF EXISTS "Authorized users can view fuel purchases" ON public.fuel_purchases;
CREATE POLICY "Authorized users can view fuel purchases"
  ON public.fuel_purchases FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_PURCHASE_ADD') OR public.has_activity('FUEL_PURCHASE_EDIT') OR public.has_activity('FUEL_EXPORT'));

DROP POLICY IF EXISTS "Authorized users can view fuel issuances" ON public.fuel_issuances;
CREATE POLICY "Authorized users can view fuel issuances"
  ON public.fuel_issuances FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_ISSUANCE_ADD') OR public.has_activity('FUEL_ISSUANCE_EDIT') OR public.has_activity('FUEL_EXPORT') OR public.has_activity('HAULER_OFFSET_LEDGER_VIEW'));

DROP POLICY IF EXISTS "Authorized users can view fuel ledger" ON public.fuel_inventory_ledger;
CREATE POLICY "Authorized users can view fuel ledger"
  ON public.fuel_inventory_ledger FOR SELECT TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_VIEW') OR public.has_activity('FUEL_PURCHASE_EDIT') OR public.has_activity('FUEL_ISSUANCE_EDIT') OR public.has_activity('FUEL_ADJUST') OR public.has_activity('FUEL_EXPORT'));
