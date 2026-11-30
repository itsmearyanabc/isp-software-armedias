-- ============================================================================
-- AR Medias CRM — signed public bill / receipt documents
-- ============================================================================
-- Public documents are intentionally available without a CRM login only when
-- the caller holds the unguessable per-document signature generated for an
-- authorised tenant user.  Tenant id + sequential document id alone is not a
-- credential and must never expose a customer's document.

CREATE OR REPLACE FUNCTION public.document_share_signature(
  p_kind TEXT,
  p_id BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_tenant TEXT;
  v_secret TEXT;
  v_kind TEXT := lower(trim(coalesce(p_kind, '')));
  v_exists BOOLEAN := FALSE;
BEGIN
  SELECT u.tenant_id INTO v_tenant
  FROM public.crm_users u
  WHERE u.auth_user_id = auth.uid()
    AND NOT u.is_deleted
    AND u.status = 'Active'
  LIMIT 1;

  IF v_tenant IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Authorised workspace not found');
  END IF;
  IF v_kind NOT IN ('inv', 'rcp') OR p_id IS NULL OR p_id < 1 THEN
    RETURN jsonb_build_object('success', false, 'message', 'Invalid document');
  END IF;

  IF v_kind = 'inv' THEN
    SELECT EXISTS(SELECT 1 FROM public.invoices WHERE tenant_id = v_tenant AND id = p_id AND NOT is_deleted) INTO v_exists;
  ELSE
    SELECT EXISTS(SELECT 1 FROM public.payments WHERE tenant_id = v_tenant AND id = p_id AND NOT is_deleted) INTO v_exists;
  END IF;
  IF NOT v_exists THEN
    RETURN jsonb_build_object('success', false, 'message', 'Document not found');
  END IF;

  SELECT doc_secret INTO v_secret FROM public.tenant_settings WHERE tenant_id = v_tenant;
  IF v_secret IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Document sharing is not configured');
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'signature', encode(hmac(v_tenant || '|' || v_kind || '|' || p_id::TEXT, v_secret, 'sha256'), 'hex')
  );
END;
$$;

REVOKE ALL ON FUNCTION public.document_share_signature(TEXT, BIGINT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.document_share_signature(TEXT, BIGINT) TO authenticated;

DROP FUNCTION IF EXISTS public.get_public_doc(TEXT, TEXT, BIGINT);

CREATE OR REPLACE FUNCTION public.get_public_doc(
  p_co TEXT,
  p_kind TEXT,
  p_id BIGINT,
  p_signature TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  t RECORD;
  ts JSONB;
  inv RECORD;
  pay RECORD;
  cust RECORD;
  v_kind TEXT := lower(trim(coalesce(p_kind, '')));
  v_expected TEXT;
BEGIN
  SELECT * INTO t
  FROM public.tenants
  WHERE tenant_id = upper(trim(coalesce(p_co, '')))
    AND NOT is_deleted
  LIMIT 1;

  IF t IS NULL OR v_kind NOT IN ('inv', 'rcp') OR p_id IS NULL OR p_id < 1 THEN
    RETURN jsonb_build_object('success', false, 'message', 'Document not found');
  END IF;

  SELECT doc_secret INTO v_expected FROM public.tenant_settings WHERE tenant_id = t.tenant_id;
  v_expected := encode(hmac(t.tenant_id || '|' || v_kind || '|' || p_id::TEXT, coalesce(v_expected, ''), 'sha256'), 'hex');
  IF coalesce(p_signature, '') = '' OR NOT (extensions.digest(p_signature, 'sha256') = extensions.digest(v_expected, 'sha256')) THEN
    RETURN jsonb_build_object('success', false, 'message', 'Document not found');
  END IF;

  SELECT settings INTO ts FROM public.tenant_settings WHERE tenant_id = t.tenant_id;
  IF v_kind = 'inv' THEN
    SELECT * INTO inv FROM public.invoices WHERE tenant_id = t.tenant_id AND id = p_id AND NOT is_deleted LIMIT 1;
    IF inv IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Document not found'); END IF;
    SELECT * INTO cust FROM public.customers WHERE tenant_id = t.tenant_id AND id = inv.customer_id LIMIT 1;
    RETURN jsonb_build_object('success', true, 'kind', 'inv',
      'company', jsonb_build_object('name', t.company_name, 'phone', t.phone, 'email', t.email, 'address', t.address, 'settings', coalesce(ts, '{}'::jsonb)),
      'doc', to_jsonb(inv),
      'customer', CASE WHEN cust IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('full_name', cust.full_name, 'phone', cust.phone, 'email', coalesce(cust.email,''), 'address', cust.address, 'customer_code', cust.customer_code, 'current_balance', cust.current_balance, 'previous_balance', cust.previous_balance) END
    );
  END IF;

  SELECT * INTO pay FROM public.payments WHERE tenant_id = t.tenant_id AND id = p_id AND NOT is_deleted LIMIT 1;
  IF pay IS NULL THEN RETURN jsonb_build_object('success', false, 'message', 'Document not found'); END IF;
  SELECT * INTO cust FROM public.customers WHERE tenant_id = t.tenant_id AND id = pay.customer_id LIMIT 1;
  RETURN jsonb_build_object('success', true, 'kind', 'rcp',
    'company', jsonb_build_object('name', t.company_name, 'phone', t.phone, 'email', t.email, 'address', t.address, 'settings', coalesce(ts, '{}'::jsonb)),
    'doc', to_jsonb(pay),
    'customer', CASE WHEN cust IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('full_name', cust.full_name, 'phone', cust.phone, 'email', coalesce(cust.email,''), 'address', cust.address, 'customer_code', cust.customer_code, 'current_balance', cust.current_balance, 'previous_balance', coalesce(cust.previous_balance, 0)) END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_doc(TEXT, TEXT, BIGINT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_doc(TEXT, TEXT, BIGINT, TEXT) TO anon, authenticated;
