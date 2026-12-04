/*
  # Add explicit Expenses Edit permission

  Past transaction editing already uses DAILY_LEDGER_EDIT. This migration adds a
  separate EXPENSES_EDIT activity so expense ledger edits can be controlled in
  Access Control independently from add/delete.
*/

DO $$
DECLARE
  expenses_module_id uuid;
  expenses_sub_module_id uuid;
  manager_group_id uuid;
  selected_activity_id uuid;
BEGIN
  IF to_regclass('public.sys_module') IS NULL
    OR to_regclass('public.sys_sub_module') IS NULL
    OR to_regclass('public.sys_activity') IS NULL
    OR to_regclass('public.sys_user_group') IS NULL
    OR to_regclass('public.sys_map_user_group_activity') IS NULL THEN
    RETURN;
  END IF;

  SELECT id INTO expenses_sub_module_id
  FROM public.sys_sub_module
  WHERE code IN ('EXPENSES', 'EXPENSES_MANAGEMENT')
     OR nav_section = 'expenses'
  ORDER BY sort_order
  LIMIT 1;

  IF expenses_sub_module_id IS NULL THEN
    SELECT id INTO expenses_module_id
    FROM public.sys_module
    WHERE code IN ('EXPENSES', 'EXPENSES_MANAGEMENT')
    LIMIT 1;

    IF expenses_module_id IS NULL THEN
      INSERT INTO public.sys_module (code, name, sort_order, is_active)
      VALUES ('EXPENSES', 'Expenses', 50, true)
      RETURNING id INTO expenses_module_id;
    END IF;

    INSERT INTO public.sys_sub_module (module_id, code, name, nav_section, sort_order, is_active)
    VALUES (expenses_module_id, 'EXPENSES_MANAGEMENT', 'Expenses Management', 'expenses', 10, true)
    RETURNING id INTO expenses_sub_module_id;
  END IF;

  SELECT id INTO selected_activity_id
  FROM public.sys_activity
  WHERE code = 'EXPENSES_EDIT'
  LIMIT 1;

  IF selected_activity_id IS NULL THEN
    INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
    VALUES (expenses_sub_module_id, 'EXPENSES_EDIT', 'Edit Expenses', 'edit', 3, true)
    RETURNING id INTO selected_activity_id;
  ELSE
    UPDATE public.sys_activity
    SET sub_module_id = expenses_sub_module_id,
        name = 'Edit Expenses',
        action = 'edit',
        is_active = true,
        updated_at = now()
    WHERE id = selected_activity_id;
  END IF;

  SELECT id INTO manager_group_id
  FROM public.sys_user_group
  WHERE code = 'manager'
  LIMIT 1;

  IF manager_group_id IS NOT NULL THEN
    INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
    SELECT manager_group_id, selected_activity_id, true
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.sys_map_user_group_activity mapping
      WHERE mapping.user_group_id = manager_group_id
        AND mapping.activity_id = selected_activity_id
    );
  END IF;
END;
$$;
