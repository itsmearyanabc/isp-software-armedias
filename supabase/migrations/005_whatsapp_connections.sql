-- Official Meta WhatsApp credentials are server-only.  They are deliberately
-- separate from tenant_settings, which signed-in staff can read for normal UI
-- configuration.
CREATE TABLE IF NOT EXISTS public.whatsapp_connections (
  tenant_id TEXT PRIMARY KEY REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  phone_id TEXT NOT NULL DEFAULT '',
  access_token TEXT NOT NULL DEFAULT '',
  invoice_template TEXT NOT NULL DEFAULT 'invoice_bill',
  receipt_template TEXT NOT NULL DEFAULT 'payment_receipt',
  lang TEXT NOT NULL DEFAULT 'en',
  auto_send BOOLEAN NOT NULL DEFAULT FALSE,
  display_number TEXT NOT NULL DEFAULT '',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Move any legacy browser-visible WhatsApp token into the server-only table,
-- then remove it from regular tenant configuration. This is safe to re-run.
INSERT INTO public.whatsapp_connections
  (tenant_id, phone_id, access_token, invoice_template, receipt_template, lang, auto_send, display_number)
SELECT tenant_id,
       coalesce(whatsapp_config->>'phone_id',''),
       coalesce(whatsapp_config->>'token',''),
       coalesce(nullif(whatsapp_config->>'template',''),'invoice_bill'),
       coalesce(nullif(whatsapp_config->>'receipt_template',''),'payment_receipt'),
       coalesce(nullif(whatsapp_config->>'lang',''),'en'),
       coalesce((whatsapp_config->>'auto')::boolean,false),
       coalesce(whatsapp_config->>'number','')
FROM public.tenant_settings
WHERE coalesce(whatsapp_config->>'phone_id','') <> ''
  AND coalesce(whatsapp_config->>'token','') <> ''
ON CONFLICT (tenant_id) DO NOTHING;

UPDATE public.tenant_settings
SET whatsapp_config = whatsapp_config - 'token'
WHERE whatsapp_config ? 'token';
ALTER TABLE public.whatsapp_connections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.whatsapp_connections FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.whatsapp_manager_tenant()
RETURNS TEXT LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT tenant_id FROM public.crm_users
  WHERE auth_user_id = auth.uid() AND NOT is_deleted AND status = 'Active'
    AND role IN ('super_admin','admin')
  ORDER BY id LIMIT 1
$$;

CREATE OR REPLACE FUNCTION public.get_whatsapp_config()
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r RECORD; tid TEXT := public.whatsapp_manager_tenant();
BEGIN
  IF tid IS NULL THEN RETURN jsonb_build_object('success',false,'message','Only an owner or admin can manage WhatsApp'); END IF;
  SELECT * INTO r FROM public.whatsapp_connections WHERE tenant_id=tid;
  RETURN jsonb_build_object('success',true,'data',jsonb_build_object(
    'phone_id',coalesce(r.phone_id,''),'token_saved',coalesce(r.access_token,'') <> '',
    'token_hint',CASE WHEN coalesce(r.access_token,'')='' THEN '' ELSE '••••' || right(r.access_token,4) END,
    'template',coalesce(r.invoice_template,'invoice_bill'),'receipt_template',coalesce(r.receipt_template,'payment_receipt'),
    'lang',coalesce(r.lang,'en'),'auto',coalesce(r.auto_send,false),'number',coalesce(r.display_number,''))) ;
END $$;

CREATE OR REPLACE FUNCTION public.save_whatsapp_config(p JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE tid TEXT := public.whatsapp_manager_tenant(); old RECORD; tok TEXT;
BEGIN
  IF tid IS NULL THEN RETURN jsonb_build_object('success',false,'message','Only an owner or admin can manage WhatsApp'); END IF;
  IF coalesce((p->>'disconnect')::boolean,false) THEN DELETE FROM public.whatsapp_connections WHERE tenant_id=tid; RETURN jsonb_build_object('success',true,'message','WhatsApp disconnected'); END IF;
  SELECT * INTO old FROM public.whatsapp_connections WHERE tenant_id=tid;
  tok := coalesce(nullif(trim(coalesce(p->>'token','')),''), old.access_token, '');
  IF trim(coalesce(p->>'phone_id',''))='' OR tok='' THEN RETURN jsonb_build_object('success',false,'message','Phone Number ID and Access Token are required'); END IF;
  INSERT INTO public.whatsapp_connections(tenant_id,phone_id,access_token,invoice_template,receipt_template,lang,auto_send,display_number)
  VALUES(tid,trim(p->>'phone_id'),tok,lower(coalesce(nullif(trim(p->>'template'),''),'invoice_bill')),lower(coalesce(nullif(trim(p->>'receipt_template'),''),'payment_receipt')),coalesce(nullif(trim(p->>'lang'),''),'en'),coalesce((p->>'auto')::boolean,false),coalesce(p->>'number',''))
  ON CONFLICT(tenant_id) DO UPDATE SET phone_id=excluded.phone_id,access_token=excluded.access_token,invoice_template=excluded.invoice_template,receipt_template=excluded.receipt_template,lang=excluded.lang,auto_send=excluded.auto_send,display_number=excluded.display_number,updated_at=now();
  RETURN jsonb_build_object('success',true,'message','WhatsApp credentials saved securely');
END $$;

REVOKE ALL ON FUNCTION public.get_whatsapp_config() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.save_whatsapp_config(JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_whatsapp_config() TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_whatsapp_config(JSONB) TO authenticated;
