/*
  # Workforce - default shift for imported employees

  Employees created by an attendance import had no shift, so every day they
  worked was flagged "No shift" and credited 0. This adds a default shift
  setting (the seeded "Day 7AM-4PM"), gives it to employees created by future
  imports, and assigns it once to active employees that still have no shift.
  Admins can change the default in Pay Rules & Holidays, and any employee's
  shift in Employees.
*/

ALTER TABLE public.wf_settings
  ADD COLUMN IF NOT EXISTS default_shift_id uuid REFERENCES public.wf_shifts(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.wf_settings.default_shift_id IS 'Shift given to employees created by an attendance import.';

UPDATE public.wf_settings
SET default_shift_id = (SELECT id FROM public.wf_shifts WHERE name = 'Day 7AM-4PM' LIMIT 1)
WHERE default_shift_id IS NULL;

-- One-time backfill for employees already created without a shift.
UPDATE public.wf_employees
SET shift_id = (SELECT default_shift_id FROM public.wf_settings LIMIT 1)
WHERE shift_id IS NULL
  AND status = 'active'
  AND (SELECT default_shift_id FROM public.wf_settings LIMIT 1) IS NOT NULL;

CREATE OR REPLACE FUNCTION public.wf_import_punches(
  p_file_name text,
  p_file_sha256 text,
  p_records jsonb,
  p_page_count integer DEFAULT 0,
  p_unparsed_pages integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  import_row public.wf_attendance_imports%ROWTYPE;
  record_item jsonb;
  day_item jsonb;
  punch_item jsonb;
  bio_id text;
  employee_name text;
  employee_dept text;
  selected_employee_id uuid;
  inserted_count integer;
  created_count integer := 0;
  employee_total integer := 0;
  punch_total integer := 0;
  punch_inserted integer := 0;
  min_date date;
  max_date date;
  day_value date;
  punch_text text;
  existing_import public.wf_attendance_imports%ROWTYPE;
  default_shift uuid;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('WF_ATTENDANCE_IMPORT')) THEN
    RAISE EXCEPTION 'Not authorized to import attendance.';
  END IF;
  IF p_file_sha256 IS NULL OR p_file_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'Invalid file fingerprint.';
  END IF;
  IF p_records IS NULL OR jsonb_typeof(p_records) <> 'array' OR jsonb_array_length(p_records) = 0 THEN
    RAISE EXCEPTION 'The file has no employee records to import.';
  END IF;

  SELECT * INTO existing_import FROM public.wf_attendance_imports WHERE file_sha256 = p_file_sha256;
  IF FOUND THEN
    RAISE EXCEPTION 'This file was already imported on % (%).',
      to_char(existing_import.created_at AT TIME ZONE 'Asia/Manila', 'YYYY-MM-DD HH24:MI'),
      existing_import.file_name;
  END IF;

  SELECT settings.default_shift_id INTO default_shift FROM public.wf_settings settings LIMIT 1;

  INSERT INTO public.wf_attendance_imports (file_name, file_sha256, page_count, unparsed_pages, imported_by)
  VALUES (left(COALESCE(NULLIF(trim(p_file_name), ''), 'attendance.pdf'), 255), p_file_sha256,
          GREATEST(COALESCE(p_page_count, 0), 0), GREATEST(COALESCE(p_unparsed_pages, 0), 0), auth.uid())
  RETURNING * INTO import_row;

  FOR record_item IN SELECT value FROM jsonb_array_elements(p_records) LOOP
    bio_id := public.wf_normalize_biometric_id(record_item->>'biometric_id');
    IF bio_id = '' OR bio_id !~ '^[0-9A-Za-z-]+$' THEN
      RAISE EXCEPTION 'Invalid biometric ID "%".', record_item->>'biometric_id';
    END IF;
    employee_name := COALESCE(NULLIF(trim(record_item->>'name'), ''), 'Biometric ' || bio_id);
    employee_dept := COALESCE(NULLIF(trim(record_item->>'dept'), ''), '');
    IF upper(employee_dept) = 'NONE' THEN employee_dept := ''; END IF;
    employee_total := employee_total + 1;

    -- Never overwrite an existing employee: names differ between sources.
    INSERT INTO public.wf_employees (biometric_id, full_name, department, shift_id, created_by)
    VALUES (bio_id, employee_name, employee_dept, default_shift, auth.uid())
    ON CONFLICT (biometric_id) DO NOTHING;
    GET DIAGNOSTICS inserted_count = ROW_COUNT;
    created_count := created_count + inserted_count;

    SELECT id INTO selected_employee_id FROM public.wf_employees WHERE biometric_id = bio_id;

    FOR day_item IN SELECT value FROM jsonb_array_elements(COALESCE(record_item->'days', '[]'::jsonb)) LOOP
      IF COALESCE(day_item->>'date', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN
        RAISE EXCEPTION 'Invalid attendance date "%".', day_item->>'date';
      END IF;
      day_value := (day_item->>'date')::date;
      min_date := LEAST(COALESCE(min_date, day_value), day_value);
      max_date := GREATEST(COALESCE(max_date, day_value), day_value);

      FOR punch_item IN SELECT value FROM jsonb_array_elements(COALESCE(day_item->'punches', '[]'::jsonb)) LOOP
        punch_text := punch_item #>> '{}';
        IF punch_text !~ '^([01]?\d|2[0-3]):[0-5]\d$' THEN
          RAISE EXCEPTION 'Invalid punch time "%" on %.', punch_text, day_value;
        END IF;
        punch_total := punch_total + 1;
        INSERT INTO public.wf_punches (employee_id, punched_at, import_id, source)
        VALUES (selected_employee_id, day_value + punch_text::time, import_row.id, 'pdf')
        ON CONFLICT (employee_id, punched_at) DO NOTHING;
        GET DIAGNOSTICS inserted_count = ROW_COUNT;
        punch_inserted := punch_inserted + inserted_count;
      END LOOP;
    END LOOP;
  END LOOP;

  UPDATE public.wf_attendance_imports
  SET date_from = min_date,
      date_to = max_date,
      employee_count = employee_total,
      employees_created = created_count,
      punch_count = punch_total,
      punches_inserted = punch_inserted
  WHERE id = import_row.id
  RETURNING * INTO import_row;

  RETURN jsonb_build_object(
    'import_id', import_row.id,
    'date_from', import_row.date_from,
    'date_to', import_row.date_to,
    'employees', employee_total,
    'employees_created', created_count,
    'punches', punch_total,
    'punches_inserted', punch_inserted,
    'punches_skipped', punch_total - punch_inserted
  );
END;
$$;

NOTIFY pgrst, 'reload schema';
