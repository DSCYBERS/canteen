-- Smart Canteen Full Setup (All 6 scripts combined)

-- === schema.sql ===
-- =============================================================================
-- SU Smart Canteen — Centralized PostgreSQL / Supabase Migration Schema (V1.0)
-- REFERENCE ARTIFACT: Run inside your Supabase PostgreSQL project.
-- Single Source of Truth shared by the Vercel customer website and Android Admin APK.
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ---------- Enums ----------
CREATE TYPE customer_type_enum AS ENUM ('STUDENT', 'FACULTY_STAFF', 'VISITOR');

CREATE TYPE slot_status_enum AS ENUM (
    'OPEN',
    'MANUALLY_PAUSED',
    'CLOSED',
    'EXPIRED',
    'HOLIDAY',
    'TEMPORARILY_UNAVAILABLE'
);

CREATE TYPE order_status_enum AS ENUM (
    'PAYMENT_PENDING',
    'PAYMENT_UNDER_REVIEW',
    'PAYMENT_VERIFIED',
    'CONFIRMED',
    'SCHEDULED',
    'PREPARING',
    'PARTIALLY_PREPARED',
    'READY',
    'COLLECTED',
    'DELAYED',
    'CANCELLED',
    'REFUND_PENDING',
    'REFUNDED',
    'RESCHEDULE_REQUIRED'
);

CREATE TYPE payment_state_enum AS ENUM ('SUSPICIOUS', 'UNVERIFIED', 'CONFIRMED');
CREATE TYPE staff_role_enum AS ENUM ('OWNER', 'MANAGER', 'KITCHEN_STAFF', 'PICKUP_STAFF');

-- ---------- Staff / RBAC ----------
CREATE TABLE admin_users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    username TEXT UNIQUE NOT NULL,
    password_hash TEXT NOT NULL, -- Argon2id or bcrypt hash (never plaintext)
    role staff_role_enum NOT NULL DEFAULT 'KITCHEN_STAFF',
    active BOOLEAN NOT NULL DEFAULT TRUE,
    failed_attempts INT NOT NULL DEFAULT 0,
    locked_until TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Canteen Settings (Unlimited pre-orders enabled by default) ----------
CREATE TABLE canteen_settings (
    id INT PRIMARY KEY CHECK (id = 1),
    canteen_name TEXT NOT NULL DEFAULT 'Smart Canteen',
    upi_vpa TEXT NOT NULL,
    canteen_open BOOLEAN NOT NULL DEFAULT TRUE,
    real_payments_enabled BOOLEAN NOT NULL DEFAULT FALSE, -- Keep FALSE until university approval
    opening_hours TEXT NOT NULL DEFAULT '08:00 AM – 05:00 PM',
    slot_duration_minutes INT NOT NULL DEFAULT 15,
    morning_advance_ordering_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    configured_stations INT NOT NULL DEFAULT 2,
    active_staff_count INT NOT NULL DEFAULT 3,
    prep_throughput_per_hour INT NOT NULL DEFAULT 0, -- 0 = ESTIMATE_UNAVAILABLE
    announcement TEXT NOT NULL DEFAULT '',
    public_website_url TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Menu Catalog (Live updates without website redeployment) ----------
CREATE TABLE menu_categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT UNIQUE NOT NULL,
    display_order INT NOT NULL DEFAULT 0,
    active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE menu_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category_id UUID REFERENCES menu_categories(id) ON DELETE SET NULL,
    name TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    price_paise BIGINT NOT NULL CHECK (price_paise > 0),
    prep_minutes INT NOT NULL DEFAULT 10,
    image_storage_path TEXT,
    jain_available BOOLEAN NOT NULL DEFAULT FALSE,
    bestseller BOOLEAN NOT NULL DEFAULT FALSE,
    available BOOLEAN NOT NULL DEFAULT TRUE,
    display_order INT NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE menu_variants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    menu_item_id UUID NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
    label TEXT NOT NULL,
    price_delta_paise BIGINT NOT NULL DEFAULT 0,
    available BOOLEAN NOT NULL DEFAULT TRUE
);

-- ---------- Pickup Slots (NO artificial 100-order cap) ----------
CREATE TABLE pickup_slots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    department TEXT NOT NULL,
    label TEXT NOT NULL,
    window_text TEXT NOT NULL,
    slot_status slot_status_enum NOT NULL DEFAULT 'OPEN',
    lead_time_minutes INT NOT NULL DEFAULT 10,
    is_advance_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order INT NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Guest Customer Snapshots (No Google Login / No Passwords) ----------
CREATE TABLE customers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    customer_type customer_type_enum NOT NULL,
    full_name TEXT NOT NULL,
    mobile_number TEXT,
    email TEXT,
    enrollment_no TEXT,
    student_id_no TEXT,
    course TEXT,
    semester TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Persistent Server-Side Checkout Sessions ----------
CREATE TABLE checkout_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    slot_id UUID NOT NULL REFERENCES pickup_slots(id),
    customer_id UUID REFERENCES customers(id),
    expected_total_paise BIGINT NOT NULL CHECK (expected_total_paise > 0),
    expires_at TIMESTAMPTZ NOT NULL,
    status TEXT NOT NULL DEFAULT 'ACTIVE', -- ACTIVE | COMPLETED | EXPIRED | CANCELLED
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Authoritative Orders & Immutable Price Snapshots ----------
CREATE TABLE orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    token_code TEXT UNIQUE NOT NULL,
    pickup_pin_hash TEXT NOT NULL,
    tracking_token_hash TEXT UNIQUE NOT NULL,
    customer_id UUID NOT NULL REFERENCES customers(id),
    slot_id UUID NOT NULL REFERENCES pickup_slots(id),
    department TEXT NOT NULL,
    order_status order_status_enum NOT NULL DEFAULT 'PAYMENT_PENDING',
    payment_state payment_state_enum NOT NULL DEFAULT 'UNVERIFIED',
    merchant_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
    subtotal_paise BIGINT NOT NULL CHECK (subtotal_paise > 0),
    total_paise BIGINT NOT NULL CHECK (total_paise > 0),
    is_advance_order BOOLEAN NOT NULL DEFAULT TRUE,
    prepared_item_count INT NOT NULL DEFAULT 0,
    collected_at TIMESTAMPTZ,
    collected_by_admin_id UUID REFERENCES admin_users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE order_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    menu_item_id UUID REFERENCES menu_items(id) ON DELETE SET NULL,
    -- Immutable price snapshot at checkout (unaffected by later menu price changes)
    dish_name_snapshot TEXT NOT NULL,
    variant_label_snapshot TEXT NOT NULL DEFAULT 'Regular',
    customizations_snapshot TEXT NOT NULL DEFAULT '',
    unit_price_paise_snapshot BIGINT NOT NULL CHECK (unit_price_paise_snapshot > 0),
    quantity INT NOT NULL CHECK (quantity > 0)
);

-- ---------- 7-Layer Payment Evidence (Screenshots in PRIVATE Storage Bucket) ----------
CREATE TABLE payment_evidence (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    private_storage_path TEXT NOT NULL, -- Never a public URL
    image_sha256 TEXT NOT NULL,
    perceptual_dhash TEXT,
    submitted_utr TEXT,
    extracted_amount_paise BIGINT,
    consistency_score INT CHECK (consistency_score BETWEEN 0 AND 100),
    report_json JSONB NOT NULL DEFAULT '{}'::JSONB,
    evidence_state TEXT NOT NULL DEFAULT 'RECEIVED',
    superseded_by UUID REFERENCES payment_evidence(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_evidence_sha256 ON payment_evidence(image_sha256);
CREATE INDEX idx_evidence_utr ON payment_evidence(submitted_utr);

-- ---------- Independent Layer-7 Merchant Settlement (Mandatory Kitchen Gate) ----------
CREATE TABLE payment_reconciliation (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID UNIQUE NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    merchant_reference_id TEXT UNIQUE NOT NULL,
    verified_amount_paise BIGINT NOT NULL CHECK (verified_amount_paise > 0),
    verification_source TEXT NOT NULL, -- 'MERCHANT_WEBHOOK' | 'MANUAL_BANK_RECONCILIATION'
    verified_by_admin_id UUID REFERENCES admin_users(id),
    verified_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Refunds, Inventory, Expenses & Append-Only Audit Log ----------
CREATE TABLE refunds (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    reason TEXT NOT NULL,
    refund_state TEXT NOT NULL DEFAULT 'REQUESTED',
    refund_reference TEXT,
    updated_by_admin_id UUID REFERENCES admin_users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE inventory_ingredients (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    unit TEXT NOT NULL,
    current_stock NUMERIC(12, 2) NOT NULL DEFAULT 0,
    low_stock_threshold NUMERIC(12, 2) NOT NULL DEFAULT 0,
    supplier TEXT NOT NULL DEFAULT '',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE expenses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category TEXT NOT NULL,
    description TEXT NOT NULL,
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    recorded_by_admin_id UUID REFERENCES admin_users(id),
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_admin_id UUID REFERENCES admin_users(id),
    actor_label TEXT NOT NULL,
    entity_type TEXT NOT NULL, -- 'ORDER' | 'PAYMENT' | 'MENU' | 'SLOT' | 'SETTINGS' | 'PICKUP'
    entity_id TEXT NOT NULL,
    action TEXT NOT NULL,
    summary TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE idempotency_keys (
    key TEXT PRIMARY KEY,
    response_code INT NOT NULL,
    response_body JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Row Level Security (Zero-Trust Baseline) ----------
ALTER TABLE menu_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE menu_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE menu_variants ENABLE ROW LEVEL SECURITY;
ALTER TABLE pickup_slots ENABLE ROW LEVEL SECURITY;
ALTER TABLE orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_reconciliation ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE admin_users ENABLE ROW LEVEL SECURITY;

-- Public read-only access for menu and pickup slots (no login required for browsing)
CREATE POLICY public_read_categories ON menu_categories FOR SELECT USING (active = TRUE);
CREATE POLICY public_read_items ON menu_items FOR SELECT USING (TRUE);
CREATE POLICY public_read_variants ON menu_variants FOR SELECT USING (TRUE);
CREATE POLICY public_read_slots ON pickup_slots FOR SELECT USING (TRUE);

-- All order, payment, evidence, audit, and admin access MUST go through
-- authenticated server-side backend routes using least-privilege service credentials.
-- Never expose SUPABASE_SERVICE_ROLE_KEY in the Vercel frontend or Android APK.

-- ---------- Realtime Publication (Enable live sync to authorized subscribers) ----------
ALTER PUBLICATION supabase_realtime ADD TABLE menu_items, menu_variants, pickup_slots, orders;


-- === erp_schema_extension.sql ===
-- =====================================================================
-- SU Smart Canteen OS — ERP, POS Billing, GST & Double-Entry Accounting
-- PostgreSQL Schema Extension (Apply after backend/schema.sql)
-- Monetary values strictly stored in integer paise (BIGINT).
-- =====================================================================

CREATE TYPE gst_reg_type_enum AS ENUM ('REGULAR', 'COMPOSITION', 'UNREGISTERED');
CREATE TYPE tax_mode_enum AS ENUM ('INCLUSIVE', 'EXCLUSIVE');
CREATE TYPE supply_scope_enum AS ENUM ('INTRA_STATE', 'INTER_STATE');
CREATE TYPE account_type_enum AS ENUM ('ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE');
CREATE TYPE voucher_type_enum AS ENUM ('SALES', 'CREDIT_NOTE', 'PAYMENT', 'RECEIPT', 'JOURNAL', 'CONTRA', 'PURCHASE');

CREATE TABLE gst_config (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    outlet_name TEXT NOT NULL,
    legal_name TEXT NOT NULL,
    gstin TEXT NOT NULL,
    registration_type gst_reg_type_enum NOT NULL DEFAULT 'REGULAR',
    state_code TEXT NOT NULL DEFAULT '24',
    default_rate_pct INT NOT NULL DEFAULT 5 CHECK (default_rate_pct IN (0, 5, 12, 18)),
    composition_rate_pct INT NOT NULL DEFAULT 5 CHECK (composition_rate_pct IN (1, 5)),
    tax_mode tax_mode_enum NOT NULL DEFAULT 'INCLUSIVE',
    default_hsn_sac TEXT NOT NULL DEFAULT '996331',
    invoice_prefix TEXT NOT NULL DEFAULT 'SC/26-27/',
    financial_year TEXT NOT NULL DEFAULT '2026-27',
    ca_approved BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE hsn_sac_master (
    code TEXT PRIMARY KEY,
    description TEXT NOT NULL,
    category TEXT NOT NULL,
    rate_pct INT NOT NULL CHECK (rate_pct IN (0, 5, 12, 18)),
    supply_type TEXT NOT NULL CHECK (supply_type IN ('HSN', 'SAC'))
);

-- ---------- Double-Entry Chart of Accounts & Journal Vouchers ----------
CREATE TABLE gl_accounts (
    code TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    account_type account_type_enum NOT NULL,
    account_group TEXT NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE journal_vouchers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    voucher_no TEXT UNIQUE NOT NULL,
    voucher_type voucher_type_enum NOT NULL,
    voucher_date DATE NOT NULL DEFAULT CURRENT_DATE,
    narration TEXT NOT NULL,
    reference_id TEXT,
    created_by_admin_id UUID REFERENCES admin_users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE journal_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    voucher_id UUID NOT NULL REFERENCES journal_vouchers(id) ON DELETE CASCADE,
    account_code TEXT NOT NULL REFERENCES gl_accounts(code),
    debit_paise BIGINT NOT NULL DEFAULT 0 CHECK (debit_paise >= 0),
    credit_paise BIGINT NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
    note TEXT,
    CHECK ((debit_paise > 0 AND credit_paise = 0) OR (credit_paise > 0 AND debit_paise = 0))
);

-- ---------- Sequential POS & Online Tax Invoices ----------
CREATE TABLE pos_invoices (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    invoice_no TEXT UNIQUE NOT NULL,
    order_id UUID REFERENCES orders(id),
    invoice_date DATE NOT NULL DEFAULT CURRENT_DATE,
    customer_name TEXT NOT NULL,
    customer_type TEXT NOT NULL,
    channel TEXT NOT NULL CHECK (channel IN ('POS_COUNTER', 'ONLINE_ORDER')),
    supply_scope supply_scope_enum NOT NULL DEFAULT 'INTRA_STATE',
    tax_mode tax_mode_enum NOT NULL DEFAULT 'INCLUSIVE',
    registration_type gst_reg_type_enum NOT NULL DEFAULT 'REGULAR',
    discount_paise BIGINT NOT NULL DEFAULT 0 CHECK (discount_paise >= 0),
    taxable_total_paise BIGINT NOT NULL CHECK (taxable_total_paise >= 0),
    cgst_total_paise BIGINT NOT NULL DEFAULT 0,
    sgst_total_paise BIGINT NOT NULL DEFAULT 0,
    igst_total_paise BIGINT NOT NULL DEFAULT 0,
    grand_total_paise BIGINT NOT NULL CHECK (grand_total_paise >= 0),
    payment_mode TEXT NOT NULL CHECK (payment_mode IN ('UPI', 'CASH', 'SPLIT', 'PENDING')),
    upi_paid_paise BIGINT NOT NULL DEFAULT 0,
    cash_paid_paise BIGINT NOT NULL DEFAULT 0,
    utr_ref TEXT,
    reprint_count INT NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'ISSUED' CHECK (status IN ('ISSUED', 'CREDIT_NOTED')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE pos_invoice_lines (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    invoice_id UUID NOT NULL REFERENCES pos_invoices(id) ON DELETE CASCADE,
    menu_item_id UUID REFERENCES menu_items(id) ON DELETE SET NULL,
    dish_name_snapshot TEXT NOT NULL,
    hsn_sac TEXT NOT NULL,
    quantity INT NOT NULL CHECK (quantity > 0),
    unit_price_paise BIGINT NOT NULL CHECK (unit_price_paise >= 0),
    gst_rate_pct INT NOT NULL,
    taxable_paise BIGINT NOT NULL,
    cgst_paise BIGINT NOT NULL DEFAULT 0,
    sgst_paise BIGINT NOT NULL DEFAULT 0,
    igst_paise BIGINT NOT NULL DEFAULT 0,
    line_total_paise BIGINT NOT NULL
);

-- ---------- Suppliers, Purchases, Dish Costing, Wastage & Reconciliation ----------
CREATE TABLE suppliers (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    gstin TEXT NOT NULL DEFAULT 'UNREGISTERED',
    contact TEXT,
    category TEXT NOT NULL,
    balance_payable_paise BIGINT NOT NULL DEFAULT 0
);

CREATE TABLE purchase_bills (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    bill_no TEXT NOT NULL,
    bill_date DATE NOT NULL DEFAULT CURRENT_DATE,
    supplier_id UUID NOT NULL REFERENCES suppliers(id),
    category TEXT NOT NULL,
    taxable_paise BIGINT NOT NULL,
    gst_rate_pct INT NOT NULL,
    cgst_paise BIGINT NOT NULL DEFAULT 0,
    sgst_paise BIGINT NOT NULL DEFAULT 0,
    total_paise BIGINT NOT NULL,
    itc_eligible BOOLEAN NOT NULL DEFAULT FALSE,
    payment_mode TEXT NOT NULL CHECK (payment_mode IN ('CASH', 'BANK', 'CREDIT')),
    description TEXT
);

CREATE TABLE wastage_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    material_id UUID NOT NULL REFERENCES inventory_ingredients(id),
    qty NUMERIC(12, 2) NOT NULL CHECK (qty > 0),
    cost_paise BIGINT NOT NULL CHECK (cost_paise >= 0),
    reason TEXT NOT NULL,
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE bank_settlements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    settlement_date DATE NOT NULL,
    gateway TEXT NOT NULL,
    online_sales_paise BIGINT NOT NULL,
    gateway_fee_paise BIGINT NOT NULL DEFAULT 0,
    expected_settlement_paise BIGINT NOT NULL,
    actual_bank_settlement_paise BIGINT NOT NULL,
    utr_ref TEXT UNIQUE NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('MATCHED', 'SHORTAGE', 'EXCESS', 'PENDING'))
);

CREATE TABLE cashier_closings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    closing_date DATE NOT NULL,
    cashier_name TEXT NOT NULL,
    expected_cash_paise BIGINT NOT NULL,
    counted_cash_paise BIGINT NOT NULL,
    upi_total_paise BIGINT NOT NULL,
    invoice_count INT NOT NULL,
    variance_paise BIGINT NOT NULL,
    closed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Zero-Trust RLS Baseline (Restrict all ERP tables to authorized staff via backend service role)
ALTER TABLE gst_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE hsn_sac_master ENABLE ROW LEVEL SECURITY;
ALTER TABLE gl_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE journal_vouchers ENABLE ROW LEVEL SECURITY;
ALTER TABLE journal_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE pos_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE pos_invoice_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE suppliers ENABLE ROW LEVEL SECURITY;
ALTER TABLE purchase_bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE wastage_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE bank_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE cashier_closings ENABLE ROW LEVEL SECURITY;


-- === 001_production_readiness.sql ===
-- =============================================================================
-- SU Smart Canteen — Production Readiness Migration (001)
-- Apply AFTER:
--   1. backend/schema.sql
--   2. backend/erp_schema_extension.sql
-- Safe to re-run (idempotent DDL using IF NOT EXISTS / DO blocks).
-- =============================================================================

-- ---------- 1. Stable Natural Keys for Idempotent Catalog & Slot Sync ----------
ALTER TABLE menu_items
    ADD COLUMN IF NOT EXISTS sku TEXT;

ALTER TABLE menu_variants
    ADD COLUMN IF NOT EXISTS variant_key TEXT;

ALTER TABLE pickup_slots
    ADD COLUMN IF NOT EXISTS slot_code TEXT;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'menu_items_sku_key'
    ) THEN
        ALTER TABLE menu_items ADD CONSTRAINT menu_items_sku_key UNIQUE (sku);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'menu_variants_variant_key_key'
    ) THEN
        ALTER TABLE menu_variants ADD CONSTRAINT menu_variants_variant_key_key UNIQUE (variant_key);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'pickup_slots_slot_code_key'
    ) THEN
        ALTER TABLE pickup_slots ADD CONSTRAINT pickup_slots_slot_code_key UNIQUE (slot_code);
    END IF;
END $$;

-- ---------- 2. Optional Verified Student Profiles (Guest Ordering Still Default) ----------
CREATE TABLE IF NOT EXISTS students (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    enrollment_no TEXT UNIQUE NOT NULL,
    full_name TEXT NOT NULL,
    department TEXT NOT NULL DEFAULT 'All Departments',
    course TEXT,
    semester TEXT,
    mobile_number TEXT,
    email TEXT,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- 3. Recipe / Ingredient Costing Links ----------
CREATE TABLE IF NOT EXISTS menu_item_ingredients (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    menu_item_id UUID NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
    ingredient_id UUID NOT NULL REFERENCES inventory_ingredients(id) ON DELETE RESTRICT,
    qty_per_unit NUMERIC(12, 4) NOT NULL CHECK (qty_per_unit > 0),
    UNIQUE (menu_item_id, ingredient_id)
);

-- ---------- 4. Normalized Payments Ledger ----------
CREATE TABLE IF NOT EXISTS payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    payment_mode TEXT NOT NULL CHECK (payment_mode IN ('UPI', 'CASH', 'SPLIT')),
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    utr_ref TEXT,
    payment_state payment_state_enum NOT NULL DEFAULT 'UNVERIFIED',
    merchant_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
    verified_by_admin_id UUID REFERENCES admin_users(id),
    verified_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- 5. GST Return Working Papers ----------
CREATE TABLE IF NOT EXISTS gst_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    return_type TEXT NOT NULL CHECK (return_type IN ('GSTR1', 'GSTR3B', 'CMP08')),
    period_label TEXT NOT NULL, -- e.g. '2026-12'
    taxable_value_paise BIGINT NOT NULL DEFAULT 0,
    cgst_paise BIGINT NOT NULL DEFAULT 0,
    sgst_paise BIGINT NOT NULL DEFAULT 0,
    igst_paise BIGINT NOT NULL DEFAULT 0,
    itc_claimed_paise BIGINT NOT NULL DEFAULT 0,
    net_payable_paise BIGINT NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'CA_REVIEW', 'FILED')),
    generated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (return_type, period_label)
);

-- ---------- 6. Public-Safe Read View (Excludes UPI Secrets & Internal Notes) ----------
CREATE OR REPLACE VIEW public_canteen_status AS
SELECT
    canteen_name,
    canteen_open,
    real_payments_enabled,
    opening_hours,
    slot_duration_minutes,
    morning_advance_ordering_enabled,
    announcement,
    updated_at
FROM canteen_settings
WHERE id = 1;

-- ---------- 7. Indexes for Peak Break-Time Traffic ----------
CREATE INDEX IF NOT EXISTS idx_menu_items_category ON menu_items(category_id);
CREATE INDEX IF NOT EXISTS idx_menu_items_available ON menu_items(available);
CREATE INDEX IF NOT EXISTS idx_orders_slot_status ON orders(slot_id, order_status);
CREATE INDEX IF NOT EXISTS idx_orders_created_at ON orders(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_order_items_order_id ON order_items(order_id);
CREATE INDEX IF NOT EXISTS idx_payments_order_id ON payments(order_id);
CREATE INDEX IF NOT EXISTS idx_payments_utr ON payments(utr_ref);
CREATE INDEX IF NOT EXISTS idx_audit_logs_created_at ON audit_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_pos_invoices_date ON pos_invoices(invoice_date);
CREATE INDEX IF NOT EXISTS idx_journal_vouchers_date ON journal_vouchers(voucher_date);

-- ---------- 8. Enforce RLS on EVERY Table (Zero-Trust Complete Coverage) ----------
ALTER TABLE canteen_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE checkout_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory_ingredients ENABLE ROW LEVEL SECURITY;
ALTER TABLE expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE idempotency_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE students ENABLE ROW LEVEL SECURITY;
ALTER TABLE menu_item_ingredients ENABLE ROW LEVEL SECURITY;
ALTER TABLE payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE gst_records ENABLE ROW LEVEL SECURITY;

-- Note:
-- Public anon key can ONLY SELECT active categories, menu items, variants, and pickup slots
-- (policies already created in backend/schema.sql).
-- ALL writes and ALL sensitive reads (orders, customers, students, payments, evidence,
-- ERP invoices, journals, GST records, audit logs, admin_users) are strictly blocked for
-- anon/public clients and must pass through authenticated server-side API routes using
-- SUPABASE_SERVICE_ROLE_KEY or Supabase Auth role-checked policies.

-- Optional staff read access for authenticated Supabase Auth users with JWT claim app_role
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'orders' AND policyname = 'staff_read_orders'
    ) THEN
        CREATE POLICY staff_read_orders ON orders
            FOR SELECT TO authenticated
            USING ((auth.jwt() -> 'app_metadata' ->> 'role') IN ('OWNER', 'MANAGER', 'KITCHEN_STAFF', 'PICKUP_STAFF'));
    END IF;
END $$;

-- ---------- 9. Safe Realtime Publication Registration ----------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'menu_items'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE menu_items;
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'menu_variants'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE menu_variants;
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'pickup_slots'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE pickup_slots;
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'orders'
        ) THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE orders;
        END IF;
    END IF;
END $$;


-- === 002_rbac_upi_slots_ledger.sql ===
-- =============================================================================
-- SU Smart Canteen — Updated System Architecture Migration (002)
-- Apply AFTER: schema.sql, erp_schema_extension.sql, migrations/001_production_readiness.sql
-- Adds:
--   1. Eight individual staff roles (RBAC) + shift & activity tracking
--   2. Configurable smart break slot caps, auto-closure & holiday controls
--   3. UPI-only payment_ledger (duplicate prevention, refunds, settlements)
--   4. Private reopenable order tracking key support (zero customer login)
-- =============================================================================

-- ---------- 1. Expand Staff Roles to All 8 Required Roles ----------
ALTER TYPE staff_role_enum ADD VALUE IF NOT EXISTS 'INSTITUTION_ADMIN';
ALTER TYPE staff_role_enum ADD VALUE IF NOT EXISTS 'CANTEEN_OWNER';
ALTER TYPE staff_role_enum ADD VALUE IF NOT EXISTS 'HEAD_CHEF';
ALTER TYPE staff_role_enum ADD VALUE IF NOT EXISTS 'CASHIER';
ALTER TYPE staff_role_enum ADD VALUE IF NOT EXISTS 'ACCOUNTANT';
ALTER TYPE staff_role_enum ADD VALUE IF NOT EXISTS 'COLLECTION_STAFF';

ALTER TABLE admin_users
    ADD COLUMN IF NOT EXISTS full_name TEXT NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS email TEXT,
    ADD COLUMN IF NOT EXISTS phone TEXT,
    ADD COLUMN IF NOT EXISTS shift_label TEXT NOT NULL DEFAULT 'General Shift',
    ADD COLUMN IF NOT EXISTS last_login_at TIMESTAMPTZ;

-- ---------- 2. Configurable Smart Break Slots & Capacity Controls ----------
ALTER TABLE pickup_slots
    ADD COLUMN IF NOT EXISTS max_orders_per_slot INT, -- NULL or 0 = unlimited; > 0 = enforced cap
    ADD COLUMN IF NOT EXISTS current_booked_count INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS auto_close_when_full BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN IF NOT EXISTS kitchen_capacity_hint INT NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS holiday_note TEXT;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'pickup_slots_cap_non_negative'
    ) THEN
        ALTER TABLE pickup_slots
            ADD CONSTRAINT pickup_slots_cap_non_negative
            CHECK (max_orders_per_slot IS NULL OR max_orders_per_slot >= 0);
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'pickup_slots_booked_non_negative'
    ) THEN
        ALTER TABLE pickup_slots
            ADD CONSTRAINT pickup_slots_booked_non_negative
            CHECK (current_booked_count >= 0);
    END IF;
END $$;

CREATE OR REPLACE VIEW public_slot_availability AS
SELECT
    id,
    slot_code,
    department,
    label,
    window_text,
    slot_status,
    sort_order,
    is_advance_enabled,
    max_orders_per_slot,
    current_booked_count,
    CASE
        WHEN max_orders_per_slot IS NULL OR max_orders_per_slot = 0 THEN NULL
        ELSE GREATEST(max_orders_per_slot - current_booked_count, 0)
    END AS remaining_slots,
    CASE
        WHEN slot_status <> 'OPEN' THEN TRUE
        WHEN max_orders_per_slot IS NOT NULL AND max_orders_per_slot > 0 AND current_booked_count >= max_orders_per_slot THEN TRUE
        ELSE FALSE
    END AS is_fully_booked
FROM pickup_slots
ORDER BY sort_order ASC;

-- ---------- 3. UPI-Only Payment Ledger (Webhook Verified, Duplicate Proof) ----------
CREATE TABLE IF NOT EXISTS payment_ledger (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    gateway_name TEXT NOT NULL DEFAULT 'UPI_GATEWAY',
    gateway_txn_id TEXT UNIQUE,
    utr_ref TEXT UNIQUE,
    payment_method TEXT NOT NULL DEFAULT 'UPI' CHECK (payment_method = 'UPI'),
    entry_type TEXT NOT NULL CHECK (entry_type IN ('PAYMENT', 'SETTLEMENT', 'REFUND', 'REVERSAL')),
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    status TEXT NOT NULL CHECK (status IN ('INITIATED', 'VERIFIED', 'FAILED', 'REFUNDED', 'DISPUTED')),
    verified_via_webhook BOOLEAN NOT NULL DEFAULT FALSE,
    settlement_date DATE,
    webhook_payload JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_payment_ledger_order ON payment_ledger(order_id);
CREATE INDEX IF NOT EXISTS idx_payment_ledger_status ON payment_ledger(status);
CREATE INDEX IF NOT EXISTS idx_payment_ledger_date ON payment_ledger(created_at DESC);

-- ---------- 4. Staff Activity & Shift Logs ----------
CREATE TABLE IF NOT EXISTS staff_activity_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    staff_user_id UUID REFERENCES admin_users(id) ON DELETE SET NULL,
    username TEXT NOT NULL,
    role_code TEXT NOT NULL,
    activity_type TEXT NOT NULL, -- 'LOGIN' | 'LOGOUT' | 'SHIFT_START' | 'SHIFT_END' | 'ORDER_ACTION' | 'PAYMENT_ACTION' | 'SLOT_ACTION'
    summary TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_staff_activity_created ON staff_activity_logs(created_at DESC);

-- ---------- 5. Enforce Complete RLS on New Tables ----------
ALTER TABLE payment_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE staff_activity_logs ENABLE ROW LEVEL SECURITY;

-- Public anon key may never read or write payment_ledger or staff_activity_logs.
-- All updates occur strictly through authenticated server-side API routes / webhooks.


-- === 003_security_isolation_conflicts.sql ===
-- =============================================================================
-- SU Smart Canteen — Multi-Tenant Isolation, Complete Audit Schema &
-- Atomic Concurrency Protections (Migration 003)
-- Apply AFTER:
--   1. backend/schema.sql
--   2. backend/erp_schema_extension.sql
--   3. backend/migrations/001_production_readiness.sql
--   4. backend/migrations/002_rbac_upi_slots_ledger.sql
-- Safe to re-run (idempotent DDL).
-- =============================================================================

-- ---------- 1. Multi-Tenant Institution & Canteen Isolation ----------
CREATE TABLE IF NOT EXISTS institutions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT UNIQUE NOT NULL,
    name TEXT NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS canteens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID NOT NULL REFERENCES institutions(id) ON DELETE RESTRICT,
    code TEXT UNIQUE NOT NULL,
    name TEXT NOT NULL,
    opening_hours TEXT NOT NULL DEFAULT '08:00 AM – 05:00 PM',
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- 2. Normalized RBAC Tables ----------
CREATE TABLE IF NOT EXISTS roles (
    code TEXT PRIMARY KEY,
    display_name TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS permissions (
    code TEXT PRIMARY KEY,
    description TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS staff_profiles (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID REFERENCES institutions(id),
    canteen_id UUID REFERENCES canteens(id),
    auth_user_id UUID UNIQUE, -- Links to Supabase Auth auth.users(id)
    username TEXT UNIQUE NOT NULL,
    full_name TEXT NOT NULL,
    shift_label TEXT NOT NULL DEFAULT 'General Shift',
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS staff_role_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    staff_id UUID NOT NULL REFERENCES staff_profiles(id) ON DELETE CASCADE,
    role_code TEXT NOT NULL REFERENCES roles(code) ON DELETE RESTRICT,
    institution_id UUID REFERENCES institutions(id),
    canteen_id UUID REFERENCES canteens(id),
    assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (staff_id, role_code)
);

-- ---------- 3. Recipes, Ingredients, Allergens, Food Assets & Inventory Movements ----------
CREATE TABLE IF NOT EXISTS ingredients (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    canteen_id UUID REFERENCES canteens(id),
    name TEXT NOT NULL,
    unit TEXT NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS recipes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    menu_item_id UUID NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
    version INT NOT NULL DEFAULT 1,
    verified BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS recipe_ingredients (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    recipe_id UUID NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
    ingredient_id UUID NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
    qty_per_unit NUMERIC(12, 4) NOT NULL CHECK (qty_per_unit > 0),
    UNIQUE (recipe_id, ingredient_id)
);

CREATE TABLE IF NOT EXISTS allergens (
    code TEXT PRIMARY KEY,
    label TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS food_assets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    menu_item_id UUID NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
    asset_type TEXT NOT NULL CHECK (asset_type IN ('THUMBNAIL', 'HERO', 'ANIMATION_CONFIG', 'GLB_MODEL')),
    storage_path TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'DRAFT' CHECK (status IN ('DRAFT', 'APPROVED')),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS inventory_movements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    ingredient_id UUID NOT NULL REFERENCES inventory_ingredients(id) ON DELETE RESTRICT,
    order_id UUID REFERENCES orders(id),
    movement_type TEXT NOT NULL CHECK (movement_type IN ('PURCHASE', 'RESERVE', 'CONSUME', 'RELEASE', 'WASTAGE', 'ADJUST')),
    qty_delta NUMERIC(12, 4) NOT NULL,
    reason TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- 4. Scheduling, Reservations, Sessions & Status History ----------
CREATE TABLE IF NOT EXISTS break_schedules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    institution_id UUID REFERENCES institutions(id),
    canteen_id UUID REFERENCES canteens(id),
    name TEXT NOT NULL,
    start_time TIME NOT NULL,
    end_time TIME NOT NULL,
    is_holiday BOOLEAN NOT NULL DEFAULT FALSE,
    active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS slot_reservations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    slot_id UUID NOT NULL REFERENCES pickup_slots(id) ON DELETE CASCADE,
    guest_session_id TEXT NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    status TEXT NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'CONSUMED', 'EXPIRED', 'RELEASED')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS guest_sessions (
    id TEXT PRIMARY KEY,
    canteen_id UUID REFERENCES canteens(id),
    expires_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS order_status_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    from_status TEXT,
    to_status TEXT NOT NULL,
    actor_label TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- 5. Payment Attempts, Verified Events, Collection Tokens & Monitoring ----------
CREATE TABLE IF NOT EXISTS payment_attempts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    idempotency_key TEXT UNIQUE NOT NULL,
    amount_paise BIGINT NOT NULL CHECK (amount_paise > 0),
    payment_method TEXT NOT NULL DEFAULT 'UPI' CHECK (payment_method = 'UPI'),
    status TEXT NOT NULL DEFAULT 'INITIATED' CHECK (status IN ('INITIATED', 'PENDING', 'VERIFIED', 'FAILED', 'EXPIRED')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS payment_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    gateway_event_id TEXT UNIQUE NOT NULL,
    order_id UUID REFERENCES orders(id),
    event_type TEXT NOT NULL,
    signature_verified BOOLEAN NOT NULL DEFAULT FALSE,
    payload JSONB NOT NULL DEFAULT '{}'::JSONB,
    received_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS collection_tokens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id UUID UNIQUE NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    token_code TEXT UNIQUE NOT NULL,
    used_at TIMESTAMPTZ,
    collected_by_staff_id UUID REFERENCES admin_users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS invoice_counters (
    scope_key TEXT PRIMARY KEY,
    last_number BIGINT NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS error_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    error_code TEXT NOT NULL,
    service TEXT NOT NULL,
    summary TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    canteen_id UUID REFERENCES canteens(id),
    recipient_role TEXT,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    read BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- 6. Optimistic Concurrency & Tenant Columns on Core Tables ----------
ALTER TABLE menu_categories ADD COLUMN IF NOT EXISTS institution_id UUID REFERENCES institutions(id);
ALTER TABLE menu_items ADD COLUMN IF NOT EXISTS institution_id UUID REFERENCES institutions(id);
ALTER TABLE pickup_slots ADD COLUMN IF NOT EXISTS institution_id UUID REFERENCES institutions(id);
ALTER TABLE orders ADD COLUMN IF NOT EXISTS institution_id UUID REFERENCES institutions(id);
ALTER TABLE orders ADD COLUMN IF NOT EXISTS canteen_id UUID REFERENCES canteens(id);
ALTER TABLE orders ADD COLUMN IF NOT EXISTS version INT NOT NULL DEFAULT 1;
ALTER TABLE pos_invoices ADD COLUMN IF NOT EXISTS institution_id UUID REFERENCES institutions(id);
ALTER TABLE refunds ADD COLUMN IF NOT EXISTS idempotency_key TEXT UNIQUE;

-- ---------- 7. Append-Only Protection Trigger on audit_logs ----------
CREATE OR REPLACE FUNCTION prevent_audit_log_mutation()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'audit_logs is append-only; % is prohibited.', TG_OP;
END;
$$ LANGUAGE plpgsql;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_trigger WHERE tgname = 'trg_audit_logs_immutable'
    ) THEN
        CREATE TRIGGER trg_audit_logs_immutable
            BEFORE UPDATE OR DELETE ON audit_logs
            FOR EACH ROW EXECUTE FUNCTION prevent_audit_log_mutation();
    END IF;
END $$;

-- ---------- 8. Atomic Concurrency Functions (Row-Locked) ----------
CREATE OR REPLACE FUNCTION reserve_pickup_slot_atomic(
    p_slot_id UUID,
    p_guest_session_id TEXT,
    p_ttl_seconds INT DEFAULT 300
) RETURNS BOOLEAN AS $$
DECLARE
    v_slot pickup_slots%ROWTYPE;
BEGIN
    SELECT * INTO v_slot FROM pickup_slots WHERE id = p_slot_id FOR UPDATE;
    IF NOT FOUND OR v_slot.slot_status <> 'OPEN' THEN
        RETURN FALSE;
    END IF;
    IF v_slot.max_orders_per_slot IS NOT NULL AND v_slot.max_orders_per_slot > 0 THEN
        IF v_slot.current_booked_count >= v_slot.max_orders_per_slot THEN
            RETURN FALSE;
        END IF;
    END IF;
    UPDATE pickup_slots
    SET current_booked_count = current_booked_count + 1,
        slot_status = CASE
            WHEN auto_close_when_full AND max_orders_per_slot IS NOT NULL AND max_orders_per_slot > 0 AND current_booked_count + 1 >= max_orders_per_slot
                THEN 'CLOSED'::slot_status_enum
            ELSE slot_status
        END,
        updated_at = NOW()
    WHERE id = p_slot_id;

    INSERT INTO slot_reservations (slot_id, guest_session_id, expires_at, status)
    VALUES (p_slot_id, p_guest_session_id, NOW() + make_interval(secs => p_ttl_seconds), 'ACTIVE');

    RETURN TRUE;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION consume_collection_token_once(
    p_token_code TEXT,
    p_staff_id UUID
) RETURNS TEXT AS $$
DECLARE
    v_tok collection_tokens%ROWTYPE;
BEGIN
    SELECT * INTO v_tok FROM collection_tokens WHERE token_code = p_token_code FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'NOT_FOUND';
    END IF;
    IF v_tok.used_at IS NOT NULL THEN
        RETURN 'TOKEN_ALREADY_USED';
    END IF;
    UPDATE collection_tokens
    SET used_at = NOW(), collected_by_staff_id = p_staff_id
    WHERE id = v_tok.id;

    UPDATE orders
    SET order_status = 'COLLECTED',
        collected_at = NOW(),
        collected_by_admin_id = p_staff_id,
        version = version + 1,
        updated_at = NOW()
    WHERE id = v_tok.order_id;

    RETURN 'COLLECTED';
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION next_invoice_number(
    p_scope_key TEXT,
    p_prefix TEXT
) RETURNS TEXT AS $$
DECLARE
    v_num BIGINT;
BEGIN
    INSERT INTO invoice_counters (scope_key, last_number)
    VALUES (p_scope_key, 1)
    ON CONFLICT (scope_key)
    DO UPDATE SET last_number = invoice_counters.last_number + 1
    RETURNING last_number INTO v_num;

    RETURN p_prefix || LPAD(v_num::TEXT, 5, '0');
END;
$$ LANGUAGE plpgsql;

-- ---------- 9. Enforce Zero-Trust RLS on ALL New Tables ----------
ALTER TABLE institutions ENABLE ROW LEVEL SECURITY;
ALTER TABLE canteens ENABLE ROW LEVEL SECURITY;
ALTER TABLE roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE staff_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE staff_role_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE ingredients ENABLE ROW LEVEL SECURITY;
ALTER TABLE recipes ENABLE ROW LEVEL SECURITY;
ALTER TABLE recipe_ingredients ENABLE ROW LEVEL SECURITY;
ALTER TABLE allergens ENABLE ROW LEVEL SECURITY;
ALTER TABLE food_assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE break_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE slot_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE guest_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE collection_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE invoice_counters ENABLE ROW LEVEL SECURITY;
ALTER TABLE error_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE notifications ENABLE ROW LEVEL SECURITY;

-- Seed all 8 standard roles idempotently
INSERT INTO roles (code, display_name, description) VALUES
    ('INSTITUTION_ADMIN', 'Institution Admin', 'Institution management, audits and reports'),
    ('CANTEEN_OWNER', 'Canteen Owner', 'Complete canteen management'),
    ('MANAGER', 'Manager', 'Staff, menu, inventory and operations'),
    ('HEAD_CHEF', 'Head Chef', 'Kitchen management and preparation'),
    ('KITCHEN_STAFF', 'Kitchen Staff', 'Assigned food preparation'),
    ('CASHIER', 'Cashier', 'Payment verification and billing'),
    ('ACCOUNTANT', 'Accountant', 'GST, expenses and financial reports'),
    ('COLLECTION_STAFF', 'Collection Staff', 'Token verification and food handover')
ON CONFLICT (code) DO UPDATE SET
    display_name = EXCLUDED.display_name,
    description = EXCLUDED.description;


-- === seed_84_menu.sql ===
-- =============================================================================
-- SU Smart Canteen — Idempotent Master Seed SQL (Generated)
-- Run AFTER: schema.sql, erp_schema_extension.sql, migrations/001_production_readiness.sql
-- Safe to re-run: preserves existing records and avoids duplicates.
-- =============================================================================

BEGIN;

-- 1. Canteen Settings (Unlimited pre-orders enabled; real payments OFF)
INSERT INTO canteen_settings (
  id, canteen_name, upi_vpa, canteen_open, real_payments_enabled, opening_hours,
  slot_duration_minutes, morning_advance_ordering_enabled, announcement
) VALUES (
  1, 'Smart Canteen — Sweet Heaven Cakes & Cafe', 'CONFIGURE_UPI_VPA', TRUE, FALSE,
  '08:00 AM – 05:00 PM', 15, TRUE, ''
) ON CONFLICT (id) DO NOTHING;

-- 2. Menu Categories (14)
INSERT INTO menu_categories (name, display_order, active) VALUES ('Vadapav & Dabeli', 1, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Chaat', 2, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Chinese', 3, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Burgers', 4, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Breakfast & Snacks', 5, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Pulav', 6, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Paratha', 7, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Beverages', 8, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Maska Bun', 9, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Maggi', 10, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Puff', 11, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('French Fries', 12, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Momos', 13, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;
INSERT INTO menu_categories (name, display_order, active) VALUES ('Sandwiches', 14, TRUE) ON CONFLICT (name) DO UPDATE SET display_order = EXCLUDED.display_order, active = TRUE;

-- 3. Master Menu Items (77 confirmed dishes)
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('vd_01', (SELECT id FROM menu_categories WHERE name = 'Vadapav & Dabeli'), 'Vadapav', 'Spiced golden batata vada served hot in soft pav with garlic & mint chutneys.', 3500, 4, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 1) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_01__oil', (SELECT id FROM menu_items WHERE sku = 'vd_01'), 'Oil', 0, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_01__butter', (SELECT id FROM menu_items WHERE sku = 'vd_01'), 'Butter', 500, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_01__cheese', (SELECT id FROM menu_items WHERE sku = 'vd_01'), 'Cheese', 2000, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_01__mayo', (SELECT id FROM menu_items WHERE sku = 'vd_01'), 'Mayo', 2000, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('vd_02', (SELECT id FROM menu_categories WHERE name = 'Vadapav & Dabeli'), 'Dabeli', 'Sweet-spicy Kutchi potato mash with roasted peanuts, pomegranate & crunchy sev.', 3500, 4, '/assets/food/snacks.jpg', TRUE, TRUE, TRUE, 2) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_02__oil', (SELECT id FROM menu_items WHERE sku = 'vd_02'), 'Oil', 0, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_02__butter', (SELECT id FROM menu_items WHERE sku = 'vd_02'), 'Butter', 500, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_02__cheese', (SELECT id FROM menu_items WHERE sku = 'vd_02'), 'Cheese', 2000, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('vd_03', (SELECT id FROM menu_categories WHERE name = 'Vadapav & Dabeli'), 'Samosa Pav', 'Crispy Punjabi samosa tucked into toasted pav with tangy green chutney.', 4000, 4, '/assets/food/snacks.jpg', FALSE, FALSE, TRUE, 3) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_03__oil', (SELECT id FROM menu_items WHERE sku = 'vd_03'), 'Oil', 0, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_03__butter', (SELECT id FROM menu_items WHERE sku = 'vd_03'), 'Butter', 500, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_variants (variant_key, menu_item_id, label, price_delta_paise, available) VALUES ('vd_03__cheese', (SELECT id FROM menu_items WHERE sku = 'vd_03'), 'Cheese', 2000, TRUE) ON CONFLICT (variant_key) DO UPDATE SET label = EXCLUDED.label, price_delta_paise = EXCLUDED.price_delta_paise;
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_01', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Bombay Bhel', 'Crisp puffed rice tossed with sev, raw mango, peanuts & classic chutneys.', 6000, 4, '/assets/food/snacks.jpg', TRUE, TRUE, TRUE, 4) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_02', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Papdi Chaat', 'Crunchy flat puris layered with spiced potato, sweet curd & tangy chutneys.', 6000, 4, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 5) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_03', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Dahi Puri', '6 crisp puris crowned with chilled sweetened curd, sev & pomegranate.', 6000, 4, '/assets/food/snacks.jpg', TRUE, TRUE, TRUE, 6) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_04', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Sev Puri', 'Flat puris topped with seasoned potato, chutneys & generous nylon sev.', 6000, 4, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 7) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_05', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Chutney Puri', 'Crispy bite-size puris drizzled with signature green garlic & tamarind chutneys.', 6000, 3, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 8) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_06', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Basket Chaat', 'Edible crisp potato basket overflowing with sprouts, curd, chutneys & sev.', 6000, 5, '/assets/food/snacks.jpg', TRUE, TRUE, TRUE, 9) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_07', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Cheese Basket Chaat', 'Loaded edible basket chaat finished with grated cheese & spicy sev.', 9000, 6, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 10) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_08', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Cheese Bombay Bhel', 'Signature Bombay bhel upgraded with freshly grated melted cheese.', 9000, 5, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 11) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_09', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Cheese Papdi Chaat', 'Crisp papdi chaat topped generously with sweet curd & grated cheese.', 9000, 5, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 12) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_10', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Samosa Chaat', 'Crushed golden samosa smothered in chole, curd, chutneys & crunchy sev.', 5000, 4, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 13) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ch_11', (SELECT id FROM menu_categories WHERE name = 'Chaat'), 'Kachori Chaat', 'Flaky crushed kachori layered with tangy tamarind chutney, curd & masala.', 5000, 4, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 14) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_01', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Manchurian Dry', 'Crispy veg balls tossed in smoky ginger-garlic soy glaze & spring onions.', 10000, 9, '/assets/food/meals.jpg', FALSE, TRUE, TRUE, 15) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_02', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Manchurian Gravy', 'Golden veg manchurian simmered in rich aromatic Indo-Chinese gravy.', 11000, 10, '/assets/food/meals.jpg', FALSE, FALSE, TRUE, 16) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_03', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Fried Rice', 'Wok-tossed basmati rice with crunchy cabbage, carrot, capsicum & soy.', 9000, 9, '/assets/food/meals.jpg', FALSE, TRUE, TRUE, 17) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_04', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Veg Hakka Noodles', 'Classic street-style wok-tossed noodles with crisp julienne vegetables.', 9000, 9, '/assets/food/meals.jpg', FALSE, TRUE, TRUE, 18) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_05', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Pasta', 'Comforting campus pasta tossed in savory herb tomato-cream sauce.', 9000, 10, '/assets/food/meals.jpg', TRUE, FALSE, TRUE, 19) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_06', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Manchurian Fried Rice', 'Power combo plate of wok fried rice tossed with crispy manchurian.', 13000, 11, '/assets/food/meals.jpg', FALSE, TRUE, TRUE, 20) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_07', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Manchurian Noodles', 'Hakka noodles tossed together with savory manchurian bites & garlic soy.', 13000, 11, '/assets/food/meals.jpg', FALSE, FALSE, TRUE, 21) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('cn_08', (SELECT id FROM menu_categories WHERE name = 'Chinese'), 'Paneer Chilli Dry', 'Soft cottage cheese cubes stir-fried with peppers, soy & green chilies.', 15000, 11, '/assets/food/meals.jpg', FALSE, TRUE, TRUE, 22) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bg_01', (SELECT id FROM menu_categories WHERE name = 'Burgers'), 'Aloo Tikki Burger', 'Crisp spiced potato tikki with creamy mayo inside a toasted sesame bun.', 8000, 7, '/assets/food/burger.jpg', FALSE, TRUE, TRUE, 23) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bg_02', (SELECT id FROM menu_categories WHERE name = 'Burgers'), 'Veg Aloo Tikki Burger', 'Aloo tikki stacked with fresh tomato, cucumber, lettuce & signature sauce.', 9000, 7, '/assets/food/burger.jpg', FALSE, FALSE, TRUE, 24) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bg_03', (SELECT id FROM menu_categories WHERE name = 'Burgers'), 'Cheese Aloo Tikki Burger', 'Crispy potato patty topped with a warm melted cheese slice & mayo.', 11000, 8, '/assets/food/burger.jpg', FALSE, TRUE, TRUE, 25) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bg_04', (SELECT id FROM menu_categories WHERE name = 'Burgers'), 'Cheese Veg Aloo Tikki Burger', 'Fully loaded burger with veggie crunch, herb aloo patty & double cheese.', 13000, 8, '/assets/food/burger.jpg', FALSE, FALSE, TRUE, 26) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bs_01', (SELECT id FROM menu_categories WHERE name = 'Breakfast & Snacks'), 'Samosa', 'Hot flaky golden triangle stuffed with spiced peas & potato (per piece).', 3000, 3, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 27) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bs_02', (SELECT id FROM menu_categories WHERE name = 'Breakfast & Snacks'), 'Kachori', 'Crisp stuffed lentil kachori served warm with tangy chutney (per piece).', 3000, 3, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 28) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bs_03', (SELECT id FROM menu_categories WHERE name = 'Breakfast & Snacks'), 'Poha', 'Light flattened rice breakfast with peanuts, curry leaves & lime (plate).', 3000, 4, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 29) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pl_01', (SELECT id FROM menu_categories WHERE name = 'Pulav'), 'Veg Pulav', 'Fragrant spiced basmati rice cooked with garden vegetables & butter.', 9000, 8, '/assets/food/meals.jpg', TRUE, TRUE, TRUE, 30) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pl_02', (SELECT id FROM menu_categories WHERE name = 'Pulav'), 'Veg Paneer Pulav', 'Aromatic vegetable pulav generously studded with golden paneer cubes.', 12000, 9, '/assets/food/meals.jpg', TRUE, FALSE, TRUE, 31) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pr_01', (SELECT id FROM menu_categories WHERE name = 'Paratha'), 'Aloo Paratha', 'Whole-wheat flatbread stuffed with spiced mashed potato, curd & pickle.', 9000, 10, '/assets/food/meals.jpg', FALSE, TRUE, TRUE, 32) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pr_02', (SELECT id FROM menu_categories WHERE name = 'Paratha'), 'Cheese Paratha', 'Flaky golden paratha generously stuffed with gooey melted cheese.', 11000, 10, '/assets/food/meals.jpg', TRUE, FALSE, TRUE, 33) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pr_03', (SELECT id FROM menu_categories WHERE name = 'Paratha'), 'Paneer Paratha', 'Soft griddled paratha filled with herb-seasoned crumbled paneer.', 11000, 10, '/assets/food/meals.jpg', TRUE, TRUE, TRUE, 34) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pr_04', (SELECT id FROM menu_categories WHERE name = 'Paratha'), 'Cheese Aloo Paratha', 'Best-of-both spiced potato and melted cheese stuffed paratha.', 13000, 11, '/assets/food/meals.jpg', FALSE, FALSE, TRUE, 35) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pr_05', (SELECT id FROM menu_categories WHERE name = 'Paratha'), 'Cheese Paneer Paratha', 'Indulgent grilled paratha packed with seasoned paneer & rich cheese.', 15000, 11, '/assets/food/meals.jpg', TRUE, TRUE, TRUE, 36) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bv_01', (SELECT id FROM menu_categories WHERE name = 'Beverages'), 'Tea', 'Hot campus masala chai brewed fresh with ginger, cardamom & milk.', 1000, 2, '/assets/food/beverages.jpg', TRUE, TRUE, TRUE, 37) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('bv_02', (SELECT id FROM menu_categories WHERE name = 'Beverages'), 'Coffee', 'Rich frothy hot campus coffee blended creamy and aromatic.', 2000, 3, '/assets/food/beverages.jpg', TRUE, TRUE, TRUE, 38) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mb_01', (SELECT id FROM menu_categories WHERE name = 'Maska Bun'), 'Butter Maska Bun', 'Soft warm bakery bun sliced and slathered with whipped salted butter.', 3500, 3, '/assets/food/beverages.jpg', TRUE, TRUE, TRUE, 39) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mb_02', (SELECT id FROM menu_categories WHERE name = 'Maska Bun'), 'Jam Maska Bun', 'Classic buttered maska bun layered with sweet mixed-fruit jam.', 4000, 3, '/assets/food/beverages.jpg', TRUE, FALSE, TRUE, 40) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mb_03', (SELECT id FROM menu_categories WHERE name = 'Maska Bun'), 'Chocolate Maska Bun', 'Warm buttered bun generously filled with rich melted chocolate spread.', 5000, 3, '/assets/food/beverages.jpg', TRUE, TRUE, TRUE, 41) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mg_01', (SELECT id FROM menu_categories WHERE name = 'Maggi'), 'Plain Maggi', 'Piping hot classic masala noodles cooked fresh to break-time perfection.', 5000, 6, '/assets/food/meals.jpg', TRUE, TRUE, TRUE, 42) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mg_02', (SELECT id FROM menu_categories WHERE name = 'Maggi'), 'Butter Maggi', 'Signature Maggi finished with a melting dollop of rich golden butter.', 6000, 6, '/assets/food/meals.jpg', TRUE, FALSE, TRUE, 43) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mg_03', (SELECT id FROM menu_categories WHERE name = 'Maggi'), 'Veg Maggi', 'Comforting Maggi tossed with sweet corn, capsicum, carrot & peas.', 6000, 7, '/assets/food/meals.jpg', TRUE, FALSE, TRUE, 44) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mg_04', (SELECT id FROM menu_categories WHERE name = 'Maggi'), 'Double Masala Maggi', 'Extra punchy Maggi simmered with double signature spice seasoning.', 6000, 6, '/assets/food/meals.jpg', TRUE, TRUE, TRUE, 45) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mg_05', (SELECT id FROM menu_categories WHERE name = 'Maggi'), 'Cheese Maggi', 'Hot creamy Maggi noodles blanketed with generous grated cheese.', 7000, 7, '/assets/food/meals.jpg', TRUE, FALSE, TRUE, 46) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mg_06', (SELECT id FROM menu_categories WHERE name = 'Maggi'), 'Veg Cheese Maggi', 'Loaded veggie Maggi topped off with rich melted cheddar cheese.', 9000, 8, '/assets/food/meals.jpg', TRUE, TRUE, TRUE, 47) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pf_01', (SELECT id FROM menu_categories WHERE name = 'Puff'), 'Regular Puff', 'Freshly baked crisp flaky pastry filled with spiced potato masala.', 2500, 2, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 48) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pf_02', (SELECT id FROM menu_categories WHERE name = 'Puff'), 'Butter Puff', 'Warm masala puff finished with rich melted butter inside and out.', 3000, 3, '/assets/food/snacks.jpg', FALSE, FALSE, TRUE, 49) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pf_03', (SELECT id FROM menu_categories WHERE name = 'Puff'), 'Masala Sev Puff', 'Flaky puff split open with tangy chutney, spicy masala & crunchy sev.', 3500, 3, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 50) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pf_04', (SELECT id FROM menu_categories WHERE name = 'Puff'), 'Cheese Puff', 'Crisp baked puff generously stuffed with melted cheese & herbs.', 5000, 4, '/assets/food/snacks.jpg', FALSE, FALSE, TRUE, 51) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pf_05', (SELECT id FROM menu_categories WHERE name = 'Puff'), 'Mayo Puff', 'Warm spicy puff layered with creamy eggless garlic mayonnaise.', 5500, 4, '/assets/food/snacks.jpg', FALSE, FALSE, TRUE, 52) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('pf_06', (SELECT id FROM menu_categories WHERE name = 'Puff'), 'Cheese Mayo Puff', 'Ultimate loaded puff combining creamy mayo and melted cheese.', 7000, 4, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 53) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ff_01', (SELECT id FROM menu_categories WHERE name = 'French Fries'), 'French Fries', 'Crispy golden potato batons lightly tossed in flaky sea salt.', 9000, 6, '/assets/food/snacks.jpg', TRUE, TRUE, TRUE, 54) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ff_02', (SELECT id FROM menu_categories WHERE name = 'French Fries'), 'Peri Peri French Fries', 'Fresh golden fries dusted heavily with zesty fiery peri-peri spice.', 10000, 6, '/assets/food/snacks.jpg', TRUE, TRUE, TRUE, 55) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ff_03', (SELECT id FROM menu_categories WHERE name = 'French Fries'), 'Cheese French Fries', 'Warm crispy fries drizzled generously with silky melted cheese sauce.', 12000, 7, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 56) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('ff_04', (SELECT id FROM menu_categories WHERE name = 'French Fries'), 'Cheese Peri Peri Fries', 'Fiery peri-peri seasoned fries loaded with rich warm cheese sauce.', 13000, 7, '/assets/food/snacks.jpg', TRUE, FALSE, TRUE, 57) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mm_01', (SELECT id FROM menu_categories WHERE name = 'Momos'), 'Fried Momos', 'Crisp golden vegetable dumplings served with fiery red garlic dip.', 9000, 8, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 58) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('mm_02', (SELECT id FROM menu_categories WHERE name = 'Momos'), 'Fried Peri Peri Momos', 'Crispy fried veg momos tossed hot in smoky peri-peri seasoning.', 10000, 8, '/assets/food/snacks.jpg', FALSE, TRUE, TRUE, 59) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_01', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Bread Butter', 'Soft fresh white bread generously layered with creamy salted butter.', 3500, 3, '/assets/food/hero.jpg', TRUE, FALSE, TRUE, 60) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_02', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Jam Sandwich', 'Sweet mixed-fruit jam and butter nestled between soft bread slices.', 3500, 3, '/assets/food/hero.jpg', TRUE, FALSE, TRUE, 61) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_03', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Chutney Sandwich', 'Zesty campus green mint-coriander chutney smeared over buttered bread.', 4000, 3, '/assets/food/hero.jpg', TRUE, FALSE, TRUE, 62) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_04', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Sing Sev Sandwich', 'Crunchy spiced peanuts & fine sev layered with mint chutney.', 4000, 4, '/assets/food/hero.jpg', TRUE, FALSE, TRUE, 63) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_05', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Butter Toast', 'Crisp golden toasted bread finished with generous melted butter.', 4000, 4, '/assets/food/hero.jpg', TRUE, FALSE, TRUE, 64) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_06', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Jam Toast', 'Warm crunchy buttered toast glazed with sweet mixed-fruit jam.', 4000, 4, '/assets/food/hero.jpg', TRUE, FALSE, TRUE, 65) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_07', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Chocolate Sandwich', 'Warm grilled sandwich bursting with rich melted chocolate spread.', 5000, 5, '/assets/food/hero.jpg', TRUE, TRUE, TRUE, 66) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_08', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Aloo Matar Grill Sandwich', 'Golden grilled sandwich stuffed with spiced potato & green peas.', 6000, 7, '/assets/food/hero.jpg', FALSE, TRUE, TRUE, 67) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_09', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Veg Sandwich', 'Classic fresh cucumber, tomato, potato & capsicum with green chutney.', 6000, 6, '/assets/food/hero.jpg', FALSE, FALSE, TRUE, 68) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_10', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Aloo Matar Veg Sandwich', 'Crispy layered grill combining aloo matar masala with crisp veggies.', 7000, 8, '/assets/food/hero.jpg', FALSE, FALSE, TRUE, 69) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_11', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Cheese Grill Sandwich', 'Crisp butter-grilled bread oozing melted cheese & sandwich masala.', 8000, 7, '/assets/food/hero.jpg', TRUE, TRUE, TRUE, 70) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_12', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Club Grill Sandwich', 'Triple-decker crisp club sandwich packed with spiced veggies & chutneys.', 10000, 9, '/assets/food/hero.jpg', FALSE, FALSE, TRUE, 71) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_13', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Cheese Aloo Matar Sandwich', 'Grilled aloo matar sandwich loaded with warm melted cheese.', 9000, 8, '/assets/food/hero.jpg', FALSE, FALSE, TRUE, 72) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_14', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Cheese Veg Sandwich', 'Fresh layered vegetable sandwich upgraded with rich grated cheese.', 10000, 8, '/assets/food/hero.jpg', FALSE, FALSE, TRUE, 73) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_15', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Cheese Chilli Toast Sandwich', 'Spicy green chili, capsicum & bubbling melted cheese pressed golden.', 11000, 8, '/assets/food/hero.jpg', TRUE, TRUE, TRUE, 74) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_16', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), '3-in-1 Grill Sandwich', 'Triple-layer signature filling with chutney, masala aloo & veggies.', 13000, 10, '/assets/food/hero.jpg', FALSE, FALSE, TRUE, 75) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_17', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Cheese Club Grill Sandwich', 'Loaded triple-decker club grill stacked with melted cheese layers.', 13000, 10, '/assets/food/hero.jpg', FALSE, TRUE, TRUE, 76) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();
INSERT INTO menu_items (sku, category_id, name, description, price_paise, prep_minutes, image_storage_path, jain_available, bestseller, available, display_order) VALUES ('sw_18', (SELECT id FROM menu_categories WHERE name = 'Sandwiches'), 'Cheese 3-in-1 Sandwich', 'Our grandest triple-layered grill sandwich packed with extra cheese.', 16000, 11, '/assets/food/hero.jpg', FALSE, TRUE, TRUE, 77) ON CONFLICT (sku) DO UPDATE SET category_id = EXCLUDED.category_id, name = EXCLUDED.name, description = EXCLUDED.description, price_paise = EXCLUDED.price_paise, prep_minutes = EXCLUDED.prep_minutes, jain_available = EXCLUDED.jain_available, bestseller = EXCLUDED.bestseller, display_order = EXCLUDED.display_order, updated_at = NOW();

-- 4. Pickup Slots (7 default campus break slots)
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_0830', 'All Departments', 'Morning Opener', '08:30 AM – 09:00 AM', 'OPEN', 1, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_0930', 'All Departments', 'First Break', '09:30 AM – 10:00 AM', 'OPEN', 2, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_1030', 'Computer Engineering', 'Morning Break', '10:30 AM – 10:45 AM', 'OPEN', 3, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_1100', 'All Departments', '11:00 Break', '11:00 AM – 11:30 AM', 'OPEN', 4, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_1130', 'All Departments', 'Mid-Morning Break', '11:30 AM – 12:00 PM', 'OPEN', 5, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_1245', 'All Departments', 'Lunch Break', '12:45 PM – 01:30 PM', 'OPEN', 6, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;
INSERT INTO pickup_slots (slot_code, department, label, window_text, slot_status, sort_order, is_advance_enabled) VALUES ('slot_1515', 'All Departments', 'Afternoon Break', '03:15 PM – 03:45 PM', 'OPEN', 7, TRUE) ON CONFLICT (slot_code) DO UPDATE SET department = EXCLUDED.department, label = EXCLUDED.label, window_text = EXCLUDED.window_text, sort_order = EXCLUDED.sort_order;

-- 5. GST Configuration (Placeholder evaluation GSTIN; replace before filing)
INSERT INTO gst_config (outlet_name, legal_name, gstin, registration_type, state_code, default_rate_pct, composition_rate_pct, tax_mode, default_hsn_sac, invoice_prefix, financial_year, ca_approved) SELECT 'Smart Canteen', 'Swaminarayan University Canteen (Evaluation)', '24AAAAA0000A1Z5', 'REGULAR', '24', 5, 5, 'INCLUSIVE', '996331', 'SC/26-27/', '2026-27', FALSE WHERE NOT EXISTS (SELECT 1 FROM gst_config);

-- 6. HSN / SAC Master (6)
INSERT INTO hsn_sac_master (code, description, category, rate_pct, supply_type) VALUES ('996331', 'Canteen / Restaurant food & beverage service', 'Food Service', 5, 'SAC') ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description, category = EXCLUDED.category, rate_pct = EXCLUDED.rate_pct;
INSERT INTO hsn_sac_master (code, description, category, rate_pct, supply_type) VALUES ('210690', 'Prepared snacks, chaat & savouries', 'Snacks', 5, 'HSN') ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description, category = EXCLUDED.category, rate_pct = EXCLUDED.rate_pct;
INSERT INTO hsn_sac_master (code, description, category, rate_pct, supply_type) VALUES ('190230', 'Cooked noodles & Maggi preparations', 'Noodles', 5, 'HSN') ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description, category = EXCLUDED.category, rate_pct = EXCLUDED.rate_pct;
INSERT INTO hsn_sac_master (code, description, category, rate_pct, supply_type) VALUES ('090230', 'Brewed tea & masala chai service', 'Beverages', 5, 'HSN') ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description, category = EXCLUDED.category, rate_pct = EXCLUDED.rate_pct;
INSERT INTO hsn_sac_master (code, description, category, rate_pct, supply_type) VALUES ('210111', 'Hot brewed coffee & beverages', 'Beverages', 5, 'HSN') ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description, category = EXCLUDED.category, rate_pct = EXCLUDED.rate_pct;
INSERT INTO hsn_sac_master (code, description, category, rate_pct, supply_type) VALUES ('190590', 'Baked puffs, pav & bakery items', 'Bakery', 5, 'HSN') ON CONFLICT (code) DO UPDATE SET description = EXCLUDED.description, category = EXCLUDED.category, rate_pct = EXCLUDED.rate_pct;

-- 7. GL Chart of Accounts (19)
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('1010', 'Cash in Hand', 'ASSET', 'Current Assets', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('1020', 'Bank / Paytm Settlement A/c', 'ASSET', 'Current Assets', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('1110', 'Input CGST Receivable', 'ASSET', 'Duties & Taxes', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('1120', 'Input SGST Receivable', 'ASSET', 'Duties & Taxes', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('1130', 'Raw Material Inventory', 'ASSET', 'Current Assets', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('1200', 'Kitchen Equipment', 'ASSET', 'Fixed Assets', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('2010', 'Output CGST Payable', 'LIABILITY', 'Duties & Taxes', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('2020', 'Output SGST Payable', 'LIABILITY', 'Duties & Taxes', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('2030', 'Output IGST Payable', 'LIABILITY', 'Duties & Taxes', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('2100', 'Supplier Payables', 'LIABILITY', 'Current Liabilities', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('3010', 'Owner Capital', 'EQUITY', 'Capital Account', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('4010', 'Food & Beverage Sales', 'INCOME', 'Direct Income', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('4020', 'Sales Returns / Credit Notes', 'INCOME', 'Direct Income', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('5010', 'Raw Material Purchases', 'EXPENSE', 'Direct Expenses', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('5020', 'Gas & Utilities', 'EXPENSE', 'Indirect Expenses', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('5030', 'Packaging & Disposables', 'EXPENSE', 'Direct Expenses', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('5040', 'Staff Wages & Operations', 'EXPENSE', 'Indirect Expenses', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('5050', 'Food Wastage & Spoilage', 'EXPENSE', 'Indirect Expenses', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;
INSERT INTO gl_accounts (code, name, account_type, account_group, active) VALUES ('5060', 'Payment Gateway Charges', 'EXPENSE', 'Indirect Expenses', TRUE) ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name, account_type = EXCLUDED.account_type, account_group = EXCLUDED.account_group;

COMMIT;

