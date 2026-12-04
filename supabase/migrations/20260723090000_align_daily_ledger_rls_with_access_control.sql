/*
  # Align Daily Ledger RLS with Access Control

  The UI already shows Daily Ledger actions based on sys_activity mappings.
  This updates the transactions write policies to enforce those same activity
  codes at the database layer, so encoder edits are not blocked by the older
  manager-only UPDATE policy.
*/

CREATE OR REPLACE FUNCTION public.has_activity(activity_code text, check_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.app_users app_user
    JOIN public.sys_user_group user_group
      ON user_group.code = app_user.role
     AND user_group.is_active = true
    JOIN public.sys_map_user_group_activity mapping
      ON mapping.user_group_id = user_group.id
     AND mapping.is_active = true
    JOIN public.sys_activity activity
      ON activity.id = mapping.activity_id
     AND activity.is_active = true
    WHERE app_user.id = check_user_id
      AND activity.code = activity_code
  );
$$;

DROP POLICY IF EXISTS "Managers can insert transactions" ON public.transactions;
DROP POLICY IF EXISTS "App users can insert transactions" ON public.transactions;
DROP POLICY IF EXISTS "Users with Daily Ledger Add can insert transactions" ON public.transactions;

CREATE POLICY "Users with Daily Ledger Add can insert transactions"
  ON public.transactions FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('DAILY_LEDGER_ADD')
  );

DROP POLICY IF EXISTS "Managers can update transactions" ON public.transactions;
DROP POLICY IF EXISTS "Users with Daily Ledger Edit can update transactions" ON public.transactions;

CREATE POLICY "Users with Daily Ledger Edit can update transactions"
  ON public.transactions FOR UPDATE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('DAILY_LEDGER_EDIT')
  )
  WITH CHECK (
    public.is_manager()
    OR public.has_activity('DAILY_LEDGER_EDIT')
  );

DROP POLICY IF EXISTS "Managers can delete transactions" ON public.transactions;
DROP POLICY IF EXISTS "Users with Daily Ledger Delete can delete transactions" ON public.transactions;

CREATE POLICY "Users with Daily Ledger Delete can delete transactions"
  ON public.transactions FOR DELETE
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('DAILY_LEDGER_DELETE')
  );
