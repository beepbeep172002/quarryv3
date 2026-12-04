/*
  # Stone Crusher measured stockpile volumes

  Plant capacity is now based on actual end-of-day stockpile volume readings:
  total measured cbm / operation hours. Existing estimated output columns are
  kept for backward compatibility.
*/

ALTER TABLE public.stone_crusher_daily_entries
  ADD COLUMN IF NOT EXISTS g1_volume_cbm numeric NOT NULL DEFAULT 0 CHECK (g1_volume_cbm >= 0),
  ADD COLUMN IF NOT EXISTS three_fourth_volume_cbm numeric NOT NULL DEFAULT 0 CHECK (three_fourth_volume_cbm >= 0),
  ADD COLUMN IF NOT EXISTS s_three_fourth_volume_cbm numeric NOT NULL DEFAULT 0 CHECK (s_three_fourth_volume_cbm >= 0),
  ADD COLUMN IF NOT EXISTS s1c_volume_cbm numeric NOT NULL DEFAULT 0 CHECK (s1c_volume_cbm >= 0),
  ADD COLUMN IF NOT EXISTS total_volume_cbm numeric GENERATED ALWAYS AS (
    ROUND(g1_volume_cbm + three_fourth_volume_cbm + s_three_fourth_volume_cbm + s1c_volume_cbm, 2)
  ) STORED,
  ADD COLUMN IF NOT EXISTS plant_capacity_cbm_per_hour numeric GENERATED ALWAYS AS (
    CASE
      WHEN operation_minutes > 0 THEN ROUND(
        (g1_volume_cbm + three_fourth_volume_cbm + s_three_fourth_volume_cbm + s1c_volume_cbm)
        / (operation_minutes::numeric / 60),
        2
      )
      ELSE 0
    END
  ) STORED;

COMMENT ON COLUMN public.stone_crusher_daily_entries.g1_volume_cbm IS 'Manual measured G1 stockpile volume in cubic meters.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.three_fourth_volume_cbm IS 'Manual measured 3/4 stockpile volume in cubic meters.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.s_three_fourth_volume_cbm IS 'Manual measured S-3/4 stockpile volume in cubic meters.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.s1c_volume_cbm IS 'Manual measured S1.C stockpile volume in cubic meters.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.total_volume_cbm IS 'Generated total measured stockpile volume in cubic meters.';
COMMENT ON COLUMN public.stone_crusher_daily_entries.plant_capacity_cbm_per_hour IS 'Generated plant capacity: total measured cbm divided by operation hours.';

NOTIFY pgrst, 'reload schema';
