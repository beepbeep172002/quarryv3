/*
  # Workforce departments and positions

  Edit Employee picks Department and Position from these lists instead of
  typing them, so the same department is not spelled three different ways.

  - wf_departments: name (unique, ignoring case and spaces), notes, is_active.
  - wf_positions: name, the department it belongs to (empty = any department),
    notes, is_active. The same position name can exist in two departments
    (for example Welder in Stone Crusher and in Sand Washing).
  - wf_employees.department and wf_employees.position stay text columns, so
    payroll, payslips and exports are unchanged.
  - Renaming a department or position also renames it on every employee that
    uses it.
  - Both lists start with the departments and positions employees already have.

  Who can change the lists: managers and users with WF_EMPLOYEES_MANAGE
  (the same people who can edit employees). Everyone with Workforce access can see them.
*/

-- Name comparison used everywhere here: case and extra spaces do not count.
CREATE OR REPLACE FUNCTION public.wf_name_key(value text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT lower(regexp_replace(btrim(COALESCE(value, '')), '\s+', ' ', 'g'));
$$;

CREATE TABLE IF NOT EXISTS public.wf_departments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  notes text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_wf_departments_name_unique
  ON public.wf_departments (public.wf_name_key(name));

CREATE TABLE IF NOT EXISTS public.wf_positions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  department_id uuid REFERENCES public.wf_departments(id) ON DELETE CASCADE,
  name text NOT NULL CHECK (length(btrim(name)) > 0),
  notes text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_wf_positions_name_unique
  ON public.wf_positions (COALESCE(department_id, '00000000-0000-0000-0000-000000000000'::uuid), public.wf_name_key(name));

CREATE INDEX IF NOT EXISTS idx_wf_positions_department ON public.wf_positions (department_id);

ALTER TABLE public.wf_departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wf_positions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Workforce users can view departments" ON public.wf_departments;
CREATE POLICY "Workforce users can view departments"
  ON public.wf_departments FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP POLICY IF EXISTS "Employee managers can insert departments" ON public.wf_departments;
CREATE POLICY "Employee managers can insert departments"
  ON public.wf_departments FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Employee managers can update departments" ON public.wf_departments;
CREATE POLICY "Employee managers can update departments"
  ON public.wf_departments FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Employee managers can delete departments" ON public.wf_departments;
CREATE POLICY "Employee managers can delete departments"
  ON public.wf_departments FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Workforce users can view positions" ON public.wf_positions;
CREATE POLICY "Workforce users can view positions"
  ON public.wf_positions FOR SELECT TO authenticated
  USING (public.wf_has_any_access());

DROP POLICY IF EXISTS "Employee managers can insert positions" ON public.wf_positions;
CREATE POLICY "Employee managers can insert positions"
  ON public.wf_positions FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Employee managers can update positions" ON public.wf_positions;
CREATE POLICY "Employee managers can update positions"
  ON public.wf_positions FOR UPDATE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'))
  WITH CHECK (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP POLICY IF EXISTS "Employee managers can delete positions" ON public.wf_positions;
CREATE POLICY "Employee managers can delete positions"
  ON public.wf_positions FOR DELETE TO authenticated
  USING (public.is_manager() OR public.has_activity('WF_EMPLOYEES_MANAGE'));

DROP TRIGGER IF EXISTS set_wf_departments_updated_at ON public.wf_departments;
CREATE TRIGGER set_wf_departments_updated_at
BEFORE UPDATE ON public.wf_departments
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS set_wf_positions_updated_at ON public.wf_positions;
CREATE TRIGGER set_wf_positions_updated_at
BEFORE UPDATE ON public.wf_positions
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS audit_wf_departments ON public.wf_departments;
CREATE TRIGGER audit_wf_departments
AFTER INSERT OR UPDATE OR DELETE ON public.wf_departments
FOR EACH ROW EXECUTE FUNCTION public.record_audit_log();

DROP TRIGGER IF EXISTS audit_wf_positions ON public.wf_positions;
CREATE TRIGGER audit_wf_positions
AFTER INSERT OR UPDATE OR DELETE ON public.wf_positions
FOR EACH ROW EXECUTE FUNCTION public.record_audit_log();

-- Renaming carries over to employees ----------------------------------------------
-- Only someone allowed to edit the list reaches these (RLS on the update), and they
-- can already edit employees, so running as the table owner gives them nothing new.
-- Trigger functions cannot be called directly, so no EXECUTE grant needs removing.

CREATE OR REPLACE FUNCTION public.wf_rename_department_on_employees()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.name IS DISTINCT FROM OLD.name THEN
    UPDATE public.wf_employees
    SET department = NEW.name
    WHERE public.wf_name_key(department) = public.wf_name_key(OLD.name);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS wf_departments_rename_employees ON public.wf_departments;
CREATE TRIGGER wf_departments_rename_employees
AFTER UPDATE OF name ON public.wf_departments
FOR EACH ROW EXECUTE FUNCTION public.wf_rename_department_on_employees();

CREATE OR REPLACE FUNCTION public.wf_rename_position_on_employees()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  department_name text;
BEGIN
  IF NEW.name IS DISTINCT FROM OLD.name THEN
    SELECT name INTO department_name FROM public.wf_departments WHERE id = NEW.department_id;
    UPDATE public.wf_employees
    SET position = NEW.name
    WHERE public.wf_name_key(position) = public.wf_name_key(OLD.name)
      AND (NEW.department_id IS NULL OR public.wf_name_key(department) = public.wf_name_key(department_name));
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS wf_positions_rename_employees ON public.wf_positions;
CREATE TRIGGER wf_positions_rename_employees
AFTER UPDATE OF name ON public.wf_positions
FOR EACH ROW EXECUTE FUNCTION public.wf_rename_position_on_employees();


-- Start the lists with what employees already have, keeping the most used spelling.
INSERT INTO public.wf_departments (name, created_by)
SELECT DISTINCT ON (public.wf_name_key(department)) regexp_replace(btrim(department), '\s+', ' ', 'g'), NULL
FROM public.wf_employees
WHERE public.wf_name_key(department) <> ''
GROUP BY department
ORDER BY public.wf_name_key(department), count(*) DESC, department
ON CONFLICT DO NOTHING;

INSERT INTO public.wf_positions (department_id, name, created_by)
SELECT DISTINCT ON (department.id, public.wf_name_key(employee.position)) department.id, regexp_replace(btrim(employee.position), '\s+', ' ', 'g'), NULL
FROM public.wf_employees employee
LEFT JOIN public.wf_departments department ON public.wf_name_key(department.name) = public.wf_name_key(employee.department)
WHERE public.wf_name_key(employee.position) <> ''
GROUP BY department.id, employee.position
ORDER BY department.id, public.wf_name_key(employee.position), count(*) DESC, employee.position
ON CONFLICT DO NOTHING;

NOTIFY pgrst, 'reload schema';
