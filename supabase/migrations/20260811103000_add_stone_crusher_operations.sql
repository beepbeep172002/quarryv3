/*
  # Phase 3 Operations - Stone Crusher

  Daily manual encoder for SC operations. Fuel usage is recorded here only for
  operations reporting; it does not affect the Fuel Management inventory ledger.
*/

CREATE TABLE IF NOT EXISTS public.stone_crusher_monthly_targets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  target_month date NOT NULL,
  target_hours numeric NOT NULL DEFAULT 200 CHECK (target_hours >= 0),
  effective_date date NOT NULL,
  remarks text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (target_month)
);

CREATE TABLE IF NOT EXISTS public.stone_crusher_daily_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_date date NOT NULL UNIQUE,
  operation_minutes integer NOT NULL DEFAULT 0 CHECK (operation_minutes >= 0),
  downtime_minutes integer NOT NULL DEFAULT 0 CHECK (downtime_minutes >= 0),
  time_schedule text NOT NULL DEFAULT '',
  breakdown text NOT NULL DEFAULT '',
  monthly_target_id uuid REFERENCES public.stone_crusher_monthly_targets(id) ON DELETE SET NULL,
  jaw_1_dumps integer NOT NULL DEFAULT 0 CHECK (jaw_1_dumps >= 0),
  jaw_2_dumps integer NOT NULL DEFAULT 0 CHECK (jaw_2_dumps >= 0),
  genset_used text NOT NULL DEFAULT '',
  genset_1_liters numeric NOT NULL DEFAULT 0 CHECK (genset_1_liters >= 0),
  genset_2_liters numeric NOT NULL DEFAULT 0 CHECK (genset_2_liters >= 0),
  genset_4_liters numeric NOT NULL DEFAULT 0 CHECK (genset_4_liters >= 0),
  water_pump_genset_liters numeric NOT NULL DEFAULT 0 CHECK (water_pump_genset_liters >= 0),
  genset_1_running_minutes integer NOT NULL DEFAULT 0 CHECK (genset_1_running_minutes >= 0),
  genset_2_running_minutes integer NOT NULL DEFAULT 0 CHECK (genset_2_running_minutes >= 0),
  genset_4_running_minutes integer NOT NULL DEFAULT 0 CHECK (genset_4_running_minutes >= 0),
  operation_hours numeric GENERATED ALWAYS AS (ROUND(operation_minutes::numeric / 60, 2)) STORED,
  downtime_hours numeric GENERATED ALWAYS AS (ROUND(downtime_minutes::numeric / 60, 2)) STORED,
  total_dumps integer GENERATED ALWAYS AS (jaw_1_dumps + jaw_2_dumps) STORED,
  genset_diesel_consumption numeric GENERATED ALWAYS AS (
    ROUND(genset_1_liters + genset_2_liters + genset_4_liters + water_pump_genset_liters, 2)
  ) STORED,
  g1_output numeric GENERATED ALWAYS AS (ROUND(43 * (operation_minutes::numeric / 60), 2)) STORED,
  three_fourth_output numeric GENERATED ALWAYS AS (ROUND(7 * (operation_minutes::numeric / 60), 2)) STORED,
  s_three_fourth_output numeric GENERATED ALWAYS AS (ROUND(29 * (operation_minutes::numeric / 60), 2)) STORED,
  total_output numeric GENERATED ALWAYS AS (ROUND((43 + 7 + 29) * (operation_minutes::numeric / 60), 2)) STORED,
  plant_capacity_tph numeric GENERATED ALWAYS AS (
    CASE
      WHEN operation_minutes > 0 THEN ROUND(((43 + 7 + 29) * (operation_minutes::numeric / 60)) / (operation_minutes::numeric / 60), 2)
      ELSE 0
    END
  ) STORED,
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_sc_monthly_targets_month ON public.stone_crusher_monthly_targets(target_month DESC);
CREATE INDEX IF NOT EXISTS idx_sc_daily_entries_entry_date ON public.stone_crusher_daily_entries(entry_date DESC);
CREATE INDEX IF NOT EXISTS idx_sc_daily_entries_monthly_target ON public.stone_crusher_daily_entries(monthly_target_id);

ALTER TABLE public.stone_crusher_monthly_targets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stone_crusher_daily_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view stone crusher targets" ON public.stone_crusher_monthly_targets;
CREATE POLICY "Users can view stone crusher targets"
  ON public.stone_crusher_monthly_targets FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_VIEW')
    OR public.has_activity('SC_OPERATIONS_ADD')
    OR public.has_activity('SC_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can manage stone crusher targets" ON public.stone_crusher_monthly_targets;
CREATE POLICY "Users can manage stone crusher targets"
  ON public.stone_crusher_monthly_targets FOR ALL
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_EDIT')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can view stone crusher daily entries" ON public.stone_crusher_daily_entries;
CREATE POLICY "Users can view stone crusher daily entries"
  ON public.stone_crusher_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_VIEW')
    OR public.has_activity('SC_OPERATIONS_ADD')
    OR public.has_activity('SC_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can insert stone crusher daily entries" ON public.stone_crusher_daily_entries;
CREATE POLICY "Users can insert stone crusher daily entries"
  ON public.stone_crusher_daily_entries FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_ADD')
  );

DROP POLICY IF EXISTS "Users can update stone crusher daily entries" ON public.stone_crusher_daily_entries;
CREATE POLICY "Users can update stone crusher daily entries"
  ON public.stone_crusher_daily_entries FOR UPDATE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_EDIT')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can delete stone crusher daily entries" ON public.stone_crusher_daily_entries;
CREATE POLICY "Users can delete stone crusher daily entries"
  ON public.stone_crusher_daily_entries FOR DELETE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('SC_OPERATIONS_DELETE')
  );

DROP TRIGGER IF EXISTS set_stone_crusher_monthly_targets_updated_at ON public.stone_crusher_monthly_targets;
CREATE TRIGGER set_stone_crusher_monthly_targets_updated_at
BEFORE UPDATE ON public.stone_crusher_monthly_targets
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS set_stone_crusher_daily_entries_updated_at ON public.stone_crusher_daily_entries;
CREATE TRIGGER set_stone_crusher_daily_entries_updated_at
BEFORE UPDATE ON public.stone_crusher_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_stone_crusher_monthly_targets ON public.stone_crusher_monthly_targets;
CREATE TRIGGER audit_stone_crusher_monthly_targets
AFTER INSERT OR UPDATE OR DELETE ON public.stone_crusher_monthly_targets
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DROP TRIGGER IF EXISTS audit_stone_crusher_daily_entries ON public.stone_crusher_daily_entries;
CREATE TRIGGER audit_stone_crusher_daily_entries
AFTER INSERT OR UPDATE OR DELETE ON public.stone_crusher_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DO $$
DECLARE
  operations_module_id uuid;
  sc_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'SC_OPERATIONS_VIEW',
    'SC_OPERATIONS_ADD',
    'SC_OPERATIONS_EDIT',
    'SC_OPERATIONS_DELETE',
    'SC_OPERATIONS_EXPORT'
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

  SELECT id INTO sc_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'STONE_CRUSHER_OPERATIONS'
     OR nav_section = 'operations-stone-crusher'
  LIMIT 1;

  IF sc_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (operations_module_id, 'STONE_CRUSHER_OPERATIONS', 'Stone Crusher', 'operations-stone-crusher', 10, true)
    RETURNING id INTO sc_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = operations_module_id,
        code = 'STONE_CRUSHER_OPERATIONS',
        name = 'Stone Crusher',
        nav_section = 'operations-stone-crusher',
        sort_order = 10,
        is_active = true,
        updated_at = now()
    WHERE id = sc_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id
    FROM public.sys_activity
    WHERE code = activity_code
    LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        sc_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'SC_OPERATIONS_VIEW' THEN 'View Stone Crusher Operations'
          WHEN 'SC_OPERATIONS_ADD' THEN 'Add Stone Crusher Daily Inputs'
          WHEN 'SC_OPERATIONS_EDIT' THEN 'Edit Stone Crusher Daily Inputs'
          WHEN 'SC_OPERATIONS_DELETE' THEN 'Delete Stone Crusher Daily Inputs'
          WHEN 'SC_OPERATIONS_EXPORT' THEN 'Export Stone Crusher Data'
          ELSE activity_code
        END,
        CASE activity_code
          WHEN 'SC_OPERATIONS_VIEW' THEN 'view'
          WHEN 'SC_OPERATIONS_ADD' THEN 'add'
          WHEN 'SC_OPERATIONS_EDIT' THEN 'edit'
          WHEN 'SC_OPERATIONS_DELETE' THEN 'delete'
          WHEN 'SC_OPERATIONS_EXPORT' THEN 'export'
          ELSE 'manage'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = sc_sub_module_id,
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
