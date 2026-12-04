/*
  Server-side guards for fuel entries (the UI shows friendlier warnings first).

  1. No future-dated fuel purchases, issuances or ledger movements
     (dates are checked against today in Asia/Manila).
  2. Hard cap on fuel purchase unit cost (P1,000 / L) to stop "total typed as
     price per liter" mistakes, e.g. P92,700 / L instead of P92.70 / L.
  3. Expenses linked to a fuel purchase cannot be edited to a different amount
     or date; fix the purchase via Reverse + re-encode instead.
*/

CREATE OR REPLACE FUNCTION public.guard_fuel_entry_dates()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  manila_today date := (now() AT TIME ZONE 'Asia/Manila')::date;
  entry_date date;
BEGIN
  IF TG_TABLE_NAME = 'fuel_purchases' THEN
    entry_date := NEW.purchase_date;
    IF NEW.unit_cost > 1000 THEN
      RAISE EXCEPTION 'Price per liter (%) is too high. Enter the price per liter, not the total amount.', NEW.unit_cost;
    END IF;
  ELSIF TG_TABLE_NAME = 'fuel_issuances' THEN
    entry_date := NEW.issuance_date;
  ELSE
    entry_date := NEW.movement_date;
  END IF;

  IF entry_date > manila_today THEN
    RAISE EXCEPTION 'Fuel entry date (%) cannot be in the future.', entry_date;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_fuel_purchase_entry ON public.fuel_purchases;
CREATE TRIGGER guard_fuel_purchase_entry
BEFORE INSERT OR UPDATE OF purchase_date, unit_cost ON public.fuel_purchases
FOR EACH ROW EXECUTE FUNCTION public.guard_fuel_entry_dates();

DROP TRIGGER IF EXISTS guard_fuel_issuance_entry ON public.fuel_issuances;
CREATE TRIGGER guard_fuel_issuance_entry
BEFORE INSERT OR UPDATE OF issuance_date ON public.fuel_issuances
FOR EACH ROW EXECUTE FUNCTION public.guard_fuel_entry_dates();

DROP TRIGGER IF EXISTS guard_fuel_ledger_entry ON public.fuel_inventory_ledger;
CREATE TRIGGER guard_fuel_ledger_entry
BEFORE INSERT OR UPDATE OF movement_date ON public.fuel_inventory_ledger
FOR EACH ROW EXECUTE FUNCTION public.guard_fuel_entry_dates();

CREATE OR REPLACE FUNCTION public.guard_fuel_linked_expense_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  purchase_row public.fuel_purchases%ROWTYPE;
BEGIN
  IF OLD.source_table IS DISTINCT FROM 'fuel_purchases' OR OLD.source_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF NEW.source_table IS DISTINCT FROM OLD.source_table OR NEW.source_id IS DISTINCT FROM OLD.source_id THEN
    RAISE EXCEPTION 'This expense is linked to a fuel purchase and cannot be unlinked.';
  END IF;

  SELECT * INTO purchase_row FROM public.fuel_purchases WHERE id = OLD.source_id;
  IF FOUND AND (NEW.amount IS DISTINCT FROM purchase_row.total_amount OR NEW.expense_date IS DISTINCT FROM purchase_row.purchase_date) THEN
    RAISE EXCEPTION 'This expense is linked to a fuel purchase. Reverse and re-encode the purchase in Fuel Management instead.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_fuel_linked_expense_update ON public.expenses;
CREATE TRIGGER guard_fuel_linked_expense_update
BEFORE UPDATE ON public.expenses
FOR EACH ROW EXECUTE FUNCTION public.guard_fuel_linked_expense_update();

-- Read-only check you can run anytime: linked fuel expenses that no longer match their purchase.
-- SELECT e.id, e.expense_date, e.amount, p.purchase_date, p.total_amount, p.supplier, p.reference_no
-- FROM public.expenses e JOIN public.fuel_purchases p ON p.id = e.source_id
-- WHERE e.source_table = 'fuel_purchases'
--   AND (e.amount <> p.total_amount OR e.expense_date <> p.purchase_date);
