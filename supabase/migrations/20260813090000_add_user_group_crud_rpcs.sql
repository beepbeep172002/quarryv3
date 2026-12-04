/*
  # User group CRUD RPCs

  Enables Access Control UI to create, rename, edit, and deactivate user groups
  without direct table writes from the browser.
*/

CREATE OR REPLACE FUNCTION public.normalize_user_group_code(value text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT trim(both '_' from regexp_replace(lower(trim(coalesce(value, ''))), '[^a-z0-9]+', '_', 'g'));
$$;

CREATE OR REPLACE FUNCTION public.create_user_group(
  p_code text,
  p_name text,
  p_description text DEFAULT ''
)
RETURNS public.sys_user_group
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  next_code text;
  group_row public.sys_user_group%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('USER_GROUP_ACCESS_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to create user groups.';
  END IF;

  next_code := public.normalize_user_group_code(coalesce(nullif(p_code, ''), p_name));

  IF next_code = '' OR nullif(trim(coalesce(p_name, '')), '') IS NULL THEN
    RAISE EXCEPTION 'User group name and code are required.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.sys_user_group WHERE code = next_code) THEN
    RAISE EXCEPTION 'A user group with code "%" already exists.', next_code;
  END IF;

  INSERT INTO public.sys_user_group (code, name, description, is_active)
  VALUES (next_code, trim(p_name), coalesce(p_description, ''), true)
  RETURNING * INTO group_row;

  RETURN group_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_user_group(
  p_group_id uuid,
  p_code text,
  p_name text,
  p_description text DEFAULT ''
)
RETURNS public.sys_user_group
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  current_row public.sys_user_group%ROWTYPE;
  next_code text;
  group_row public.sys_user_group%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('USER_GROUP_ACCESS_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to update user groups.';
  END IF;

  SELECT *
    INTO current_row
  FROM public.sys_user_group
  WHERE id = p_group_id
  FOR UPDATE;

  IF current_row.id IS NULL THEN
    RAISE EXCEPTION 'User group not found.';
  END IF;

  next_code := public.normalize_user_group_code(coalesce(nullif(p_code, ''), p_name));

  IF next_code = '' OR nullif(trim(coalesce(p_name, '')), '') IS NULL THEN
    RAISE EXCEPTION 'User group name and code are required.';
  END IF;

  IF current_row.code IN ('manager', 'operator') AND next_code <> current_row.code THEN
    RAISE EXCEPTION 'System user group codes cannot be changed.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.sys_user_group
    WHERE code = next_code
      AND id <> p_group_id
  ) THEN
    RAISE EXCEPTION 'A user group with code "%" already exists.', next_code;
  END IF;

  UPDATE public.sys_user_group
  SET code = next_code,
      name = trim(p_name),
      description = coalesce(p_description, ''),
      updated_at = now()
  WHERE id = p_group_id
  RETURNING * INTO group_row;

  IF next_code <> current_row.code THEN
    UPDATE public.app_users
    SET role = next_code,
        updated_at = now()
    WHERE role = current_row.code;
  END IF;

  RETURN group_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.deactivate_user_group(p_group_id uuid)
RETURNS public.sys_user_group
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  group_row public.sys_user_group%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('USER_GROUP_ACCESS_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to deactivate user groups.';
  END IF;

  SELECT *
    INTO group_row
  FROM public.sys_user_group
  WHERE id = p_group_id
  FOR UPDATE;

  IF group_row.id IS NULL THEN
    RAISE EXCEPTION 'User group not found.';
  END IF;

  IF group_row.code IN ('manager', 'operator') THEN
    RAISE EXCEPTION 'System user groups cannot be deactivated.';
  END IF;

  IF EXISTS (SELECT 1 FROM public.app_users WHERE role = group_row.code) THEN
    RAISE EXCEPTION 'Move users out of this group before deactivating it.';
  END IF;

  UPDATE public.sys_user_group
  SET is_active = false,
      updated_at = now()
  WHERE id = p_group_id
  RETURNING * INTO group_row;

  UPDATE public.sys_map_user_group_activity
  SET is_active = false,
      updated_at = now()
  WHERE user_group_id = p_group_id;

  RETURN group_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.normalize_user_group_code(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_user_group(text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_user_group(uuid, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.deactivate_user_group(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
