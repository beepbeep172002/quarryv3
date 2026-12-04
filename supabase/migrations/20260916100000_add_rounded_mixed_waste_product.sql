/*
  # Sand Washing - Rounded Mixed waste product

  Adds Rounded Mixed to the allowed Sand Washing waste product values.
*/

ALTER TABLE public.sand_washing_daily_entries
  DROP CONSTRAINT IF EXISTS sand_washing_daily_entries_waste_product_check;

ALTER TABLE public.sand_washing_daily_entries
  ADD CONSTRAINT sand_washing_daily_entries_waste_product_check
  CHECK (waste_product IN ('Waste', '3/8', 'Rounded Mixed', 'N/A'));

NOTIFY pgrst, 'reload schema';
