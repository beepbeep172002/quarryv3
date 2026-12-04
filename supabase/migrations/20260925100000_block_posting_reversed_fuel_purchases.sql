/*
  Block posting reversed fuel purchases to expenses.

  A fuel purchase whose inventory movement has been reversed (e.g. a test or
  mistyped entry) must not create a Diesel expense. Previously the purchase row
  stayed "unposted" after reversal and could still be posted, e.g. the
  2026-09-22 "javi test" purchase (1,000 L x P92,700 = P92.7M).
*/
CREATE OR REPLACE FUNCTION public.post_fuel_purchase_to_expenses(p_purchase_id uuid)
RETURNS public.fuel_purchases
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  purchase_row public.fuel_purchases%ROWTYPE;
  diesel_category_id uuid;
  linked_expense_id uuid;
BEGIN
  IF NOT (public.is_manager() OR public.has_activity('FUEL_PURCHASE_ADD')) THEN
    RAISE EXCEPTION 'Not authorized to post fuel purchases to expenses.';
  END IF;

  SELECT * INTO purchase_row FROM public.fuel_purchases WHERE id = p_purchase_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Fuel purchase not found.'; END IF;
  IF purchase_row.expense_id IS NOT NULL THEN RETURN purchase_row; END IF;

  IF EXISTS (
    SELECT 1
    FROM public.fuel_inventory_ledger original_movement
    JOIN public.fuel_inventory_ledger reversal_movement
      ON reversal_movement.reversal_of_ledger_id = original_movement.id
    WHERE original_movement.source_table = 'fuel_purchases'
      AND original_movement.source_id = purchase_row.id
      AND original_movement.movement_type = 'PURCHASE'
  ) THEN
    RAISE EXCEPTION 'This fuel purchase was reversed and can no longer be posted to expenses.';
  END IF;

  SELECT id INTO diesel_category_id FROM public.expense_categories WHERE lower(name) = 'diesel' ORDER BY is_default DESC LIMIT 1;
  IF diesel_category_id IS NULL THEN
    INSERT INTO public.expense_categories (name, is_default, "order") VALUES ('Diesel', true, 1) RETURNING id INTO diesel_category_id;
  END IF;

  INSERT INTO public.expenses (expense_date, category_id, amount, payee_supplier, description, liters_counter, source_table, source_id)
  VALUES (
    purchase_row.purchase_date, diesel_category_id, purchase_row.total_amount,
    purchase_row.supplier,
    CONCAT_WS(' ', 'Fuel purchase', NULLIF(purchase_row.reference_no, '')),
    purchase_row.liters, 'fuel_purchases', purchase_row.id
  )
  ON CONFLICT (source_table, source_id) WHERE source_table IS NOT NULL AND source_id IS NOT NULL
  DO UPDATE SET
    expense_date = EXCLUDED.expense_date,
    category_id = EXCLUDED.category_id,
    amount = EXCLUDED.amount,
    payee_supplier = EXCLUDED.payee_supplier,
    description = EXCLUDED.description,
    liters_counter = EXCLUDED.liters_counter
  RETURNING id INTO linked_expense_id;

  UPDATE public.fuel_purchases SET expense_id = linked_expense_id WHERE id = purchase_row.id RETURNING * INTO purchase_row;
  RETURN purchase_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.post_fuel_purchase_to_expenses(uuid) TO authenticated;
