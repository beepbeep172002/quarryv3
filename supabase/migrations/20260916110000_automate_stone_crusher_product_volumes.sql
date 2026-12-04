/*
  # Automate Stone Crusher product volumes

  Output rates are daily manual inputs. Product volumes are calculated from
  output rate x exact operation minutes. Nullable rates preserve compatibility
  with historical rows and clients that still submit measured volumes.
*/

ALTER TABLE public.stone_crusher_daily_entries
  ADD COLUMN IF NOT EXISTS g1_output_rate_cbm_per_hour numeric CHECK (g1_output_rate_cbm_per_hour >= 0),
  ADD COLUMN IF NOT EXISTS three_fourth_output_rate_cbm_per_hour numeric CHECK (three_fourth_output_rate_cbm_per_hour >= 0),
  ADD COLUMN IF NOT EXISTS s_three_fourth_output_rate_cbm_per_hour numeric CHECK (s_three_fourth_output_rate_cbm_per_hour >= 0),
  ADD COLUMN IF NOT EXISTS s1c_output_rate_cbm_per_hour numeric CHECK (s1c_output_rate_cbm_per_hour >= 0);

CREATE OR REPLACE FUNCTION public.calculate_stone_crusher_product_volumes()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.g1_output_rate_cbm_per_hour IS NOT NULL
    AND NEW.three_fourth_output_rate_cbm_per_hour IS NOT NULL
    AND NEW.s_three_fourth_output_rate_cbm_per_hour IS NOT NULL
    AND NEW.s1c_output_rate_cbm_per_hour IS NOT NULL
  THEN
    NEW.g1_volume_cbm := ROUND(NEW.g1_output_rate_cbm_per_hour * (NEW.operation_minutes::numeric / 60), 2);
    NEW.three_fourth_volume_cbm := ROUND(NEW.three_fourth_output_rate_cbm_per_hour * (NEW.operation_minutes::numeric / 60), 2);
    NEW.s_three_fourth_volume_cbm := ROUND(NEW.s_three_fourth_output_rate_cbm_per_hour * (NEW.operation_minutes::numeric / 60), 2);
    NEW.s1c_volume_cbm := ROUND(NEW.s1c_output_rate_cbm_per_hour * (NEW.operation_minutes::numeric / 60), 2);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS calculate_stone_crusher_product_volumes
  ON public.stone_crusher_daily_entries;

CREATE TRIGGER calculate_stone_crusher_product_volumes
BEFORE INSERT OR UPDATE OF
  operation_minutes,
  g1_output_rate_cbm_per_hour,
  three_fourth_output_rate_cbm_per_hour,
  s_three_fourth_output_rate_cbm_per_hour,
  s1c_output_rate_cbm_per_hour
ON public.stone_crusher_daily_entries
FOR EACH ROW
EXECUTE FUNCTION public.calculate_stone_crusher_product_volumes();

COMMENT ON COLUMN public.stone_crusher_daily_entries.g1_output_rate_cbm_per_hour IS 'Daily manual G1 output rate in cubic meters per hour.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.three_fourth_output_rate_cbm_per_hour IS 'Daily manual 3/4 output rate in cubic meters per hour.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.s_three_fourth_output_rate_cbm_per_hour IS 'Daily manual S-3/4 output rate in cubic meters per hour.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.s1c_output_rate_cbm_per_hour IS 'Daily manual S1.C output rate in cubic meters per hour.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.g1_volume_cbm IS 'G1 volume in cubic meters, automatically calculated when daily output rates are supplied.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.three_fourth_volume_cbm IS '3/4 volume in cubic meters, automatically calculated when daily output rates are supplied.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.s_three_fourth_volume_cbm IS 'S-3/4 volume in cubic meters, automatically calculated when daily output rates are supplied.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.s1c_volume_cbm IS 'S1.C volume in cubic meters, automatically calculated when daily output rates are supplied.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.total_volume_cbm IS 'Generated total of all Stone Crusher product volumes in cubic meters.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.plant_capacity_cbm_per_hour IS 'Generated plant capacity: total product volume divided by exact operation hours.';

NOTIFY pgrst, 'reload schema';
