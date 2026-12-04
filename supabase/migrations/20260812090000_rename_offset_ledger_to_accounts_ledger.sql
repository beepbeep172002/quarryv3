/*
  # Rename Offset Ledger display names

  Keeps existing route, table, and activity codes intact. This only updates
  user-facing names shown by access-control metadata.
*/

DO $$
BEGIN
  IF to_regclass('public.sys_module') IS NOT NULL THEN
    UPDATE public.sys_module
    SET name = 'Accounts Ledger',
        updated_at = now()
    WHERE code = 'HAULER_OFFSET_LEDGER';
  END IF;

  IF to_regclass('public.sys_sub_module') IS NOT NULL THEN
    UPDATE public.sys_sub_module
    SET name = 'Accounts Ledger',
        updated_at = now()
    WHERE code = 'HAULER_OFFSET_LEDGER_MAIN'
       OR nav_section = 'hauler-offset-ledger';
  END IF;

  IF to_regclass('public.sys_activity') IS NOT NULL THEN
    UPDATE public.sys_activity
    SET name = CASE code
      WHEN 'HAULER_OFFSET_LEDGER_VIEW' THEN 'View Accounts Ledger'
      WHEN 'HAULER_OFFSET_LEDGER_ADD' THEN 'Add Accounts Ledger Entries'
      WHEN 'HAULER_OFFSET_LEDGER_EXPORT' THEN 'Export Accounts Ledger'
      WHEN 'HAULER_OFFSET_LEDGER_VIEW_DETAIL' THEN 'View Accounts Ledger Details'
      WHEN 'HAULER_OFFSET_LEDGER_ADJUST' THEN 'Adjust Accounts Ledger'
      ELSE name
    END,
    updated_at = now()
    WHERE code IN (
      'HAULER_OFFSET_LEDGER_VIEW',
      'HAULER_OFFSET_LEDGER_ADD',
      'HAULER_OFFSET_LEDGER_EXPORT',
      'HAULER_OFFSET_LEDGER_VIEW_DETAIL',
      'HAULER_OFFSET_LEDGER_ADJUST'
    );
  END IF;
END;
$$;

NOTIFY pgrst, 'reload schema';
