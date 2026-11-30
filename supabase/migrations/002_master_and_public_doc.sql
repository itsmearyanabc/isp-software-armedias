-- ============================================================================
-- AR Medias CRM — Fast Public Bill/Receipt Links & Master Console RPCs
-- ============================================================================

-- 1. Fast Public Bill / Receipt lookup (for crm.armedias.com/b)
CREATE OR REPLACE FUNCTION public.get_public_doc(
  p_co TEXT,
  p_kind TEXT,
  p_id BIGINT
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  t RECORD;
  ts JSONB;
  inv RECORD;
  pay RECORD;
  cust RECORD;
BEGIN
  SELECT * INTO t FROM public.tenants WHERE tenant_id = upper(trim(coalesce(p_co, ''))) AND NOT is_deleted LIMIT 1;
  IF t IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Business not found');
  END IF;
  SELECT settings INTO ts FROM public.tenant_settings WHERE tenant_id = t.tenant_id;

  IF lower(trim(coalesce(p_kind, ''))) = 'inv' THEN
    SELECT * INTO inv FROM public.invoices WHERE tenant_id = t.tenant_id AND id = p_id AND NOT is_deleted LIMIT 1;
    IF inv IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Invoice not found'); END IF;
    SELECT * INTO cust FROM public.customers WHERE tenant_id = t.tenant_id AND id = inv.customer_id LIMIT 1;
    RETURN jsonb_build_object(
      'success', true, 'kind', 'inv',
      'company', jsonb_build_object('name', t.company_name, 'phone', t.phone, 'email', t.email, 'address', t.address, 'settings', coalesce(ts, '{}'::jsonb)),
      'doc', to_jsonb(inv),
      'customer', CASE WHEN cust IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('full_name', cust.full_name, 'phone', cust.phone, 'email', coalesce(cust.email,''), 'address', cust.address, 'customer_code', cust.customer_code, 'current_balance', cust.current_balance, 'previous_balance', cust.previous_balance) END
    );
  ELSIF lower(trim(coalesce(p_kind, ''))) = 'rcp' THEN
    SELECT * INTO pay FROM public.payments WHERE tenant_id = t.tenant_id AND id = p_id AND NOT is_deleted LIMIT 1;
    IF pay IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Receipt not found'); END IF;
    SELECT * INTO cust FROM public.customers WHERE tenant_id = t.tenant_id AND id = pay.customer_id LIMIT 1;
    RETURN jsonb_build_object(
      'success', true, 'kind', 'rcp',
      'company', jsonb_build_object('name', t.company_name, 'phone', t.phone, 'email', t.email, 'address', t.address, 'settings', coalesce(ts, '{}'::jsonb)),
      'doc', to_jsonb(pay),
      'customer', CASE WHEN cust IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('full_name', cust.full_name, 'phone', cust.phone, 'email', coalesce(cust.email,''), 'address', cust.address, 'customer_code', cust.customer_code, 'current_balance', cust.current_balance, 'previous_balance', coalesce(cust.previous_balance, 0)) END
    );
  END IF;

  RETURN jsonb_build_object('success', false, 'message', 'Invalid document type');
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_public_doc(TEXT, TEXT, BIGINT) TO anon, authenticated;
