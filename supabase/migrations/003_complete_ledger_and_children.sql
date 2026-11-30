-- ============================================================================
-- AR Medias CRM — Complete Child Tables & Atomic Balance Ledger RPC
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.payment_allocations (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  payment_id BIGINT REFERENCES public.payments(id) ON DELETE CASCADE,
  invoice_id BIGINT REFERENCES public.invoices(id) ON DELETE CASCADE,
  amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.expense_payments (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  expense_id BIGINT REFERENCES public.expenses(id) ON DELETE CASCADE,
  amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  payment_date DATE DEFAULT CURRENT_DATE,
  payment_method TEXT DEFAULT 'cash',
  reference TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  created_by_user_id TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.complaint_attachments (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  complaint_id BIGINT REFERENCES public.complaints(id) ON DELETE CASCADE,
  file_path TEXT NOT NULL,
  original_name TEXT DEFAULT '',
  uploaded_by TEXT DEFAULT '',
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS public.customer_documents (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  customer_id BIGINT REFERENCES public.customers(id) ON DELETE CASCADE,
  doc_type TEXT DEFAULT 'other',
  file_path TEXT NOT NULL,
  original_name TEXT DEFAULT '',
  uploaded_by TEXT DEFAULT '',
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS public.collection_visits (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  collection_run_id BIGINT REFERENCES public.collection_runs(id) ON DELETE CASCADE,
  customer_id BIGINT REFERENCES public.customers(id) ON DELETE SET NULL,
  visit_date DATE DEFAULT CURRENT_DATE,
  outcome TEXT DEFAULT 'collected',
  amount_collected NUMERIC(12,2) DEFAULT 0,
  payment_method TEXT DEFAULT 'cash',
  promised_amount NUMERIC(12,2),
  promised_date DATE,
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.payment_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expense_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.complaint_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collection_visits ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'payment_allocations','expense_payments','complaint_attachments','customer_documents','collection_visits'
  ] LOOP
    EXECUTE format('DROP POLICY IF EXISTS tenant_iso ON public.%I', tbl);
    EXECUTE format(
      'CREATE POLICY tenant_iso ON public.%I FOR ALL USING (tenant_id = public.my_tenant_id()) WITH CHECK (tenant_id = public.my_tenant_id())',
      tbl
    );
  END LOOP;
END $$;

-- Atomic PostgreSQL balance recalculation (replaces slow Google Sheets recalcBalances_)
CREATE OR REPLACE FUNCTION public.recalc_tenant_balances(p_tid TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  tid TEXT := coalesce(nullif(trim(p_tid), ''), public.my_tenant_id());
  cur_month TEXT := to_char(CURRENT_DATE, 'YYYY-MM');
BEGIN
  IF tid IS NULL OR tid = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'No tenant context');
  END IF;

  -- Verify caller owns this tenant when called via RPC
  IF auth.uid() IS NOT NULL AND tid <> public.my_tenant_id() THEN
    RETURN jsonb_build_object('success', false, 'message', 'Access denied');
  END IF;

  -- 1. Recompute paid_amount, balance, and status on every active invoice
  WITH inv_paid AS (
    SELECT invoice_id, coalesce(sum(amount), 0) AS paid
    FROM public.payments
    WHERE tenant_id = tid AND NOT is_deleted AND invoice_id IS NOT NULL
    GROUP BY invoice_id
  )
  UPDATE public.invoices i
  SET
    paid_amount = round(coalesce(p.paid, 0), 2),
    balance = greatest(0, round(i.total - coalesce(p.paid, 0), 2)),
    status = CASE
      WHEN coalesce(p.paid, 0) <= 0.009 AND i.due_date IS NOT NULL AND i.due_date < CURRENT_DATE THEN 'overdue'
      WHEN coalesce(p.paid, 0) <= 0.009 THEN 'unpaid'
      WHEN (i.total - coalesce(p.paid, 0)) > 0.009 AND i.due_date IS NOT NULL AND i.due_date < CURRENT_DATE THEN 'overdue'
      WHEN (i.total - coalesce(p.paid, 0)) > 0.009 THEN 'partial'
      ELSE 'paid'
    END,
    updated_at = NOW()
  FROM (SELECT id FROM public.invoices WHERE tenant_id = tid) sub
  LEFT JOIN inv_paid p ON p.invoice_id = sub.id
  WHERE i.id = sub.id AND i.tenant_id = tid;

  -- 2. Recompute current_balance and previous_balance on every active customer
  WITH inv_tot AS (
    SELECT customer_id,
      coalesce(sum(total), 0) AS billed,
      coalesce(sum(CASE WHEN left(billing_month, 7) < cur_month THEN total ELSE 0 END), 0) AS billed_prev
    FROM public.invoices
    WHERE tenant_id = tid AND NOT is_deleted AND customer_id IS NOT NULL
    GROUP BY customer_id
  ),
  pay_tot AS (
    SELECT customer_id,
      coalesce(sum(amount), 0) AS paid,
      coalesce(sum(CASE WHEN to_char(payment_date, 'YYYY-MM') < cur_month THEN amount ELSE 0 END), 0) AS paid_prev
    FROM public.payments
    WHERE tenant_id = tid AND NOT is_deleted AND customer_id IS NOT NULL
    GROUP BY customer_id
  )
  UPDATE public.customers c
  SET
    current_balance = round(coalesce(c.opening_balance, 0) + coalesce(it.billed, 0) - coalesce(pt.paid, 0), 2),
    previous_balance = greatest(0, round(coalesce(c.opening_balance, 0) + coalesce(it.billed_prev, 0) - coalesce(pt.paid_prev, 0), 2)),
    updated_at = NOW()
  FROM (SELECT id FROM public.customers WHERE tenant_id = tid) sub
  LEFT JOIN inv_tot it ON it.customer_id = sub.id
  LEFT JOIN pay_tot pt ON pt.customer_id = sub.id
  WHERE c.id = sub.id AND c.tenant_id = tid;

  RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.recalc_tenant_balances(TEXT) TO authenticated;
