/*
  # Operations Dashboard access

  Adds a dedicated read-only permission for the consolidated Operations
  dashboard. Module-specific permissions continue to control each encoder.
*/

DO $$
DECLARE
  operations_module_id uuid;
  dashboard_sub_module_id uuid;
  dashboard_activity_id uuid;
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
  END IF;

  SELECT id INTO dashboard_sub_module_id
  FROM public.sys_sub_module
  WHERE code = 'OPERATIONS_DASHBOARD'
     OR nav_section = 'operations-dashboard'
  LIMIT 1;

  IF dashboard_sub_module_id IS NULL THEN
    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (operations_module_id, 'OPERATIONS_DASHBOARD', 'Dashboard', 'operations-dashboard', 5, true)
    RETURNING id INTO dashboard_sub_module_id;
  ELSE
    UPDATE public.sys_sub_module
    SET module_id = operations_module_id,
        code = 'OPERATIONS_DASHBOARD',
        name = 'Dashboard',
        nav_section = 'operations-dashboard',
        sort_order = 5,
        is_active = true,
        updated_at = now()
    WHERE id = dashboard_sub_module_id;
  END IF;

  SELECT id INTO dashboard_activity_id
  FROM public.sys_activity
  WHERE code = 'OPERATIONS_DASHBOARD_VIEW'
  LIMIT 1;

  IF dashboard_activity_id IS NULL THEN
    INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
    VALUES (
      dashboard_sub_module_id,
      'OPERATIONS_DASHBOARD_VIEW',
      'View Operations Dashboard',
      'view',
      1,
      true
    )
    RETURNING id INTO dashboard_activity_id;
  ELSE
    UPDATE public.sys_activity
    SET sub_module_id = dashboard_sub_module_id,
        name = 'View Operations Dashboard',
        action = 'view',
        sort_order = 1,
        is_active = true,
        updated_at = now()
    WHERE id = dashboard_activity_id;
  END IF;

  -- Preserve existing Operations access and always include managers.
  UPDATE public.sys_map_user_group_activity mapping
  SET is_active = true,
      updated_at = now()
  WHERE mapping.activity_id = dashboard_activity_id
    AND mapping.user_group_id IN (
      SELECT group_row.id
      FROM public.sys_user_group group_row
      WHERE group_row.code = 'manager'
         OR EXISTS (
           SELECT 1
           FROM public.sys_map_user_group_activity existing_mapping
           JOIN public.sys_activity existing_activity
             ON existing_activity.id = existing_mapping.activity_id
           WHERE existing_mapping.user_group_id = group_row.id
             AND existing_mapping.is_active
             AND existing_activity.code = ANY (ARRAY[
               'SC_OPERATIONS_VIEW', 'SC_OPERATIONS_ADD', 'SC_OPERATIONS_EDIT',
               'SW_OPERATIONS_VIEW', 'SW_OPERATIONS_ADD', 'SW_OPERATIONS_EDIT',
               'QS_OPERATIONS_VIEW', 'QS_OPERATIONS_ADD', 'QS_OPERATIONS_EDIT',
               'WB_OPERATIONS_VIEW', 'WB_OPERATIONS_ADD', 'WB_OPERATIONS_EDIT'
             ])
         )
    );

  INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
  SELECT group_row.id, dashboard_activity_id, true
  FROM public.sys_user_group group_row
  WHERE (
    group_row.code = 'manager'
    OR EXISTS (
      SELECT 1
      FROM public.sys_map_user_group_activity existing_mapping
      JOIN public.sys_activity existing_activity
        ON existing_activity.id = existing_mapping.activity_id
      WHERE existing_mapping.user_group_id = group_row.id
        AND existing_mapping.is_active
        AND existing_activity.code = ANY (ARRAY[
          'SC_OPERATIONS_VIEW', 'SC_OPERATIONS_ADD', 'SC_OPERATIONS_EDIT',
          'SW_OPERATIONS_VIEW', 'SW_OPERATIONS_ADD', 'SW_OPERATIONS_EDIT',
          'QS_OPERATIONS_VIEW', 'QS_OPERATIONS_ADD', 'QS_OPERATIONS_EDIT',
          'WB_OPERATIONS_VIEW', 'WB_OPERATIONS_ADD', 'WB_OPERATIONS_EDIT'
        ])
    )
  )
  AND NOT EXISTS (
    SELECT 1
    FROM public.sys_map_user_group_activity mapping
    WHERE mapping.user_group_id = group_row.id
      AND mapping.activity_id = dashboard_activity_id
  );
END;
$$;

DROP POLICY IF EXISTS "Users can view stone crusher daily entries" ON public.stone_crusher_daily_entries;
CREATE POLICY "Users can view stone crusher daily entries"
  ON public.stone_crusher_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('OPERATIONS_DASHBOARD_VIEW')
    OR public.has_activity('SC_OPERATIONS_VIEW')
    OR public.has_activity('SC_OPERATIONS_ADD')
    OR public.has_activity('SC_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can view sand washing daily entries" ON public.sand_washing_daily_entries;
CREATE POLICY "Users can view sand washing daily entries"
  ON public.sand_washing_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('OPERATIONS_DASHBOARD_VIEW')
    OR public.has_activity('SW_OPERATIONS_VIEW')
    OR public.has_activity('SW_OPERATIONS_ADD')
    OR public.has_activity('SW_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can view quarry site daily entries" ON public.quarry_site_daily_entries;
CREATE POLICY "Users can view quarry site daily entries"
  ON public.quarry_site_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('OPERATIONS_DASHBOARD_VIEW')
    OR public.has_activity('QS_OPERATIONS_VIEW')
    OR public.has_activity('QS_OPERATIONS_ADD')
    OR public.has_activity('QS_OPERATIONS_EDIT')
  );

DROP POLICY IF EXISTS "Users can view wobbler daily entries" ON public.wobbler_daily_entries;
CREATE POLICY "Users can view wobbler daily entries"
  ON public.wobbler_daily_entries FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('OPERATIONS_DASHBOARD_VIEW')
    OR public.has_activity('WB_OPERATIONS_VIEW')
    OR public.has_activity('WB_OPERATIONS_ADD')
    OR public.has_activity('WB_OPERATIONS_EDIT')
  );

NOTIFY pgrst, 'reload schema';
