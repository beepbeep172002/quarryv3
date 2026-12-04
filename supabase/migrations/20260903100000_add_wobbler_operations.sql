/*
  # Phase 3 Operations - Wobbler

  Daily manual encoder for Wobbler operations. Diesel consumption is recorded
  for operations reporting only and does not affect the Fuel Management ledger.
*/

CREATE TABLE IF NOT EXISTS public.wobbler_daily_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_date date NOT NULL UNIQUE,
  operation_minutes integer NOT NULL DEFAULT 0 CHECK (operation_minutes >= 0),
  downtime_minutes integer NOT NULL DEFAULT 0 CHECK (downtime_minutes >= 0),
  time_schedule text NOT NULL DEFAULT '',
  breakdown text NOT NULL DEFAULT '',
  number_of_dumps integer NOT NULL DEFAULT 0 CHECK (number_of_dumps >= 0),
  number_of_loaders integer NOT NULL DEFAULT 0 CHECK (number_of_loaders >= 0),
  genset_diesel_consumption_liters numeric NOT NULL DEFAULT 0 CHECK (genset_diesel_consumption_liters >= 0),
  operation_hours numeric GENERATED ALWAYS AS (ROUND(operation_minutes::numeric / 60, 2)) STORED,
  downtime_hours numeric GENERATED ALWAYS AS (ROUND(downtime_minutes::numeric / 60, 2)) STORED,
  total_tracked_hours numeric GENERATED ALWAYS AS (
    ROUND((operation_minutes + downtime_minutes)::numeric / 60, 2)
  ) STORED,
  dumps_per_operation_hour numeric GENERATED ALWAYS AS (
    CASE
      WHEN operation_minutes > 0 THEN ROUND(number_of_dumps / (operation_minutes::numeric / 60), 2)
      ELSE 0
    END
  ) STORED,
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

COMMENT ON COLUMN public.wobbler_daily_entries.operation_minutes IS 'Manual operating duration stored in minutes; the UI accepts decimal hours.';
COMMENT ON COLUMN public.wobbler_daily_entries.downtime_minutes IS 'Manual nonnegative downtime duration stored in minutes; the UI accepts decimal hours.';
COMMENT ON COLUMN public.wobbler_daily_entries.genset_diesel_consumption_liters IS 'Manual Genset 5 diesel consumption for operations reporting only.';
COMMENT ON COLUMN public.wobbler_daily_entries.dumps_per_operation_hour IS 'Generated Wobbler productivity rate.';
COMMENT ON COLUMN public.wobbler_daily_entries.diesel_consumption_lph IS 'Generated Genset 5 diesel rate per operating hour.';

CREATE INDEX IF NOT EXISTS idx_wobbler_daily_entries_entry_date
  ON public.wobbler_daily_entries(entry_date DESC);

ALTER TABLE public.wobbler_daily_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view wobbler daily entries" ON public.wobbler_daily_entries;
CREATE POLICY "Users can view wobbler daily entries"
  ON public.wobbler_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('WB_OPERATIONS_VIEW')
    OR public.has_activity('WB_OPERATIONS_ADD')
    OR public.has_activity('WB_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can insert wobbler daily entries" ON public.wobbler_daily_entries;
CREATE POLICY "Users can insert wobbler daily entries"
  ON public.wobbler_daily_entries FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('WB_OPERATIONS_ADD')
  );

DROP POLICY IF EXISTS "Users can update wobbler daily entries" ON public.wobbler_daily_entries;
CREATE POLICY "Users can update wobbler daily entries"
  ON public.wobbler_daily_entries FOR UPDATE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('WB_OPERATIONS_EDIT')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('WB_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can delete wobbler daily entries" ON public.wobbler_daily_entries;
CREATE POLICY "Users can delete wobbler daily entries"
  ON public.wobbler_daily_entries FOR DELETE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('WB_OPERATIONS_DELETE')
  );

DROP TRIGGER IF EXISTS set_wobbler_daily_entries_updated_at ON public.wobbler_daily_entries;
CREATE TRIGGER set_wobbler_daily_entries_updated_at
BEFORE UPDATE ON public.wobbler_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_wobbler_daily_entries ON public.wobbler_daily_entries;
CREATE TRIGGER audit_wobbler_daily_entries
AFTER INSERT OR UPDATE OR DELETE ON public.wobbler_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DO $$
DECLARE
  operations_module_id uuid;
  wobbler_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'WB_OPERATIONS_VIEW',
    'WB_OPERATIONS_ADD',
    'WB_OPERATIONS_EDIT',
    'WB_OPERATIONS_DELETE',
    'WB_OPERATIONS_EXPORT'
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

  SELECT id INTO wobbler_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'WOBBLER_OPERATIONS'
     OR nav_section = 'operations-wobbler'
  LIMIT 1;

  IF wobbler_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (operations_module_id, 'WOBBLER_OPERATIONS', 'Wobbler', 'operations-wobbler', 40, true)
    RETURNING id INTO wobbler_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = operations_module_id,
        code = 'WOBBLER_OPERATIONS',
        name = 'Wobbler',
        nav_section = 'operations-wobbler',
        sort_order = 40,
        is_active = true,
        updated_at = now()
    WHERE id = wobbler_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id
    FROM public.sys_activity
    WHERE code = activity_code
    LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        wobbler_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'WB_OPERATIONS_VIEW' THEN 'View Wobbler Operations'
          WHEN 'WB_OPERATIONS_ADD' THEN 'Add Wobbler Daily Inputs'
          WHEN 'WB_OPERATIONS_EDIT' THEN 'Edit Wobbler Daily Inputs'
          WHEN 'WB_OPERATIONS_DELETE' THEN 'Delete Wobbler Daily Inputs'
          WHEN 'WB_OPERATIONS_EXPORT' THEN 'Export Wobbler Data'
          ELSE activity_code
        END,
        CASE activity_code
          WHEN 'WB_OPERATIONS_VIEW' THEN 'view'
          WHEN 'WB_OPERATIONS_ADD' THEN 'add'
          WHEN 'WB_OPERATIONS_EDIT' THEN 'edit'
          WHEN 'WB_OPERATIONS_DELETE' THEN 'delete'
          WHEN 'WB_OPERATIONS_EXPORT' THEN 'export'
          ELSE 'manage'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = wobbler_sub_module_id,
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
