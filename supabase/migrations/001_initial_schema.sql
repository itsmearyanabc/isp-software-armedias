-- ============================================================================
-- AR Medias CRM — Supabase PostgreSQL Schema, RLS & RPCs
-- Primary database for crm.armedias.com (with Google Sheets as async backup)
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ----------------------------------------------------------------------------
-- 1. MASTER TABLES (Multi-tenant registry & platform logs)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.tenants (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT UNIQUE NOT NULL,                -- Auto-generated Business ID (e.g. FASTNET482)
  company_name TEXT NOT NULL,
  owner_name TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  phone_norm TEXT DEFAULT '',                    -- Last 10 digits for fast lookup & trial dedup
  email TEXT DEFAULT '',
  city TEXT DEFAULT '',
  address TEXT DEFAULT '',
  business_type TEXT NOT NULL DEFAULT 'general' CHECK (business_type IN ('isp','retail','services','general')),
  spreadsheet_id TEXT DEFAULT '',                -- Linked Google Sheet ID for async backup
  plan TEXT NOT NULL DEFAULT 'Trial',
  monthly_fee NUMERIC(12,2) NOT NULL DEFAULT 0,
  max_customers INTEGER NOT NULL DEFAULT 0,      -- 0 = unlimited
  max_users INTEGER NOT NULL DEFAULT 0,          -- 0 = unlimited
  start_date DATE NOT NULL DEFAULT CURRENT_DATE,
  expiry_date DATE NOT NULL DEFAULT (CURRENT_DATE + INTERVAL '2 days')::DATE,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','pending')),
  notes TEXT DEFAULT '',
  admin_username TEXT DEFAULT '',
  last_login TIMESTAMPTZ,
  last_login_user TEXT DEFAULT '',
  last_backup_at TIMESTAMPTZ,
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_tenants_phone_norm ON public.tenants(phone_norm) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_tenants_email ON public.tenants(LOWER(email)) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.master_logs (
  id BIGSERIAL PRIMARY KEY,
  action TEXT NOT NULL,
  tenant_id TEXT DEFAULT '',
  details TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 2. TENANT USERS & RBAC
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.crm_users (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  auth_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  username TEXT NOT NULL,
  email TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  phone_norm TEXT DEFAULT '',
  role TEXT NOT NULL DEFAULT 'super_admin' CHECK (role IN ('super_admin','admin','accountant','collector')),
  status TEXT NOT NULL DEFAULT 'Active' CHECK (status IN ('Active','Inactive')),
  full_name TEXT DEFAULT '',
  profile_image TEXT DEFAULT '',
  theme_mode TEXT NOT NULL DEFAULT 'light' CHECK (theme_mode IN ('light','dark')),
  theme_palette TEXT NOT NULL DEFAULT 'armedias',
  custom_colors JSONB DEFAULT '{}'::JSONB,
  last_login TIMESTAMPTZ,
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (tenant_id, username)
);

CREATE INDEX IF NOT EXISTS idx_crm_users_auth ON public.crm_users(auth_user_id) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_crm_users_email ON public.crm_users(LOWER(email)) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_crm_users_phone ON public.crm_users(phone_norm) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.roles (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  role_key TEXT NOT NULL,
  label TEXT NOT NULL,
  color TEXT NOT NULL DEFAULT '#1570EF',
  sort_order INTEGER NOT NULL DEFAULT 0,
  is_super BOOLEAN NOT NULL DEFAULT FALSE,
  hidden_signup BOOLEAN NOT NULL DEFAULT FALSE,
  perms JSONB NOT NULL DEFAULT '{}'::JSONB,
  UNIQUE (tenant_id, role_key)
);

CREATE TABLE IF NOT EXISTS public.tenant_settings (
  tenant_id TEXT PRIMARY KEY REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  settings JSONB NOT NULL DEFAULT '{}'::JSONB,
  whatsapp_config JSONB NOT NULL DEFAULT '{}'::JSONB,
  doc_secret TEXT NOT NULL DEFAULT encode(gen_random_bytes(16), 'hex'),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 3. CORE BUSINESS TABLES (Tenant-isolated via tenant_id)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.areas (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  city TEXT DEFAULT '',
  description TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'active',
  country TEXT DEFAULT 'IN',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_areas_tenant ON public.areas(tenant_id) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.packages (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  speed_mbps NUMERIC(10,2) DEFAULT 0,
  price NUMERIC(12,2) NOT NULL DEFAULT 0,
  billing_cycle TEXT NOT NULL DEFAULT 'monthly',
  description TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'active',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_packages_tenant ON public.packages(tenant_id) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.customers (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  customer_code TEXT NOT NULL,
  full_name TEXT NOT NULL,
  phone TEXT DEFAULT '',
  phone_norm TEXT DEFAULT '',
  email TEXT DEFAULT '',
  cnic TEXT DEFAULT '',
  address TEXT DEFAULT '',
  area_id BIGINT REFERENCES public.areas(id) ON DELETE SET NULL,
  package_id BIGINT REFERENCES public.packages(id) ON DELETE SET NULL,
  installation_date DATE,
  monthly_due_day INTEGER DEFAULT 1,
  ip_address TEXT DEFAULT '',
  mac_address TEXT DEFAULT '',
  connection_status TEXT NOT NULL DEFAULT 'active',
  opening_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  previous_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  current_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (tenant_id, customer_code)
);
CREATE INDEX IF NOT EXISTS idx_customers_tenant ON public.customers(tenant_id) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_customers_phone ON public.customers(tenant_id, phone_norm) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.invoices (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  invoice_number TEXT NOT NULL,
  customer_id BIGINT REFERENCES public.customers(id) ON DELETE CASCADE,
  package_id BIGINT REFERENCES public.packages(id) ON DELETE SET NULL,
  billing_month TEXT NOT NULL DEFAULT '',           -- YYYY-MM
  amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  discount NUMERIC(12,2) NOT NULL DEFAULT 0,
  tax NUMERIC(12,2) NOT NULL DEFAULT 0,
  total NUMERIC(12,2) NOT NULL DEFAULT 0,
  previous_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  due_date DATE,
  status TEXT NOT NULL DEFAULT 'unpaid',
  paid_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  items JSONB DEFAULT '[]'::JSONB,
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (tenant_id, invoice_number)
);
CREATE INDEX IF NOT EXISTS idx_invoices_tenant_month ON public.invoices(tenant_id, billing_month) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_invoices_customer ON public.invoices(tenant_id, customer_id) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.payments (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  receipt_number TEXT NOT NULL,
  slip_code TEXT DEFAULT '',
  invoice_id BIGINT REFERENCES public.invoices(id) ON DELETE SET NULL,
  customer_id BIGINT REFERENCES public.customers(id) ON DELETE CASCADE,
  amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  payment_method TEXT NOT NULL DEFAULT 'cash',
  payment_date DATE NOT NULL DEFAULT CURRENT_DATE,
  collected_by TEXT DEFAULT '',
  reference_number TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (tenant_id, receipt_number)
);
CREATE INDEX IF NOT EXISTS idx_payments_tenant_date ON public.payments(tenant_id, payment_date) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.expenses (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  expense_date DATE NOT NULL DEFAULT CURRENT_DATE,
  category TEXT NOT NULL DEFAULT 'General',
  description TEXT DEFAULT '',
  amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  paid_by TEXT DEFAULT '',
  receipt_image TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_expenses_tenant ON public.expenses(tenant_id, expense_date) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.vendors (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  vendor_code TEXT NOT NULL,
  vendor_name TEXT NOT NULL,
  contact_person TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  email TEXT DEFAULT '',
  address TEXT DEFAULT '',
  city TEXT DEFAULT '',
  opening_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  current_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active',
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (tenant_id, vendor_code)
);

CREATE TABLE IF NOT EXISTS public.bank_accounts (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  account_name TEXT NOT NULL,
  account_title TEXT DEFAULT '',
  bank_name TEXT DEFAULT '',
  branch_name TEXT DEFAULT '',
  account_number TEXT DEFAULT '',
  iban TEXT DEFAULT '',
  account_type TEXT DEFAULT 'current',
  currency TEXT DEFAULT 'INR',
  opening_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  current_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  is_default BOOLEAN NOT NULL DEFAULT FALSE,
  status TEXT NOT NULL DEFAULT 'active',
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.complaints (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  ticket_number TEXT NOT NULL,
  customer_id BIGINT REFERENCES public.customers(id) ON DELETE SET NULL,
  subject TEXT NOT NULL,
  description TEXT DEFAULT '',
  priority TEXT NOT NULL DEFAULT 'medium',
  status TEXT NOT NULL DEFAULT 'open',
  assigned_to TEXT DEFAULT '',
  resolution TEXT DEFAULT '',
  resolved_at TIMESTAMPTZ,
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (tenant_id, ticket_number)
);
CREATE INDEX IF NOT EXISTS idx_complaints_tenant ON public.complaints(tenant_id, status) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.call_logs (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  customer_id BIGINT REFERENCES public.customers(id) ON DELETE SET NULL,
  invoice_id BIGINT REFERENCES public.invoices(id) ON DELETE SET NULL,
  called_by TEXT DEFAULT '',
  call_date TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  outcome TEXT DEFAULT '',
  promised_date DATE,
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.leads (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  full_name TEXT NOT NULL,
  phone TEXT DEFAULT '',
  alternate_phone TEXT DEFAULT '',
  email TEXT DEFAULT '',
  address TEXT DEFAULT '',
  area_id BIGINT REFERENCES public.areas(id) ON DELETE SET NULL,
  package_interested_id BIGINT REFERENCES public.packages(id) ON DELETE SET NULL,
  source TEXT DEFAULT 'website',
  status TEXT NOT NULL DEFAULT 'new',
  priority TEXT NOT NULL DEFAULT 'medium',
  owner_user_id TEXT DEFAULT '',
  expected_install_date DATE,
  quote_amount NUMERIC(12,2) DEFAULT 0,
  next_followup_date DATE,
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_leads_tenant ON public.leads(tenant_id, status) WHERE NOT is_deleted;

CREATE TABLE IF NOT EXISTS public.equipment (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  type TEXT DEFAULT 'Router',
  brand TEXT DEFAULT '',
  model TEXT DEFAULT '',
  serial TEXT DEFAULT '',
  mac TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'in_stock',
  assigned_to_customer_id BIGINT REFERENCES public.customers(id) ON DELETE SET NULL,
  assigned_at TIMESTAMPTZ,
  purchase_cost NUMERIC(12,2) DEFAULT 0,
  purchase_date DATE,
  vendor_name TEXT DEFAULT '',
  location TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.collection_runs (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  collector_user_id TEXT DEFAULT '',
  collection_date DATE NOT NULL DEFAULT CURRENT_DATE,
  opening_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_collected_cash NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_collected_online NUMERIC(12,2) NOT NULL DEFAULT 0,
  total_expenses_paid NUMERIC(12,2) NOT NULL DEFAULT 0,
  closing_balance NUMERIC(12,2) NOT NULL DEFAULT 0,
  deposited_to_bank_amount NUMERIC(12,2) NOT NULL DEFAULT 0,
  deposit_date DATE,
  deposit_reference TEXT DEFAULT '',
  status TEXT NOT NULL DEFAULT 'open',
  notes TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.notifications (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  user_id TEXT DEFAULT '',
  title TEXT NOT NULL,
  message TEXT DEFAULT '',
  type TEXT DEFAULT 'info',
  is_read BOOLEAN NOT NULL DEFAULT FALSE,
  link TEXT DEFAULT '',
  is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.activity_logs (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  username TEXT NOT NULL,
  action TEXT NOT NULL,
  details TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_activity_logs_tenant ON public.activity_logs(tenant_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.api_keys (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  label TEXT NOT NULL,
  key_hash TEXT NOT NULL UNIQUE,
  key_prefix TEXT NOT NULL,
  created_by TEXT NOT NULL,
  last_used_at TIMESTAMPTZ,
  is_revoked BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Async Google Sheets backup queue
CREATE TABLE IF NOT EXISTS public.backup_sync_queue (
  id BIGSERIAL PRIMARY KEY,
  tenant_id TEXT NOT NULL REFERENCES public.tenants(tenant_id) ON DELETE CASCADE,
  table_name TEXT NOT NULL,
  record_id BIGINT,
  op TEXT NOT NULL CHECK (op IN ('upsert','delete','full_snapshot')),
  payload JSONB DEFAULT '{}'::JSONB,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','synced','failed')),
  attempts INTEGER NOT NULL DEFAULT 0,
  last_error TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  synced_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_backup_queue_pending ON public.backup_sync_queue(status, created_at) WHERE status = 'pending';

-- ----------------------------------------------------------------------------
-- 4. HELPER FUNCTIONS & ROW LEVEL SECURITY (RLS)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.norm_phone10(p TEXT)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN length(regexp_replace(coalesce(p, ''), '\D', '', 'g')) >= 7
    THEN right(regexp_replace(coalesce(p, ''), '\D', '', 'g'), 10)
    ELSE ''
  END;
$$;

CREATE OR REPLACE FUNCTION public.my_tenant_id()
RETURNS TEXT LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT tenant_id FROM public.crm_users
  WHERE auth_user_id = auth.uid() AND NOT is_deleted AND status = 'Active'
  ORDER BY id ASC LIMIT 1;
$$;

-- Enable RLS on all tenant-scoped tables
ALTER TABLE public.tenants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.crm_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tenant_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.areas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.packages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bank_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.complaints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.call_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.equipment ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collection_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.activity_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.backup_sync_queue ENABLE ROW LEVEL SECURITY;

-- Tenant isolation policies
DROP POLICY IF EXISTS tenants_self_read ON public.tenants;
CREATE POLICY tenants_self_read ON public.tenants
  FOR SELECT USING (tenant_id = public.my_tenant_id() AND NOT is_deleted);

DROP POLICY IF EXISTS crm_users_tenant_iso ON public.crm_users;
CREATE POLICY crm_users_tenant_iso ON public.crm_users
  FOR ALL USING (tenant_id = public.my_tenant_id())
  WITH CHECK (tenant_id = public.my_tenant_id());

DO $$
DECLARE tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'roles','tenant_settings','areas','packages','customers','invoices','payments',
    'expenses','vendors','bank_accounts','complaints','call_logs','leads',
    'equipment','collection_runs','notifications','activity_logs','api_keys','backup_sync_queue'
  ] LOOP
    EXECUTE format('DROP POLICY IF EXISTS tenant_iso ON public.%I', tbl);
    EXECUTE format(
      'CREATE POLICY tenant_iso ON public.%I FOR ALL USING (tenant_id = public.my_tenant_id()) WITH CHECK (tenant_id = public.my_tenant_id())',
      tbl
    );
  END LOOP;
END $$;

-- ----------------------------------------------------------------------------
-- 5. RPCs: AUTO BUSINESS ID SIGNUP, FLEXIBLE LOGIN, DASHBOARD STATS
-- ----------------------------------------------------------------------------

-- Generate unique Business ID from Business Name (e.g., RIYAFASH482)
CREATE OR REPLACE FUNCTION public.generate_business_id(p_name TEXT)
RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  base TEXT;
  candidate TEXT;
  tries INT := 0;
BEGIN
  base := upper(regexp_replace(coalesce(p_name, ''), '[^A-Za-z0-9]', '', 'g'));
  base := regexp_replace(base, '^[0-9]+', '');
  IF length(base) < 3 THEN base := 'ARM'; END IF;
  base := left(base, 7);
  LOOP
    candidate := base || lpad((floor(random() * 900) + 100)::int::text, 3, '0');
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.tenants WHERE tenant_id = candidate);
    tries := tries + 1;
    IF tries > 20 THEN
      candidate := 'ARM' || substr(md5(random()::text), 1, 6);
      EXIT;
    END IF;
  END LOOP;
  RETURN upper(candidate);
END;
$$;

-- Provision a new 3-day trial business for the currently authenticated Supabase user
CREATE OR REPLACE FUNCTION public.provision_trial_business(
  p_company_name TEXT,
  p_phone TEXT,
  p_email TEXT DEFAULT '',
  p_business_type TEXT DEFAULT 'general',
  p_demo BOOLEAN DEFAULT TRUE
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  uid UUID := auth.uid();
  ph10 TEXT := public.norm_phone10(p_phone);
  em TEXT := lower(trim(coalesce(p_email, '')));
  code TEXT;
  existing_tid TEXT;
  v_area_id BIGINT;
  v_pkg_id BIGINT;
  v_cust_id BIGINT;
BEGIN
  IF uid IS NULL THEN
    RETURN jsonb_build_object('success', false, 'message', 'Please sign in first.');
  END IF;

  -- Check if user already belongs to a business
  SELECT tenant_id INTO existing_tid FROM public.crm_users
  WHERE auth_user_id = uid AND NOT is_deleted LIMIT 1;
  IF existing_tid IS NOT NULL THEN
    RETURN jsonb_build_object('success', true, 'tenant_id', existing_tid, 'already_exists', true);
  END IF;

  IF trim(coalesce(p_company_name, '')) = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Business Name is required.');
  END IF;
  IF length(ph10) < 7 THEN
    RETURN jsonb_build_object('success', false, 'message', 'Please enter a valid phone number.');
  END IF;

  -- Trial deduplication on phone or email
  IF EXISTS (
    SELECT 1 FROM public.tenants
    WHERE NOT is_deleted AND (
      (ph10 <> '' AND phone_norm = ph10) OR
      (em <> '' AND lower(email) = em)
    )
  ) THEN
    RETURN jsonb_build_object('success', false, 'message', 'A business with this phone number or email already exists. Please sign in.');
  END IF;

  code := public.generate_business_id(p_company_name);

  INSERT INTO public.tenants (
    tenant_id, company_name, owner_name, phone, phone_norm, email,
    business_type, plan, start_date, expiry_date, status, notes, admin_username
  ) VALUES (
    code, trim(p_company_name), trim(p_company_name), trim(p_phone), ph10, em,
    CASE WHEN p_business_type IN ('isp','retail','services','general') THEN p_business_type ELSE 'general' END,
    'Trial', CURRENT_DATE, (CURRENT_DATE + INTERVAL '2 days')::DATE, 'active', 'Self sign-up · 3-day free trial',
    coalesce(nullif(split_part(em, '@', 1), ''), 'owner')
  );

  INSERT INTO public.crm_users (
    tenant_id, auth_user_id, username, email, phone, phone_norm, role, status, full_name
  ) VALUES (
    code, uid, coalesce(nullif(split_part(em, '@', 1), ''), 'owner'), em, trim(p_phone), ph10,
    'super_admin', 'Active', trim(p_company_name)
  );

  INSERT INTO public.tenant_settings (tenant_id, settings)
  VALUES (code, jsonb_build_object('company_name', trim(p_company_name), 'business_type', p_business_type, 'phone_country_code', '91'));

  IF p_demo THEN
    INSERT INTO public.areas (tenant_id, name, city, status) VALUES (code, 'Main Zone', 'City Center', 'active') RETURNING id INTO v_area_id;
    INSERT INTO public.packages (tenant_id, name, speed_mbps, price, billing_cycle, status) VALUES (code, 'Standard Plan', 50, 999, 'monthly', 'active') RETURNING id INTO v_pkg_id;
    INSERT INTO public.customers (tenant_id, customer_code, full_name, phone, phone_norm, area_id, package_id, connection_status, current_balance)
    VALUES (code, 'CUS-00001', 'Sample Customer', '9876543210', '9876543210', v_area_id, v_pkg_id, 'active', 999) RETURNING id INTO v_cust_id;
    INSERT INTO public.invoices (tenant_id, invoice_number, customer_id, package_id, billing_month, amount, total, due_date, status, balance)
    VALUES (code, 'INV-00001', v_cust_id, v_pkg_id, to_char(CURRENT_DATE, 'YYYY-MM'), 999, 999, (CURRENT_DATE + 7), 'unpaid', 999);
  END IF;

  INSERT INTO public.master_logs (action, tenant_id, details)
  VALUES ('Trial Started', code, trim(p_company_name) || ' · ' || trim(p_phone));

  RETURN jsonb_build_object('success', true, 'tenant_id', code, 'message', 'Workspace ready! Your Business ID is ' || code);
END;
$$;

-- Resolve Phone Number, Email ID, or Business ID -> Email for Supabase Auth signInWithPassword
CREATE OR REPLACE FUNCTION public.resolve_login_identifier(p_identifier TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  raw TEXT := trim(coalesce(p_identifier, ''));
  ph10 TEXT := public.norm_phone10(raw);
  found_email TEXT;
  found_tid TEXT;
BEGIN
  IF raw = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'Enter your Email, Phone Number, or Business ID.');
  END IF;

  IF position('@' IN raw) > 0 THEN
    SELECT email, tenant_id INTO found_email, found_tid FROM public.crm_users
    WHERE lower(email) = lower(raw) AND NOT is_deleted AND status = 'Active' LIMIT 1;
  ELSIF length(ph10) >= 7 AND raw ~ '^[0-9+\-\s()]+$' THEN
    SELECT email, tenant_id INTO found_email, found_tid FROM public.crm_users
    WHERE phone_norm = ph10 AND NOT is_deleted AND status = 'Active' LIMIT 1;
  ELSE
    SELECT u.email, u.tenant_id INTO found_email, found_tid
    FROM public.crm_users u
    WHERE u.tenant_id = upper(raw) AND NOT u.is_deleted AND u.status = 'Active'
    ORDER BY (u.role = 'super_admin') DESC, u.id ASC LIMIT 1;
  END IF;

  IF found_email IS NULL OR found_email = '' THEN
    RETURN jsonb_build_object('success', false, 'message', 'No active account found for "' || raw || '".');
  END IF;

  RETURN jsonb_build_object('success', true, 'email', found_email, 'tenant_id', found_tid);
END;
$$;

GRANT EXECUTE ON FUNCTION public.generate_business_id(TEXT) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.provision_trial_business(TEXT, TEXT, TEXT, TEXT, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_login_identifier(TEXT) TO anon, authenticated;
