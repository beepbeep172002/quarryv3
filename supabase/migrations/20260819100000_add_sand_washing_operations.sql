/*
  # Phase 3 Operations - Sand Washing

  Daily manual encoder for SW operations. Diesel consumption is recorded here
  only for operations reporting; it does not affect the Fuel Management ledger.
*/

CREATE TABLE IF NOT EXISTS public.sand_washing_daily_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_date date NOT NULL UNIQUE,
  product text NOT NULL DEFAULT 'Vibro' CHECK (product IN ('Vibro', '3/8-S1', 'No Operation')),
  operation_minutes integer NOT NULL DEFAULT 0 CHECK (operation_minutes >= 0),
  time_of_operation text NOT NULL DEFAULT '',
  number_of_dumps integer NOT NULL DEFAULT 0 CHECK (number_of_dumps >= 0),
  genset_diesel_consumption_liters numeric NOT NULL DEFAULT 0 CHECK (genset_diesel_consumption_liters >= 0),
  number_truck_waste integer NOT NULL DEFAULT 0 CHECK (number_truck_waste >= 0),
  waste_product text NOT NULL DEFAULT 'Waste' CHECK (waste_product IN ('Waste', '3/8', 'N/A')),
  operation_hours numeric GENERATED ALWAYS AS (ROUND(operation_minutes::numeric / 60, 2)) STORED,
  vibro_sand_volume_cbm numeric GENERATED ALWAYS AS (ROUND(8.4 * number_of_dumps, 2)) STORED,
  waste_volume_cbm numeric GENERATED ALWAYS AS (ROUND(14 * number_truck_waste, 2)) STORED,
  diesel_consumption_lph numeric GENERATED ALWAYS AS (
    CASE
      WHEN operation_minutes > 0 THEN ROUND(genset_diesel_consumption_liters / (operation_minutes::numeric / 60), 2)
      ELSE 0
    END
  ) STORED,
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON COLUMN public.sand_washing_daily_entries.vibro_sand_volume_cbm IS 'Generated Vibro Sand volume: number of dumps multiplied by 8.4 cbm.';
COMMENT ON COLUMN public.sand_washing_daily_entries.waste_volume_cbm IS 'Generated waste volume: number of truck waste multiplied by 14 cbm.';
COMMENT ON COLUMN public.sand_washing_daily_entries.diesel_consumption_lph IS 'Generated diesel consumption rate in liters per operation hour.';

CREATE INDEX IF NOT EXISTS idx_sw_daily_entries_entry_date ON public.sand_washing_daily_entries(entry_date DESC);
CREATE INDEX IF NOT EXISTS idx_sw_daily_entries_product ON public.sand_washing_daily_entries(product);

ALTER TABLE public.sand_washing_daily_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view sand washing daily entries" ON public.sand_washing_daily_entries;
CREATE POLICY "Users can view sand washing daily entries"
  ON public.sand_washing_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SW_OPERATIONS_VIEW')
    OR public.has_activity('SW_OPERATIONS_ADD')
    OR public.has_activity('SW_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can insert sand washing daily entries" ON public.sand_washing_daily_entries;
CREATE POLICY "Users can insert sand washing daily entries"
  ON public.sand_washing_daily_entries FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('SW_OPERATIONS_ADD')
  );

DROP POLICY IF EXISTS "Users can update sand washing daily entries" ON public.sand_washing_daily_entries;
CREATE POLICY "Users can update sand washing daily entries"
  ON public.sand_washing_daily_entries FOR UPDATE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SW_OPERATIONS_EDIT')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('SW_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can delete sand washing daily entries" ON public.sand_washing_daily_entries;
CREATE POLICY "Users can delete sand washing daily entries"
  ON public.sand_washing_daily_entries FOR DELETE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SW_OPERATIONS_DELETE')
  );

DROP TRIGGER IF EXISTS set_sand_washing_daily_entries_updated_at ON public.sand_washing_daily_entries;
CREATE TRIGGER set_sand_washing_daily_entries_updated_at
BEFORE UPDATE ON public.sand_washing_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_sand_washing_daily_entries ON public.sand_washing_daily_entries;
CREATE TRIGGER audit_sand_washing_daily_entries
AFTER INSERT OR UPDATE OR DELETE ON public.sand_washing_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DO $$
DECLARE
  operations_module_id uuid;
  sw_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'SW_OPERATIONS_VIEW',
    'SW_OPERATIONS_ADD',
    'SW_OPERATIONS_EDIT',
    'SW_OPERATIONS_DELETE',
    'SW_OPERATIONS_EXPORT'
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

  SELECT id INTO operations_module_id
  FROM public.sys_module
  WHERE code = 'OPERATIONS'
  LIMIT 1;

  IF operations_module_id IS NULL THEN
    INSERT INTO public.sys_module (code, name, sort_order, is_active)
    VALUES ('OPERATIONS', 'Operations', 80, true)
    RETURNING id INTO operations_module_id;
  ELSE
    UPDATE public.sys_module
    SET name = 'Operations',
        sort_order = 80,
        is_active = true,
        updated_at = now()
    WHERE id = operations_module_id;
  END IF;

  SELECT id INTO sw_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'SAND_WASHING_OPERATIONS'
     OR nav_section = 'operations-sand-washing'
  LIMIT 1;

  IF sw_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (operations_module_id, 'SAND_WASHING_OPERATIONS', 'Sand Washing', 'operations-sand-washing', 20, true)
    RETURNING id INTO sw_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = operations_module_id,
        code = 'SAND_WASHING_OPERATIONS',
        name = 'Sand Washing',
        nav_section = 'operations-sand-washing',
        sort_order = 20,
        is_active = true,
        updated_at = now()
    WHERE id = sw_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id
    FROM public.sys_activity
    WHERE code = activity_code
    LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        sw_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'SW_OPERATIONS_VIEW' THEN 'View Sand Washing Operations'
          WHEN 'SW_OPERATIONS_ADD' THEN 'Add Sand Washing Daily Inputs'
          WHEN 'SW_OPERATIONS_EDIT' THEN 'Edit Sand Washing Daily Inputs'
          WHEN 'SW_OPERATIONS_DELETE' THEN 'Delete Sand Washing Daily Inputs'
          WHEN 'SW_OPERATIONS_EXPORT' THEN 'Export Sand Washing Data'
          ELSE activity_code
        END,
        CASE activity_code
          WHEN 'SW_OPERATIONS_VIEW' THEN 'view'
          WHEN 'SW_OPERATIONS_ADD' THEN 'add'
          WHEN 'SW_OPERATIONS_EDIT' THEN 'edit'
          WHEN 'SW_OPERATIONS_DELETE' THEN 'delete'
          WHEN 'SW_OPERATIONS_EXPORT' THEN 'export'
          ELSE 'manage'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = sw_sub_module_id,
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

NOTIFY pgrst, 'reload schema';
