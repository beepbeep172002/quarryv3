/*
  # Add immutable transaction time

  Captures the system posting time for every transaction. This is intentionally
  not user-editable, so KPI reports can use a consistent system-captured time.
*/

ALTER TABLE public.transactions
ADD COLUMN IF NOT EXISTS transaction_time time without time zone;

UPDATE public.transactions
SET transaction_time = COALESCE(transaction_time, timezone('Asia/Manila', created_at)::time)
WHERE transaction_time IS NULL;

ALTER TABLE public.transactions
ALTER COLUMN transaction_time SET DEFAULT (timezone('Asia/Manila', now())::time);

ALTER TABLE public.transactions
ALTER COLUMN transaction_time SET NOT NULL;

CREATE OR REPLACE FUNCTION public.keep_transaction_time_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.transaction_time IS DISTINCT FROM OLD.transaction_time THEN
    NEW.transaction_time := OLD.transaction_time;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS keep_transaction_time_immutable ON public.transactions;
CREATE TRIGGER keep_transaction_time_immutable
BEFORE UPDATE ON public.transactions
FOR EACH ROW
EXECUTE FUNCTION public.keep_transaction_time_immutable();

CREATE INDEX IF NOT EXISTS idx_transactions_date_time
  ON public.transactions(transaction_date DESC, transaction_time DESC, created_at DESC);

NOTIFY pgrst, 'reload schema';
