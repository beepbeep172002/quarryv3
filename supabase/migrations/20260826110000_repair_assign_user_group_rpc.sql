/*
  # Repair dynamic user group assignment RPC

  Reinstalls the role validation trigger and assign_user_group RPC for
  environments where the Access Control UI was deployed before the matching
  database migration. Every statement is idempotent.
*/

CREATE OR REPLACE FUNCTION public.normalize_user_group_code(value text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT trim(both '_' from regexp_replace(lower(trim(coalesce(value, ''))), '[^a-z0-9]+', '_', 'g'));
$$;

ALTER TABLE public.app_users
DROP CONSTRAINT IF EXISTS app_users_role_check;

DO $$
DECLARE
  constraint_row record;
BEGIN
  FOR constraint_row IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.app_users'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%role%'
      AND pg_get_constraintdef(oid) ILIKE '%manager%'
      AND pg_get_constraintdef(oid) ILIKE '%operator%'
  LOOP
    EXECUTE format('ALTER TABLE public.app_users DROP CONSTRAINT IF EXISTS %I', constraint_row.conname);
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.validate_app_user_role()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.sys_user_group
    WHERE code = NEW.role
      AND is_active = true
  ) THEN
    RAISE EXCEPTION 'User group "%" does not exist or is inactive.', NEW.role;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS validate_app_user_role_before_save ON public.app_users;
CREATE TRIGGER validate_app_user_role_before_save
BEFORE INSERT OR UPDATE OF role ON public.app_users
FOR EACH ROW
EXECUTE FUNCTION public.validate_app_user_role();

CREATE OR REPLACE FUNCTION public.assign_user_group(
  p_user_id uuid,
  p_role text
)
RETURNS public.app_users
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  next_role text := public.normalize_user_group_code(p_role);
  updated_user public.app_users%ROWTYPE;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('USER_ACCOUNTS_MANAGE')) THEN
    RAISE EXCEPTION 'Not authorized to assign user groups.';
  END IF;

  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'You cannot change your own user group.';
  END IF;

  IF next_role = '' THEN
    RAISE EXCEPTION 'User group is required.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.sys_user_group
    WHERE code = next_role
      AND is_active = true
  ) THEN
    RAISE EXCEPTION 'User group "%" does not exist or is inactive.', next_role;
  END IF;

  UPDATE public.app_users
  SET role = next_role,
      updated_at = now()
  WHERE id = p_user_id
  RETURNING * INTO updated_user;

  IF updated_user.id IS NULL THEN
    RAISE EXCEPTION 'User profile not found.';
  END IF;

  RETURN updated_user;
END;
$$;

REVOKE ALL ON FUNCTION public.assign_user_group(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_user_group(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.validate_app_user_role() TO authenticated;

DROP POLICY IF EXISTS "Managers can update user roles" ON public.app_users;
DROP POLICY IF EXISTS "Authorized users can update user roles" ON public.app_users;
CREATE POLICY "Authorized users can update user roles"
  ON public.app_users FOR UPDATE
  USING (public.is_manager() OR public.has_activity('USER_ACCOUNTS_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('USER_ACCOUNTS_MANAGE'));

NOTIFY pgrst, 'reload schema';
