/*
  # Fuel suppliers masterlist

  Fuel purchases pick the supplier from this list instead of typing it, so the
  same station is not spelled three different ways.

  - fuel_suppliers: name (unique, ignoring case and spaces), contact details,
    notes, and is_active. Suppliers are deactivated, never deleted, so old
    purchases keep their supplier name.
  - fuel_purchases.supplier stays a text column. Old purchases are unchanged.
  - The list starts with every supplier name already used in fuel purchases.

  New permission (Access Control → Fuel Management):
    FUEL_SUPPLIER_MANAGE  "Manage Fuel Suppliers"
  Managers get it automatically, and so does every user group that can already
  manage company equipment.
*/

CREATE TABLE IF NOT EXISTS public.fuel_suppliers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  contact_person text NOT NULL DEFAULT '',
  contact_no text NOT NULL DEFAULT '',
  address text NOT NULL DEFAULT '',
  notes text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_fuel_suppliers_name_unique
  ON public.fuel_suppliers (lower(btrim(name)));

CREATE INDEX IF NOT EXISTS idx_fuel_suppliers_active_name
  ON public.fuel_suppliers (is_active, name);

ALTER TABLE public.fuel_suppliers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view fuel suppliers" ON public.fuel_suppliers;
CREATE POLICY "Users can view fuel suppliers"
  ON public.fuel_suppliers FOR SELECT
  TO authenticated
  USING (
    public.is_manager()
    OR public.has_activity('FUEL_VIEW')
    OR public.has_activity('FUEL_PURCHASE_ADD')
    OR public.has_activity('FUEL_PURCHASE_EDIT')
    OR public.has_activity('FUEL_EXPORT')
    OR public.has_activity('FUEL_SUPPLIER_MANAGE')
  );

DROP POLICY IF EXISTS "Users can insert fuel suppliers" ON public.fuel_suppliers;
CREATE POLICY "Users can insert fuel suppliers"
  ON public.fuel_suppliers FOR INSERT
  TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('FUEL_SUPPLIER_MANAGE'));

DROP POLICY IF EXISTS "Users can update fuel suppliers" ON public.fuel_suppliers;
CREATE POLICY "Users can update fuel suppliers"
  ON public.fuel_suppliers FOR UPDATE
  TO authenticated
  USING (public.is_manager() OR public.has_activity('FUEL_SUPPLIER_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('FUEL_SUPPLIER_MANAGE'));

-- No DELETE policy: suppliers are deactivated, not deleted.

DROP TRIGGER IF EXISTS set_fuel_suppliers_updated_at ON public.fuel_suppliers;
CREATE TRIGGER set_fuel_suppliers_updated_at
BEFORE UPDATE ON public.fuel_suppliers
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_fuel_suppliers ON public.fuel_suppliers;
CREATE TRIGGER audit_fuel_suppliers
AFTER INSERT OR UPDATE OR DELETE ON public.fuel_suppliers
FOR EACH ROW
EXECUTE FUNCTION public.record_audit_log();

-- Start the list with the supplier names already used, keeping the most used spelling.
INSERT INTO public.fuel_suppliers (name)
SELECT DISTINCT ON (lower(btrim(supplier))) btrim(supplier)
FROM public.fuel_purchases
WHERE btrim(COALESCE(supplier, '')) <> ''
GROUP BY btrim(supplier)
ORDER BY lower(btrim(supplier)), count(*) DESC, btrim(supplier)
ON CONFLICT DO NOTHING;

-- Permission --------------------------------------------------------------------
DO $$
DECLARE
  fuel_sub_module_id uuid;
  manager_group_id uuid;
  equipment_activity_id uuid;
  selected_id uuid;
BEGIN
  IF to_regclass('public.sys_activity') IS NULL THEN RETURN; END IF;
  SELECT id INTO fuel_sub_module_id FROM public.sys_sub_module WHERE code = 'FUEL_MANAGEMENT_MAIN' LIMIT 1;
  IF fuel_sub_module_id IS NULL THEN RETURN; END IF;
  SELECT id INTO manager_group_id FROM public.sys_user_group WHERE code = 'manager' LIMIT 1;
  SELECT id INTO equipment_activity_id FROM public.sys_activity WHERE code = 'FUEL_EQUIPMENT_MANAGE' LIMIT 1;

  SELECT id INTO selected_id FROM public.sys_activity WHERE code = 'FUEL_SUPPLIER_MANAGE' LIMIT 1;
  IF selected_id IS NULL THEN
    INSERT INTO public.sys_activity (sub_module_id, code, name, action, sort_order, is_active)
    VALUES (fuel_sub_module_id, 'FUEL_SUPPLIER_MANAGE', 'Manage Fuel Suppliers', 'update', 9, true)
    RETURNING id INTO selected_id;
  END IF;

  IF manager_group_id IS NOT NULL THEN
    INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
    SELECT manager_group_id, selected_id, true
    WHERE NOT EXISTS (
      SELECT 1 FROM public.sys_map_user_group_activity m
      WHERE m.user_group_id = manager_group_id AND m.activity_id = selected_id
    );
  END IF;

  IF equipment_activity_id IS NOT NULL THEN
    INSERT INTO public.sys_map_user_group_activity (user_group_id, activity_id, is_active)
    SELECT DISTINCT m.user_group_id, selected_id, true
    FROM public.sys_map_user_group_activity m
    WHERE m.activity_id = equipment_activity_id
      AND m.is_active
      AND NOT EXISTS (
        SELECT 1 FROM public.sys_map_user_group_activity existing
        WHERE existing.user_group_id = m.user_group_id AND existing.activity_id = selected_id
      );
  END IF;
END;
$$;

NOTIFY pgrst, 'reload schema';
