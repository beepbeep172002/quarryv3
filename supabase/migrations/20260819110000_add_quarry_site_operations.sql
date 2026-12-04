/*
  # Phase 3 Operations - Quarry Site

  Daily manual encoder for QS operations. Diesel consumption is recorded here
  only for operations reporting; it does not affect the Fuel Management ledger.
*/

CREATE TABLE IF NOT EXISTS public.quarry_site_daily_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_date date NOT NULL UNIQUE,
  jafcor_binder_trips integer NOT NULL DEFAULT 0 CHECK (jafcor_binder_trips >= 0),
  jafcor_boulder_trips integer NOT NULL DEFAULT 0 CHECK (jafcor_boulder_trips >= 0),
  zaffara_boulder_trips integer NOT NULL DEFAULT 0 CHECK (zaffara_boulder_trips >= 0),
  number_of_trucks text NOT NULL DEFAULT '',
  quarry_equipment_diesel_liters numeric NOT NULL DEFAULT 0 CHECK (quarry_equipment_diesel_liters >= 0),
  total_diesel_consumption_liters numeric NOT NULL DEFAULT 0 CHECK (total_diesel_consumption_liters >= 0),
  number_of_equipment integer NOT NULL DEFAULT 0 CHECK (number_of_equipment >= 0),
  total_boulder_trips integer GENERATED ALWAYS AS (jafcor_boulder_trips + zaffara_boulder_trips) STORED,
  binder_amount numeric GENERATED ALWAYS AS (ROUND(450 * jafcor_binder_trips, 2)) STORED,
  jafcor_boulder_amount numeric GENERATED ALWAYS AS (ROUND(1500 * jafcor_boulder_trips, 2)) STORED,
  total_computed_amount numeric GENERATED ALWAYS AS (ROUND((450 * jafcor_binder_trips) + (1500 * jafcor_boulder_trips), 2)) STORED,
  notes text NOT NULL DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON COLUMN public.quarry_site_daily_entries.number_of_trucks IS 'Flexible truck count text to preserve entries such as 8 / 5 from the source workbook.';
COMMENT ON COLUMN public.quarry_site_daily_entries.binder_amount IS 'Generated binder amount: 450 multiplied by JAFCOR Binder trips.';
COMMENT ON COLUMN public.quarry_site_daily_entries.jafcor_boulder_amount IS 'Generated JAFCOR Boulder amount: 1500 multiplied by JAFCOR Boulder trips.';
COMMENT ON COLUMN public.quarry_site_daily_entries.total_computed_amount IS 'Generated report amount from confirmed QS workbook rates.';

CREATE INDEX IF NOT EXISTS idx_qs_daily_entries_entry_date ON public.quarry_site_daily_entries(entry_date DESC);

ALTER TABLE public.quarry_site_daily_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view quarry site daily entries" ON public.quarry_site_daily_entries;
CREATE POLICY "Users can view quarry site daily entries"
  ON public.quarry_site_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('QS_OPERATIONS_VIEW')
    OR public.has_activity('QS_OPERATIONS_ADD')
    OR public.has_activity('QS_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can insert quarry site daily entries" ON public.quarry_site_daily_entries;
CREATE POLICY "Users can insert quarry site daily entries"
  ON public.quarry_site_daily_entries FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('QS_OPERATIONS_ADD')
  );

DROP POLICY IF EXISTS "Users can update quarry site daily entries" ON public.quarry_site_daily_entries;
CREATE POLICY "Users can update quarry site daily entries"
  ON public.quarry_site_daily_entries FOR UPDATE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('QS_OPERATIONS_EDIT')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('QS_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can delete quarry site daily entries" ON public.quarry_site_daily_entries;
CREATE POLICY "Users can delete quarry site daily entries"
  ON public.quarry_site_daily_entries FOR DELETE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('QS_OPERATIONS_DELETE')
  );

DROP TRIGGER IF EXISTS set_quarry_site_daily_entries_updated_at ON public.quarry_site_daily_entries;
CREATE TRIGGER set_quarry_site_daily_entries_updated_at
BEFORE UPDATE ON public.quarry_site_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_quarry_site_daily_entries ON public.quarry_site_daily_entries;
CREATE TRIGGER audit_quarry_site_daily_entries
AFTER INSERT OR UPDATE OR DELETE ON public.quarry_site_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

DO $$
DECLARE
  operations_module_id uuid;
  qs_sub_module_id uuid;
  manager_group_id uuid;
  activity_codes text[] := ARRAY[
    'QS_OPERATIONS_VIEW',
    'QS_OPERATIONS_ADD',
    'QS_OPERATIONS_EDIT',
    'QS_OPERATIONS_DELETE',
    'QS_OPERATIONS_EXPORT'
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

  SELECT id INTO qs_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'QUARRY_SITE_OPERATIONS'
     OR nav_section = 'operations-quarry-site'
  LIMIT 1;

  IF qs_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (operations_module_id, 'QUARRY_SITE_OPERATIONS', 'Quarry Site', 'operations-quarry-site', 30, true)
    RETURNING id INTO qs_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = operations_module_id,
        code = 'QUARRY_SITE_OPERATIONS',
        name = 'Quarry Site',
        nav_section = 'operations-quarry-site',
        sort_order = 30,
        is_active = true,
        updated_at = now()
    WHERE id = qs_sub_module_id;
  END IF;

  FOREACH activity_code IN ARRAY activity_codes LOOP
    SELECT id INTO selected_activity_id
    FROM public.sys_activity
    WHERE code = activity_code
    LIMIT 1;

    IF selected_activity_id IS NULL THEN
      INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
      VALUES (
        qs_sub_module_id,
        activity_code,
        CASE activity_code
          WHEN 'QS_OPERATIONS_VIEW' THEN 'View Quarry Site Operations'
          WHEN 'QS_OPERATIONS_ADD' THEN 'Add Quarry Site Daily Inputs'
          WHEN 'QS_OPERATIONS_EDIT' THEN 'Edit Quarry Site Daily Inputs'
          WHEN 'QS_OPERATIONS_DELETE' THEN 'Delete Quarry Site Daily Inputs'
          WHEN 'QS_OPERATIONS_EXPORT' THEN 'Export Quarry Site Data'
          ELSE activity_code
        END,
        CASE activity_code
          WHEN 'QS_OPERATIONS_VIEW' THEN 'view'
          WHEN 'QS_OPERATIONS_ADD' THEN 'add'
          WHEN 'QS_OPERATIONS_EDIT' THEN 'edit'
          WHEN 'QS_OPERATIONS_DELETE' THEN 'delete'
          WHEN 'QS_OPERATIONS_EXPORT' THEN 'export'
          ELSE 'manage'
        END,
        array_position(activity_codes, activity_code),
        true
      )
      RETURNING id INTO selected_activity_id;
    ELSE
      UPDATE public.sys_activity
      SET sub_module_id = qs_sub_module_id,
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
