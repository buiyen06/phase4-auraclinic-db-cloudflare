-- ============================================================================
-- AuraClinic Phase 4A — Complete PostgreSQL / Supabase Schema Migration
-- File: supabase/migrations/001_auraclinic_schema.sql
-- Dependency Order:
--   1. Extensions & Private Schema
--   2. Types (ENUMs) & Sequences
--   3. Tables (10 normalized tables)
--   4. Constraints (CHECK, UNIQUE, Composite FK, GiST Exclusion)
--   5. Functions (Helpers, Normalization, Triggers, Business RPCs)
--   6. Triggers
--   7. Indexes (FK, Composite, Partial & Covering Indexes)
--   8. RLS Policies
--   9. Reporting RPC Functions (3 KPI Reports in Asia/Ho_Chi_Minh)
--  10. Grants & Revokes
-- ============================================================================

-- ============================================================================
-- 1. EXTENSIONS & PRIVATE SCHEMA
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA extensions;

-- Ensure migration session resolves btree_gist operators during Exclusion DDL
SET search_path TO public, extensions;

-- Non-exposed schema for internal RLS security helpers (not exposed via Data API)
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC;

-- ============================================================================
-- 2. TYPES (ENUMS) & SEQUENCES
-- ============================================================================

CREATE TYPE public.appointment_status AS ENUM (
    'booked',
    'deposit_paid',
    'completed',
    'cancelled'
);

CREATE TYPE public.payment_transaction_type AS ENUM (
    'deposit',
    'final_payment',
    'refund'
);

CREATE TYPE public.staff_role AS ENUM (
    'hq_admin',
    'branch_manager'
);

CREATE SEQUENCE IF NOT EXISTS public.booking_code_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;

-- ============================================================================
-- 3. TABLES
-- ============================================================================

-- 3.1. Clinic branches (3 branches: District 1 HCMC, Cau Giay Hanoi, Hai Chau Da Nang)
CREATE TABLE public.branches (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code        TEXT NOT NULL UNIQUE,
    name        TEXT NOT NULL,
    address     TEXT NOT NULL,
    phone       VARCHAR(15),
    timezone    TEXT NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
    open_time   TIME NOT NULL DEFAULT '08:00:00',
    close_time  TIME NOT NULL DEFAULT '21:00:00',
    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.2. Practitioners (~15 therapists/doctors fixed to a single branch)
CREATE TABLE public.practitioners (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    branch_id       BIGINT NOT NULL REFERENCES public.branches(id) ON DELETE RESTRICT,
    full_name       TEXT NOT NULL,
    specialty       TEXT NOT NULL,
    work_start_time TIME NOT NULL DEFAULT '08:30:00',
    work_end_time   TIME NOT NULL DEFAULT '20:30:00',
    working_days    SMALLINT[] NOT NULL DEFAULT '{1,2,3,4,5,6,7}',
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (id, branch_id)
);

-- 3.3. Chain-wide customers uniquely identified by normalized 10-digit VN phone
-- Stored as TEXT so BEFORE trigger normalizes +84/spaces before CHECK validates exact 10-digit format
CREATE TABLE public.customers (
    id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    phone_normalized TEXT NOT NULL UNIQUE,
    full_name        TEXT NOT NULL,
    email            TEXT,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.4. Service catalog (~18 services with Soft Delete support)
CREATE TABLE public.services (
    id                       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code                     TEXT NOT NULL UNIQUE,
    name                     TEXT NOT NULL,
    description              TEXT,
    current_price            BIGINT NOT NULL,
    current_duration_minutes INTEGER NOT NULL,
    is_active                BOOLEAN NOT NULL DEFAULT TRUE,
    discontinued_at          TIMESTAMPTZ,
    deleted_at               TIMESTAMPTZ,
    created_at               TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at               TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.5. Service catalog price & duration change audit history
CREATE TABLE public.service_price_history (
    id                   BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id           BIGINT NOT NULL REFERENCES public.services(id) ON DELETE RESTRICT,
    old_price            BIGINT,
    new_price            BIGINT NOT NULL,
    old_duration_minutes INTEGER,
    new_duration_minutes INTEGER NOT NULL,
    reason               TEXT,
    changed_by           UUID REFERENCES auth.users(id) ON DELETE RESTRICT,
    changed_at           TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.6. Internal staff profiles bound 1-to-1 with Supabase Auth users
CREATE TABLE public.staff_profiles (
    id         UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    full_name  TEXT NOT NULL,
    email      TEXT NOT NULL UNIQUE,
    role       public.staff_role NOT NULL,
    branch_id  BIGINT REFERENCES public.branches(id) ON DELETE RESTRICT,
    is_active  BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.7. Appointments (core booking record with time range and snapshot totals)
CREATE TABLE public.appointments (
    id                     BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_code           TEXT NOT NULL UNIQUE,
    branch_id              BIGINT NOT NULL REFERENCES public.branches(id) ON DELETE RESTRICT,
    practitioner_id        BIGINT NOT NULL,
    customer_id            BIGINT NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
    start_time             TIMESTAMPTZ NOT NULL,
    end_time               TIMESTAMPTZ NOT NULL,
    total_duration_minutes INTEGER NOT NULL,
    total_amount           BIGINT NOT NULL,
    status                 public.appointment_status NOT NULL DEFAULT 'booked',
    notes                  TEXT,
    cancelled_reason       TEXT,
    cancelled_at           TIMESTAMPTZ,
    completed_at           TIMESTAMPTZ,
    created_by             UUID REFERENCES auth.users(id) ON DELETE RESTRICT,
    created_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at             TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (id, branch_id)
);

-- 3.8. Appointment line items (N-N bridge between appointments & services + immutable snapshots)
CREATE TABLE public.appointment_items (
    id                        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    appointment_id            BIGINT NOT NULL REFERENCES public.appointments(id) ON DELETE RESTRICT,
    service_id                BIGINT NOT NULL REFERENCES public.services(id) ON DELETE RESTRICT,
    sequence_order            INTEGER NOT NULL,
    service_name_snapshot     TEXT NOT NULL,
    unit_price_snapshot       BIGINT NOT NULL,
    duration_minutes_snapshot INTEGER NOT NULL,
    created_at                TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (appointment_id, sequence_order)
);

-- 3.9. Append-only financial ledger
CREATE TABLE public.payment_transactions (
    id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    appointment_id   BIGINT NOT NULL,
    branch_id        BIGINT NOT NULL,
    transaction_type public.payment_transaction_type NOT NULL,
    amount           BIGINT NOT NULL,
    payment_method   TEXT NOT NULL DEFAULT 'cash',
    transacted_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    reference_code   TEXT,
    notes            TEXT,
    recorded_by      UUID REFERENCES auth.users(id) ON DELETE RESTRICT,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 3.10. Append-only appointment status transition log
CREATE TABLE public.status_history (
    id             BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    appointment_id BIGINT NOT NULL,
    branch_id      BIGINT NOT NULL,
    old_status     public.appointment_status,
    new_status     public.appointment_status NOT NULL,
    reason         TEXT,
    changed_by     UUID REFERENCES auth.users(id) ON DELETE RESTRICT,
    changed_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 4. CONSTRAINTS (CHECK, COMPOSITE FK, GIST EXCLUSION)
-- ============================================================================

-- branches
ALTER TABLE public.branches
    ADD CONSTRAINT chk_branches_hours
        CHECK (close_time > open_time),
    ADD CONSTRAINT chk_branches_timezone_nonempty
        CHECK (btrim(timezone) <> '');

-- practitioners
ALTER TABLE public.practitioners
    ADD CONSTRAINT chk_practitioners_hours
        CHECK (work_end_time > work_start_time),
    ADD CONSTRAINT chk_practitioners_working_days
        CHECK (
            cardinality(working_days) > 0
            AND working_days <@ ARRAY[1,2,3,4,5,6,7]::SMALLINT[]
        );

-- customers
ALTER TABLE public.customers
    ADD CONSTRAINT chk_customers_phone_format
        CHECK (phone_normalized ~ '^0[35789][0-9]{8}$'),
    ADD CONSTRAINT chk_customers_name_nonempty
        CHECK (btrim(full_name) <> '');

-- services
ALTER TABLE public.services
    ADD CONSTRAINT chk_services_price_positive
        CHECK (current_price > 0),
    ADD CONSTRAINT chk_services_duration_valid
        CHECK (current_duration_minutes > 0 AND current_duration_minutes <= 480),
    ADD CONSTRAINT chk_services_soft_delete_sync
        CHECK (
            (is_active = TRUE  AND discontinued_at IS NULL AND deleted_at IS NULL)
            OR
            (is_active = FALSE AND (discontinued_at IS NOT NULL OR deleted_at IS NOT NULL))
        );

-- service_price_history
ALTER TABLE public.service_price_history
    ADD CONSTRAINT chk_sph_new_price_positive
        CHECK (new_price > 0),
    ADD CONSTRAINT chk_sph_new_duration_valid
        CHECK (new_duration_minutes > 0 AND new_duration_minutes <= 480),
    ADD CONSTRAINT chk_sph_old_price_positive
        CHECK (old_price IS NULL OR old_price > 0),
    ADD CONSTRAINT chk_sph_old_duration_valid
        CHECK (old_duration_minutes IS NULL OR (old_duration_minutes > 0 AND old_duration_minutes <= 480));

-- staff_profiles
ALTER TABLE public.staff_profiles
    ADD CONSTRAINT chk_staff_role_branch
        CHECK (
            (role = 'hq_admin'       AND branch_id IS NULL)
            OR
            (role = 'branch_manager' AND branch_id IS NOT NULL)
        );

-- appointments
ALTER TABLE public.appointments
    ADD CONSTRAINT fk_appointments_practitioner_branch
        FOREIGN KEY (practitioner_id, branch_id)
        REFERENCES public.practitioners(id, branch_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    ADD CONSTRAINT chk_appointments_time_valid
        CHECK (end_time > start_time),
    ADD CONSTRAINT chk_appointments_duration_positive
        CHECK (total_duration_minutes > 0),
    ADD CONSTRAINT chk_appointments_duration_match
        CHECK (EXTRACT(EPOCH FROM (end_time - start_time)) = total_duration_minutes * 60),
    ADD CONSTRAINT chk_appointments_total_amount_nonneg
        CHECK (total_amount >= 0),
    ADD CONSTRAINT chk_appointments_cancelled_meta
        CHECK (
            (status = 'cancelled'  AND cancelled_at IS NOT NULL)
            OR
            (status <> 'cancelled' AND cancelled_at IS NULL)
        ),
    ADD CONSTRAINT chk_appointments_completed_meta
        CHECK (
            (status = 'completed'  AND completed_at IS NOT NULL)
            OR
            (status <> 'completed' AND completed_at IS NULL)
        ),
    ADD CONSTRAINT excl_appointments_no_overlap
        EXCLUDE USING gist (
            practitioner_id WITH =,
            tstzrange(start_time, end_time, '[)') WITH &&
        )
        WHERE (status <> 'cancelled');

-- appointment_items
ALTER TABLE public.appointment_items
    ADD CONSTRAINT chk_items_seq_positive
        CHECK (sequence_order > 0),
    ADD CONSTRAINT chk_items_name_nonempty
        CHECK (btrim(service_name_snapshot) <> ''),
    ADD CONSTRAINT chk_items_price_positive
        CHECK (unit_price_snapshot > 0),
    ADD CONSTRAINT chk_items_duration_valid
        CHECK (duration_minutes_snapshot > 0 AND duration_minutes_snapshot <= 480);

-- payment_transactions
ALTER TABLE public.payment_transactions
    ADD CONSTRAINT fk_pt_appointment_branch
        FOREIGN KEY (appointment_id, branch_id)
        REFERENCES public.appointments(id, branch_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    ADD CONSTRAINT chk_pt_amount_positive
        CHECK (amount > 0),
    ADD CONSTRAINT chk_pt_method_valid
        CHECK (payment_method IN ('cash', 'bank_transfer', 'card', 'ewallet'));

-- status_history
ALTER TABLE public.status_history
    ADD CONSTRAINT fk_sh_appointment_branch
        FOREIGN KEY (appointment_id, branch_id)
        REFERENCES public.appointments(id, branch_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT;

-- ============================================================================
-- 5. FUNCTIONS (SECURITY HELPERS, VALIDATION, TRIGGERS, BUSINESS RPCS)
-- ============================================================================

-- 5.1. Private RLS security helpers (placed in non-exposed private schema)
CREATE OR REPLACE FUNCTION private.current_staff_role()
RETURNS public.staff_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT sp.role
    FROM public.staff_profiles sp
    WHERE sp.id = (SELECT auth.uid())
      AND sp.is_active = TRUE;
$$;

CREATE OR REPLACE FUNCTION private.current_staff_branch_id()
RETURNS BIGINT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT sp.branch_id
    FROM public.staff_profiles sp
    WHERE sp.id = (SELECT auth.uid())
      AND sp.is_active = TRUE;
$$;

CREATE OR REPLACE FUNCTION private.is_hq_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.staff_profiles sp
        WHERE sp.id = (SELECT auth.uid())
          AND sp.is_active = TRUE
          AND sp.role = 'hq_admin'
    );
$$;

-- 5.2. Generic updated_at maintenance
CREATE OR REPLACE FUNCTION public.trg_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    NEW.updated_at := pg_catalog.now();
    RETURN NEW;
END;
$$;

-- 5.3. Vietnamese 10-digit phone normalization
CREATE OR REPLACE FUNCTION public.normalize_vn_phone(p_raw TEXT)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
STRICT
SET search_path = ''
AS $$
DECLARE
    v_clean TEXT;
BEGIN
    v_clean := pg_catalog.regexp_replace(pg_catalog.btrim(p_raw), '[\s\.\-\(\)]+', '', 'g');

    IF pg_catalog.left(v_clean, 3) = '+84' THEN
        v_clean := '0' || pg_catalog.substr(v_clean, 4);
    ELSIF pg_catalog.left(v_clean, 2) = '84' AND pg_catalog.length(v_clean) = 11 THEN
        v_clean := '0' || pg_catalog.substr(v_clean, 3);
    END IF;

    IF v_clean !~ '^0[35789][0-9]{8}$' THEN
        RAISE EXCEPTION 'Invalid Vietnamese phone number: %', p_raw
            USING ERRCODE = '22023',
                  HINT = 'Expected 10-digit Vietnamese mobile phone starting with 03/05/07/08/09 or +84.';
    END IF;

    RETURN v_clean;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_customers_normalize_phone()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    NEW.phone_normalized := public.normalize_vn_phone(NEW.phone_normalized);
    NEW.full_name := pg_catalog.btrim(NEW.full_name);
    IF NEW.email IS NOT NULL THEN
        NEW.email := NULLIF(pg_catalog.btrim(NEW.email), '');
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_protect_customer_phone_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF (SELECT auth.uid()) IS NOT NULL AND NOT (SELECT private.is_hq_admin()) THEN
        IF NEW.phone_normalized IS DISTINCT FROM OLD.phone_normalized THEN
            RAISE EXCEPTION 'Forbidden: only hq_admin may change customer phone_normalized'
                USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

-- 5.4. Soft delete synchronization & price audit for services
CREATE OR REPLACE FUNCTION public.trg_services_soft_delete_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.is_active = FALSE THEN
            NEW.discontinued_at := COALESCE(NEW.discontinued_at, pg_catalog.now());
        ELSIF NEW.discontinued_at IS NOT NULL OR NEW.deleted_at IS NOT NULL THEN
            NEW.is_active := FALSE;
        END IF;
    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.is_active = FALSE AND OLD.is_active = TRUE THEN
            NEW.discontinued_at := COALESCE(NEW.discontinued_at, pg_catalog.now());
        ELSIF NEW.is_active = TRUE AND OLD.is_active = FALSE THEN
            NEW.discontinued_at := NULL;
            NEW.deleted_at := NULL;
        ELSIF (NEW.discontinued_at IS NOT NULL OR NEW.deleted_at IS NOT NULL) AND NEW.is_active = TRUE THEN
            NEW.is_active := FALSE;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_services_audit_price()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.service_price_history (
            service_id, old_price, new_price,
            old_duration_minutes, new_duration_minutes,
            reason, changed_by, changed_at
        ) VALUES (
            NEW.id, NULL, NEW.current_price,
            NULL, NEW.current_duration_minutes,
            'Initial service price', (SELECT auth.uid()), NEW.created_at
        );
    ELSIF NEW.current_price IS DISTINCT FROM OLD.current_price
       OR NEW.current_duration_minutes IS DISTINCT FROM OLD.current_duration_minutes THEN
        INSERT INTO public.service_price_history (
            service_id, old_price, new_price,
            old_duration_minutes, new_duration_minutes,
            reason, changed_by, changed_at
        ) VALUES (
            NEW.id, OLD.current_price, NEW.current_price,
            OLD.current_duration_minutes, NEW.current_duration_minutes,
            'Catalog update', (SELECT auth.uid()), pg_catalog.now()
        );
    END IF;
    RETURN NEW;
END;
$$;

-- 5.5. Protect immutable tables (payment_transactions, status_history, service_price_history, appointment_items)
CREATE OR REPLACE FUNCTION public.trg_prevent_ledger_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    RAISE EXCEPTION 'Table %.% is immutable (append-only ledger): % operation is prohibited',
        TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP
        USING ERRCODE = '42501';
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_validate_appointment_item_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_appt_status public.appointment_status;
    v_service     RECORD;
BEGIN
    SELECT a.status INTO v_appt_status
    FROM public.appointments a
    WHERE a.id = NEW.appointment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Appointment % does not exist', NEW.appointment_id
            USING ERRCODE = '23503';
    END IF;

    IF v_appt_status IN ('completed', 'cancelled') THEN
        RAISE EXCEPTION 'Cannot add appointment_items to appointment in % status', v_appt_status
            USING ERRCODE = '42501';
    END IF;

    -- When invoked from authenticated API rather than internal RPC/seed, enforce authoritative catalog snapshot
    IF (SELECT auth.uid()) IS NOT NULL AND pg_catalog.pg_trigger_depth() = 1 THEN
        SELECT s.name, s.current_price, s.current_duration_minutes, s.is_active, s.deleted_at
        INTO v_service
        FROM public.services s
        WHERE s.id = NEW.service_id;

        IF NOT FOUND OR v_service.is_active = FALSE OR v_service.deleted_at IS NOT NULL THEN
            RAISE EXCEPTION 'Service % is inactive or does not exist', NEW.service_id
                USING ERRCODE = '22023';
        END IF;

        NEW.service_name_snapshot     := v_service.name;
        NEW.unit_price_snapshot       := v_service.current_price;
        NEW.duration_minutes_snapshot := v_service.current_duration_minutes;
        NEW.created_at                := pg_catalog.now();
    END IF;

    RETURN NEW;
END;
$$;

-- 5.6. Prevent non-hq_admin staff from escalating role or switching branch_id
CREATE OR REPLACE FUNCTION public.trg_protect_staff_profile_escalation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF (SELECT auth.uid()) IS NOT NULL AND NOT (SELECT private.is_hq_admin()) THEN
        IF NEW.id        IS DISTINCT FROM OLD.id
        OR NEW.role      IS DISTINCT FROM OLD.role
        OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
        OR NEW.is_active IS DISTINCT FROM OLD.is_active THEN
            RAISE EXCEPTION 'Forbidden: staff cannot modify role, branch_id, or activation status'
                USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

-- 5.7. Validate payment ledger inserts with row-level lock (prevents concurrent over-refund/over-pay)
CREATE OR REPLACE FUNCTION public.trg_validate_payment_transaction()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_appt       RECORD;
    v_collected  BIGINT;
    v_refunded   BIGINT;
    v_net_paid   BIGINT;
BEGIN
    -- Clamp actor & timestamp when called via authenticated JWT (prevents backdating/spoofing)
    IF (SELECT auth.uid()) IS NOT NULL THEN
        NEW.recorded_by   := (SELECT auth.uid());
        NEW.transacted_at := pg_catalog.now();
        NEW.created_at    := pg_catalog.now();
    END IF;

    -- Serialize concurrent ledger operations per appointment
    SELECT a.id, a.branch_id, a.total_amount, a.status
    INTO v_appt
    FROM public.appointments a
    WHERE a.id = NEW.appointment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Appointment % does not exist', NEW.appointment_id
            USING ERRCODE = '23503';
    END IF;

    IF NEW.branch_id <> v_appt.branch_id THEN
        RAISE EXCEPTION 'Transaction branch_id (%) does not match appointment branch_id (%)',
            NEW.branch_id, v_appt.branch_id
            USING ERRCODE = '22023';
    END IF;

    SELECT
        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0),
        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)
    INTO v_collected, v_refunded
    FROM public.payment_transactions pt
    WHERE pt.appointment_id = NEW.appointment_id;

    v_net_paid := v_collected - v_refunded;

    IF NEW.transaction_type IN ('deposit', 'final_payment') THEN
        IF v_appt.status IN ('cancelled', 'completed') THEN
            RAISE EXCEPTION 'Cannot record % for appointment in % status',
                NEW.transaction_type, v_appt.status
                USING ERRCODE = '22023';
        END IF;

        IF v_net_paid + NEW.amount > v_appt.total_amount THEN
            RAISE EXCEPTION 'Total net paid (% + % = %) cannot exceed appointment total_amount (%)',
                v_net_paid, NEW.amount, v_net_paid + NEW.amount, v_appt.total_amount
                USING ERRCODE = '22023';
        END IF;

        IF NEW.transaction_type = 'deposit' AND v_appt.status <> 'booked' THEN
            RAISE EXCEPTION 'Deposit transaction requires appointment status booked (current: %)',
                v_appt.status
                USING ERRCODE = '22023';
        END IF;
    ELSIF NEW.transaction_type = 'refund' THEN
        IF v_appt.status = 'completed' THEN
            RAISE EXCEPTION 'Cannot refund an already completed appointment through standard ledger flow'
                USING ERRCODE = '22023';
        END IF;

        IF NEW.amount > v_net_paid THEN
            RAISE EXCEPTION 'Refund amount (%) exceeds net paid amount (%)',
                NEW.amount, v_net_paid
                USING ERRCODE = '22023';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

-- 5.8. Appointment State Machine enforcement + automatic status_history logging
CREATE OR REPLACE FUNCTION public.trg_appointments_state_machine()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_seq            BIGINT;
    v_seq_str        TEXT;
    v_collected      BIGINT;
    v_refunded       BIGINT;
    v_net_paid       BIGINT;
    v_has_deposit    BOOLEAN;
    v_items_count    BIGINT;
    v_items_amount   BIGINT;
    v_items_duration INTEGER;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'booked' THEN
            RAISE EXCEPTION 'New appointments must start with status booked (got %)', NEW.status
                USING ERRCODE = '22023';
        END IF;

        IF (SELECT auth.uid()) IS NOT NULL THEN
            NEW.created_by := (SELECT auth.uid());
            NEW.created_at := pg_catalog.now();
        END IF;

        IF NEW.booking_code IS NULL OR pg_catalog.btrim(NEW.booking_code) = '' THEN
            v_seq := pg_catalog.nextval('public.booking_code_seq');
            v_seq_str := CASE
                WHEN v_seq < 1000000 THEN pg_catalog.lpad(v_seq::TEXT, 6, '0')
                ELSE v_seq::TEXT
            END;
            NEW.booking_code :=
                'AC-' || pg_catalog.to_char(NEW.created_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'YYYYMMDD')
                || '-' || v_seq_str;
        END IF;

        RETURN NEW;
    END IF;

    -- Prevent mutating structural/identity/audit fields for non-hq_admin staff
    IF (SELECT auth.uid()) IS NOT NULL AND NOT (SELECT private.is_hq_admin()) THEN
        IF NEW.booking_code            IS DISTINCT FROM OLD.booking_code
        OR NEW.branch_id               IS DISTINCT FROM OLD.branch_id
        OR NEW.practitioner_id         IS DISTINCT FROM OLD.practitioner_id
        OR NEW.customer_id             IS DISTINCT FROM OLD.customer_id
        OR NEW.start_time              IS DISTINCT FROM OLD.start_time
        OR NEW.end_time                IS DISTINCT FROM OLD.end_time
        OR NEW.total_duration_minutes  IS DISTINCT FROM OLD.total_duration_minutes
        OR NEW.total_amount            IS DISTINCT FROM OLD.total_amount
        OR NEW.created_by              IS DISTINCT FROM OLD.created_by
        OR NEW.created_at              IS DISTINCT FROM OLD.created_at THEN
            RAISE EXCEPTION 'Forbidden: branch staff cannot mutate structural booking fields or totals'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    -- Lock ALL fields once an appointment reaches terminal status (completed or cancelled)
    IF OLD.status IN ('completed', 'cancelled') THEN
        IF NEW.status                  IS DISTINCT FROM OLD.status
        OR NEW.booking_code            IS DISTINCT FROM OLD.booking_code
        OR NEW.branch_id               IS DISTINCT FROM OLD.branch_id
        OR NEW.practitioner_id         IS DISTINCT FROM OLD.practitioner_id
        OR NEW.customer_id             IS DISTINCT FROM OLD.customer_id
        OR NEW.start_time              IS DISTINCT FROM OLD.start_time
        OR NEW.end_time                IS DISTINCT FROM OLD.end_time
        OR NEW.total_amount            IS DISTINCT FROM OLD.total_amount
        OR NEW.total_duration_minutes  IS DISTINCT FROM OLD.total_duration_minutes
        OR NEW.notes                   IS DISTINCT FROM OLD.notes
        OR NEW.cancelled_reason        IS DISTINCT FROM OLD.cancelled_reason
        OR NEW.cancelled_at            IS DISTINCT FROM OLD.cancelled_at
        OR NEW.completed_at            IS DISTINCT FROM OLD.completed_at
        OR NEW.created_by              IS DISTINCT FROM OLD.created_by
        OR NEW.created_at              IS DISTINCT FROM OLD.created_at THEN
            RAISE EXCEPTION 'Appointment in terminal status % cannot be modified', OLD.status
                USING ERRCODE = '22023';
        END IF;
        RETURN NEW;
    END IF;

    -- Aggregate ledger balances for this appointment
    SELECT
        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0),
        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0),
        COALESCE(BOOL_OR(pt.transaction_type = 'deposit'), FALSE)
    INTO v_collected, v_refunded, v_has_deposit
    FROM public.payment_transactions pt
    WHERE pt.appointment_id = NEW.id;

    v_net_paid := v_collected - v_refunded;

    IF NEW.total_amount < v_net_paid THEN
        RAISE EXCEPTION 'Appointment total_amount (%) cannot be lower than net_paid (%)',
            NEW.total_amount, v_net_paid
            USING ERRCODE = '22023';
    END IF;

    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NEW;
    END IF;

    -- Allowed transitions:
    --   booked       -> deposit_paid | completed | cancelled
    --   deposit_paid -> completed    | cancelled
    IF OLD.status = 'booked' AND NEW.status NOT IN ('deposit_paid', 'completed', 'cancelled') THEN
        RAISE EXCEPTION 'Invalid state transition from booked to %', NEW.status
            USING ERRCODE = '22023';
    ELSIF OLD.status = 'deposit_paid' AND NEW.status NOT IN ('completed', 'cancelled') THEN
        RAISE EXCEPTION 'Invalid state transition from deposit_paid to %', NEW.status
            USING ERRCODE = '22023';
    END IF;

    IF NEW.status = 'deposit_paid' THEN
        IF NOT v_has_deposit OR v_net_paid <= 0 THEN
            RAISE EXCEPTION 'Cannot transition to deposit_paid without a positive deposit balance'
                USING ERRCODE = '22023';
        END IF;
        IF v_net_paid >= NEW.total_amount THEN
            RAISE EXCEPTION 'Net paid (%) already covers total_amount (%); transition directly to completed',
                v_net_paid, NEW.total_amount
                USING ERRCODE = '22023';
        END IF;
        NEW.cancelled_at := NULL;
        NEW.completed_at := NULL;

    ELSIF NEW.status = 'completed' THEN
        SELECT
            COUNT(*),
            COALESCE(SUM(ai.unit_price_snapshot), 0),
            COALESCE(SUM(ai.duration_minutes_snapshot), 0)::INTEGER
        INTO v_items_count, v_items_amount, v_items_duration
        FROM public.appointment_items ai
        WHERE ai.appointment_id = NEW.id;

        IF v_items_count = 0 THEN
            RAISE EXCEPTION 'Cannot complete appointment % with no appointment_items', NEW.id
                USING ERRCODE = '22023';
        END IF;

        IF v_items_amount <> NEW.total_amount OR v_items_duration <> NEW.total_duration_minutes THEN
            RAISE EXCEPTION 'Appointment totals (% VND, % mins) do not match item snapshots (% VND, % mins)',
                NEW.total_amount, NEW.total_duration_minutes, v_items_amount, v_items_duration
                USING ERRCODE = '22023';
        END IF;

        IF v_net_paid <> NEW.total_amount THEN
            RAISE EXCEPTION 'Cannot complete appointment %: net paid (%) does not equal total_amount (%)',
                NEW.id, v_net_paid, NEW.total_amount
                USING ERRCODE = '22023';
        END IF;

        IF (SELECT auth.uid()) IS NOT NULL THEN
            NEW.completed_at := pg_catalog.now();
        ELSE
            NEW.completed_at := COALESCE(NEW.completed_at, pg_catalog.now());
        END IF;
        NEW.cancelled_at := NULL;

    ELSIF NEW.status = 'cancelled' THEN
        IF (SELECT auth.uid()) IS NOT NULL THEN
            NEW.cancelled_at := pg_catalog.now();
        ELSE
            NEW.cancelled_at := COALESCE(NEW.cancelled_at, pg_catalog.now());
        END IF;
        NEW.completed_at := NULL;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_appointments_log_status_history()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.status_history (
            appointment_id, branch_id, old_status, new_status,
            reason, changed_by, changed_at
        ) VALUES (
            NEW.id,
            NEW.branch_id,
            NULL,
            NEW.status,
            COALESCE(NULLIF(pg_catalog.btrim(NEW.notes), ''), 'Appointment created'),
            COALESCE(NEW.created_by, (SELECT auth.uid())),
            NEW.created_at
        );
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
        INSERT INTO public.status_history (
            appointment_id, branch_id, old_status, new_status,
            reason, changed_by, changed_at
        ) VALUES (
            NEW.id,
            NEW.branch_id,
            OLD.status,
            NEW.status,
            CASE
                WHEN NEW.status = 'cancelled' THEN COALESCE(NULLIF(pg_catalog.btrim(NEW.cancelled_reason), ''), 'Appointment cancelled')
                WHEN NEW.status = 'completed' THEN 'Appointment completed and settled'
                WHEN NEW.status = 'deposit_paid' THEN 'Deposit recorded'
                ELSE 'Status updated'
            END,
            (SELECT auth.uid()),
            COALESCE(
                CASE
                    WHEN NEW.status = 'completed' THEN NEW.completed_at
                    WHEN NEW.status = 'cancelled' THEN NEW.cancelled_at
                    ELSE NULL
                END,
                pg_catalog.now()
            )
        );
    END IF;

    RETURN NEW;
END;
$$;

-- 5.9. Public busy-slots lookup (safe for anon: exposes only [start_time, end_time) without PII)
CREATE OR REPLACE FUNCTION public.get_practitioner_busy_slots(
    p_practitioner_id BIGINT,
    p_date            DATE
)
RETURNS TABLE (
    start_time TIMESTAMPTZ,
    end_time   TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_tz        TEXT;
    v_day_start TIMESTAMPTZ;
    v_day_end   TIMESTAMPTZ;
BEGIN
    SELECT b.timezone
    INTO v_tz
    FROM public.practitioners p
    JOIN public.branches b ON b.id = p.branch_id
    WHERE p.id = p_practitioner_id
      AND p.is_active = TRUE
      AND b.is_active = TRUE;

    IF NOT FOUND THEN
        RETURN;
    END IF;

    v_day_start := (p_date::TIMESTAMP AT TIME ZONE v_tz);
    v_day_end   := ((p_date + 1)::TIMESTAMP AT TIME ZONE v_tz);

    RETURN QUERY
    SELECT a.start_time, a.end_time
    FROM public.appointments a
    WHERE a.practitioner_id = p_practitioner_id
      AND a.status <> 'cancelled'
      AND a.start_time < v_day_end
      AND a.end_time > v_day_start
    ORDER BY a.start_time;
END;
$$;

-- 5.10. Atomic booking RPC (11-step transaction for both anon and staff)
-- Note: omits customer_id from public return payload and protects existing customer PII from anon overwrites.
CREATE OR REPLACE FUNCTION public.create_public_booking(
    p_branch_id       BIGINT,
    p_practitioner_id BIGINT,
    p_customer_name   TEXT,
    p_customer_phone  TEXT,
    p_customer_email  TEXT DEFAULT NULL,
    p_start_time      TIMESTAMPTZ DEFAULT NULL,
    p_service_ids     BIGINT[] DEFAULT NULL,
    p_notes           TEXT DEFAULT NULL
)
RETURNS TABLE (
    appointment_id         BIGINT,
    booking_code           TEXT,
    branch_id              BIGINT,
    practitioner_id        BIGINT,
    start_time             TIMESTAMPTZ,
    end_time               TIMESTAMPTZ,
    total_duration_minutes INTEGER,
    total_amount           BIGINT,
    status                 public.appointment_status
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
#variable_conflict error
DECLARE
    v_branch          RECORD;
    v_prac            RECORD;
    v_phone           TEXT;
    v_customer_id     BIGINT;
    v_services_snap   JSONB;
    v_total_duration  INTEGER := 0;
    v_total_amount    BIGINT := 0;
    v_end_time        TIMESTAMPTZ;
    v_local_start     TIMESTAMP;
    v_local_end       TIMESTAMP;
    v_appt_id         BIGINT;
    v_booking_code    TEXT;
    v_requested_count INTEGER;
    v_valid_count     INTEGER;
    v_is_staff        BOOLEAN;
BEGIN
    v_is_staff := ((SELECT private.current_staff_role()) IS NOT NULL);

    -- 1. Validate required inputs & length bounds
    IF p_start_time IS NULL THEN
        RAISE EXCEPTION 'p_start_time is required' USING ERRCODE = '22023';
    END IF;

    IF NOT v_is_staff THEN
        IF p_start_time < pg_catalog.now() - INTERVAL '15 minutes'
           OR p_start_time > pg_catalog.now() + INTERVAL '365 days' THEN
            RAISE EXCEPTION 'p_start_time must be within valid booking window' USING ERRCODE = '22023';
        END IF;
    END IF;

    IF p_customer_name IS NULL OR pg_catalog.btrim(p_customer_name) = '' THEN
        RAISE EXCEPTION 'Customer full name is required' USING ERRCODE = '22023';
    END IF;

    IF p_customer_phone IS NULL OR pg_catalog.btrim(p_customer_phone) = '' THEN
        RAISE EXCEPTION 'Customer phone number is required' USING ERRCODE = '22023';
    END IF;

    IF pg_catalog.length(pg_catalog.btrim(p_customer_name)) > 200
       OR pg_catalog.length(COALESCE(p_customer_email, '')) > 320
       OR pg_catalog.length(COALESCE(p_notes, '')) > 1000 THEN
        RAISE EXCEPTION 'Input exceeds maximum allowed length' USING ERRCODE = '22023';
    END IF;

    IF p_service_ids IS NULL OR pg_catalog.cardinality(p_service_ids) = 0 THEN
        RAISE EXCEPTION 'At least one service must be selected' USING ERRCODE = '22023';
    END IF;

    -- 2. Check active branch (all columns explicitly qualified to avoid OUT-param shadowing)
    SELECT b.id, b.timezone, b.open_time, b.close_time, b.is_active
    INTO v_branch
    FROM public.branches b
    WHERE b.id = p_branch_id;

    IF NOT FOUND OR v_branch.is_active = FALSE THEN
        RAISE EXCEPTION 'Branch % is not found or inactive', p_branch_id
            USING ERRCODE = '22023';
    END IF;

    -- 3. Check active practitioner belonging to the branch
    SELECT p.id, p.branch_id, p.work_start_time, p.work_end_time, p.working_days, p.is_active
    INTO v_prac
    FROM public.practitioners p
    WHERE p.id = p_practitioner_id;

    IF NOT FOUND OR v_prac.is_active = FALSE THEN
        RAISE EXCEPTION 'Practitioner % is not found or inactive', p_practitioner_id
            USING ERRCODE = '22023';
    END IF;

    IF v_prac.branch_id <> p_branch_id THEN
        RAISE EXCEPTION 'Practitioner % does not belong to branch %', p_practitioner_id, p_branch_id
            USING ERRCODE = '22023';
    END IF;

    -- 4. Read & freeze selected services ONCE into JSONB (eliminates READ COMMITTED TOCTOU drift)
    v_requested_count := pg_catalog.cardinality(p_service_ids);

    SELECT
        COUNT(*)::INTEGER,
        COALESCE(SUM(s.current_duration_minutes), 0)::INTEGER,
        COALESCE(SUM(s.current_price), 0)::BIGINT,
        pg_catalog.jsonb_agg(
            pg_catalog.jsonb_build_object(
                'service_id', s.id,
                'seq', req.ord::INTEGER,
                'name', s.name,
                'price', s.current_price,
                'duration', s.current_duration_minutes
            )
            ORDER BY req.ord
        )
    INTO v_valid_count, v_total_duration, v_total_amount, v_services_snap
    FROM pg_catalog.unnest(p_service_ids) WITH ORDINALITY AS req(service_id, ord)
    JOIN public.services s
      ON s.id = req.service_id
     AND s.is_active = TRUE
     AND s.deleted_at IS NULL;

    IF v_valid_count <> v_requested_count OR v_total_duration <= 0 OR v_services_snap IS NULL THEN
        RAISE EXCEPTION 'One or more selected services are inactive or do not exist'
            USING ERRCODE = '22023';
    END IF;

    -- 5. Compute authoritative end_time from summed service durations
    v_end_time := p_start_time + pg_catalog.make_interval(mins => v_total_duration);

    -- 6. Validate working hours and working days in branch local timezone
    v_local_start := p_start_time AT TIME ZONE v_branch.timezone;
    v_local_end   := v_end_time   AT TIME ZONE v_branch.timezone;

    IF v_local_start::DATE <> v_local_end::DATE THEN
        RAISE EXCEPTION 'Appointment cannot cross midnight in branch timezone %', v_branch.timezone
            USING ERRCODE = '22023';
    END IF;

    IF NOT (EXTRACT(ISODOW FROM v_local_start)::SMALLINT = ANY(v_prac.working_days)) THEN
        RAISE EXCEPTION 'Practitioner % does not work on weekday %',
            p_practitioner_id, EXTRACT(ISODOW FROM v_local_start)::INTEGER
            USING ERRCODE = '22023';
    END IF;

    IF v_local_start::TIME < GREATEST(v_branch.open_time, v_prac.work_start_time)
       OR v_local_end::TIME > LEAST(v_branch.close_time, v_prac.work_end_time) THEN
        RAISE EXCEPTION 'Appointment time % - % is outside branch/practitioner working hours',
            v_local_start::TIME, v_local_end::TIME
            USING ERRCODE = '22023';
    END IF;

    -- 7. Normalize VN phone and atomically upsert customer profile (never let anon overwrite existing PII)
    v_phone := public.normalize_vn_phone(p_customer_phone);

    INSERT INTO public.customers AS c (phone_normalized, full_name, email)
    VALUES (
        v_phone,
        pg_catalog.btrim(p_customer_name),
        NULLIF(pg_catalog.btrim(COALESCE(p_customer_email, '')), '')
    )
    ON CONFLICT (phone_normalized) DO UPDATE
      SET full_name  = CASE
                           WHEN v_is_staff AND pg_catalog.btrim(EXCLUDED.full_name) <> ''
                               THEN EXCLUDED.full_name
                           ELSE c.full_name
                       END,
          email      = CASE
                           WHEN v_is_staff
                               THEN COALESCE(EXCLUDED.email, c.email)
                           ELSE c.email
                       END,
          updated_at = pg_catalog.now()
    RETURNING c.id INTO v_customer_id;

    -- 8. Insert appointment (Exclusion Constraint excl_appointments_no_overlap guards concurrency -> SQLSTATE 23P01)
    INSERT INTO public.appointments AS a (
        branch_id,
        practitioner_id,
        customer_id,
        start_time,
        end_time,
        total_duration_minutes,
        total_amount,
        status,
        notes,
        created_by
    ) VALUES (
        p_branch_id,
        p_practitioner_id,
        v_customer_id,
        p_start_time,
        v_end_time,
        v_total_duration,
        v_total_amount,
        'booked',
        p_notes,
        (SELECT auth.uid())
    )
    RETURNING a.id, a.booking_code
    INTO v_appt_id, v_booking_code;

    -- 9. Insert ordered appointment_items from the frozen JSONB snapshot
    INSERT INTO public.appointment_items (
        appointment_id,
        service_id,
        sequence_order,
        service_name_snapshot,
        unit_price_snapshot,
        duration_minutes_snapshot
    )
    SELECT
        v_appt_id,
        (item->>'service_id')::BIGINT,
        (item->>'seq')::INTEGER,
        item->>'name',
        (item->>'price')::BIGINT,
        (item->>'duration')::INTEGER
    FROM pg_catalog.jsonb_array_elements(v_services_snap) AS item
    ORDER BY (item->>'seq')::INTEGER;

    -- 10. Return booking confirmation (no customer_id exposed to public)
    RETURN QUERY
    SELECT
        a.id,
        a.booking_code,
        a.branch_id,
        a.practitioner_id,
        a.start_time,
        a.end_time,
        a.total_duration_minutes,
        a.total_amount,
        a.status
    FROM public.appointments a
    WHERE a.id = v_appt_id;
END;
$$;

-- 5.11. Atomic staff payment + state transition RPC
CREATE OR REPLACE FUNCTION public.record_payment_and_transition(
    p_appointment_id   BIGINT,
    p_transaction_type public.payment_transaction_type,
    p_amount           BIGINT,
    p_payment_method   TEXT DEFAULT 'cash',
    p_target_status    public.appointment_status DEFAULT NULL,
    p_reason           TEXT DEFAULT NULL,
    p_reference_code   TEXT DEFAULT NULL
)
RETURNS TABLE (
    transaction_id     BIGINT,
    appointment_id     BIGINT,
    appointment_status public.appointment_status,
    net_paid           BIGINT,
    total_amount       BIGINT
)
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
#variable_conflict error
DECLARE
    v_role         public.staff_role;
    v_my_branch_id BIGINT;
    v_appt         RECORD;
    v_tx_id        BIGINT;
    v_net_paid     BIGINT;
BEGIN
    v_role := (SELECT private.current_staff_role());
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'Forbidden: active staff profile required' USING ERRCODE = '42501';
    END IF;
    v_my_branch_id := (SELECT private.current_staff_branch_id());

    SELECT a.id, a.branch_id, a.total_amount, a.status
    INTO v_appt
    FROM public.appointments a
    WHERE a.id = p_appointment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Appointment % not found or not accessible', p_appointment_id
            USING ERRCODE = '42501';
    END IF;

    IF v_role = 'branch_manager' AND v_appt.branch_id <> v_my_branch_id THEN
        RAISE EXCEPTION 'Forbidden: branch_manager cannot operate on another branch'
            USING ERRCODE = '42501';
    END IF;

    INSERT INTO public.payment_transactions AS pt (
        appointment_id,
        branch_id,
        transaction_type,
        amount,
        payment_method,
        reference_code,
        notes,
        recorded_by
    ) VALUES (
        v_appt.id,
        v_appt.branch_id,
        p_transaction_type,
        p_amount,
        p_payment_method,
        p_reference_code,
        p_reason,
        (SELECT auth.uid())
    )
    RETURNING pt.id INTO v_tx_id;

    IF p_target_status IS NOT NULL AND p_target_status IS DISTINCT FROM v_appt.status THEN
        UPDATE public.appointments AS a
        SET status = p_target_status,
            cancelled_reason = CASE WHEN p_target_status = 'cancelled' THEN p_reason ELSE a.cancelled_reason END
        WHERE a.id = v_appt.id
        RETURNING a.status INTO v_appt.status;
    END IF;

    SELECT
        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)
        - COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)
    INTO v_net_paid
    FROM public.payment_transactions pt
    WHERE pt.appointment_id = v_appt.id;

    RETURN QUERY
    SELECT v_tx_id, v_appt.id, v_appt.status, v_net_paid, v_appt.total_amount;
END;
$$;

-- 5.12. Atomic appointment cancellation + optional refund RPC
CREATE OR REPLACE FUNCTION public.cancel_appointment(
    p_appointment_id BIGINT,
    p_reason         TEXT,
    p_refund_amount  BIGINT DEFAULT 0,
    p_payment_method TEXT DEFAULT 'bank_transfer'
)
RETURNS TABLE (
    appointment_id BIGINT,
    status         public.appointment_status,
    refunded_total BIGINT,
    cancelled_at   TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
#variable_conflict error
DECLARE
    v_role         public.staff_role;
    v_my_branch_id BIGINT;
    v_appt         RECORD;
    v_refunded     BIGINT;
    v_cancelled_at TIMESTAMPTZ;
BEGIN
    v_role := (SELECT private.current_staff_role());
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'Forbidden: active staff profile required' USING ERRCODE = '42501';
    END IF;
    v_my_branch_id := (SELECT private.current_staff_branch_id());

    IF p_refund_amount < 0 THEN
        RAISE EXCEPTION 'p_refund_amount cannot be negative' USING ERRCODE = '22023';
    END IF;

    SELECT a.id, a.branch_id, a.status
    INTO v_appt
    FROM public.appointments a
    WHERE a.id = p_appointment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Appointment % not found or not accessible', p_appointment_id
            USING ERRCODE = '42501';
    END IF;

    IF v_role = 'branch_manager' AND v_appt.branch_id <> v_my_branch_id THEN
        RAISE EXCEPTION 'Forbidden: branch_manager cannot cancel another branch appointment'
            USING ERRCODE = '42501';
    END IF;

    IF v_appt.status IN ('completed', 'cancelled') THEN
        RAISE EXCEPTION 'Cannot cancel appointment in % status', v_appt.status
            USING ERRCODE = '22023';
    END IF;

    IF p_refund_amount > 0 THEN
        INSERT INTO public.payment_transactions (
            appointment_id,
            branch_id,
            transaction_type,
            amount,
            payment_method,
            notes,
            recorded_by
        ) VALUES (
            v_appt.id,
            v_appt.branch_id,
            'refund',
            p_refund_amount,
            p_payment_method,
            COALESCE(p_reason, 'Refund on cancellation'),
            (SELECT auth.uid())
        );
    END IF;

    UPDATE public.appointments AS a
    SET status = 'cancelled',
        cancelled_reason = COALESCE(NULLIF(pg_catalog.btrim(p_reason), ''), 'Cancelled by staff')
    WHERE a.id = v_appt.id
    RETURNING a.status, a.cancelled_at
    INTO v_appt.status, v_cancelled_at;

    SELECT COALESCE(SUM(pt.amount), 0)
    INTO v_refunded
    FROM public.payment_transactions pt
    WHERE pt.appointment_id = v_appt.id
      AND pt.transaction_type = 'refund';

    RETURN QUERY
    SELECT v_appt.id, v_appt.status, v_refunded, v_cancelled_at;
END;
$$;

-- ============================================================================
-- 6. TRIGGERS
-- ============================================================================

-- updated_at triggers
CREATE TRIGGER trg_branches_updated_at
    BEFORE UPDATE ON public.branches
    FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

CREATE TRIGGER trg_practitioners_updated_at
    BEFORE UPDATE ON public.practitioners
    FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

CREATE TRIGGER trg_customers_updated_at
    BEFORE UPDATE ON public.customers
    FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

CREATE TRIGGER trg_services_updated_at
    BEFORE UPDATE ON public.services
    FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

CREATE TRIGGER trg_staff_profiles_updated_at
    BEFORE UPDATE ON public.staff_profiles
    FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

CREATE TRIGGER trg_appointments_updated_at
    BEFORE UPDATE ON public.appointments
    FOR EACH ROW EXECUTE FUNCTION public.trg_set_updated_at();

-- Customer phone normalization & cross-branch phone mutation guard
CREATE TRIGGER trg_customers_normalize_phone
    BEFORE INSERT OR UPDATE OF phone_normalized, full_name, email ON public.customers
    FOR EACH ROW EXECUTE FUNCTION public.trg_customers_normalize_phone();

CREATE TRIGGER trg_customers_protect_phone_update
    BEFORE UPDATE ON public.customers
    FOR EACH ROW EXECUTE FUNCTION public.trg_protect_customer_phone_update();

-- Service soft delete sync & price history audit
CREATE TRIGGER trg_services_soft_delete_sync
    BEFORE INSERT OR UPDATE ON public.services
    FOR EACH ROW EXECUTE FUNCTION public.trg_services_soft_delete_sync();

CREATE TRIGGER trg_services_audit_price
    AFTER INSERT OR UPDATE OF current_price, current_duration_minutes ON public.services
    FOR EACH ROW EXECUTE FUNCTION public.trg_services_audit_price();

CREATE TRIGGER trg_service_price_history_no_row_mutation
    BEFORE UPDATE OR DELETE ON public.service_price_history
    FOR EACH ROW EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

CREATE TRIGGER trg_service_price_history_no_truncate
    BEFORE TRUNCATE ON public.service_price_history
    FOR EACH STATEMENT EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

-- Staff privilege escalation guard
CREATE TRIGGER trg_staff_profiles_protect_escalation
    BEFORE UPDATE ON public.staff_profiles
    FOR EACH ROW EXECUTE FUNCTION public.trg_protect_staff_profile_escalation();

-- Immutable snapshot protection & insert validation on appointment_items
CREATE TRIGGER trg_appointment_items_validate_insert
    BEFORE INSERT ON public.appointment_items
    FOR EACH ROW EXECUTE FUNCTION public.trg_validate_appointment_item_insert();

CREATE TRIGGER trg_appointment_items_no_row_mutation
    BEFORE UPDATE OR DELETE ON public.appointment_items
    FOR EACH ROW EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

CREATE TRIGGER trg_appointment_items_no_truncate
    BEFORE TRUNCATE ON public.appointment_items
    FOR EACH STATEMENT EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

-- Append-only ledger protections (payment_transactions)
CREATE TRIGGER trg_payment_transactions_validate_insert
    BEFORE INSERT ON public.payment_transactions
    FOR EACH ROW EXECUTE FUNCTION public.trg_validate_payment_transaction();

CREATE TRIGGER trg_payment_transactions_no_row_mutation
    BEFORE UPDATE OR DELETE ON public.payment_transactions
    FOR EACH ROW EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

CREATE TRIGGER trg_payment_transactions_no_truncate
    BEFORE TRUNCATE ON public.payment_transactions
    FOR EACH STATEMENT EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

-- Append-only audit log protections (status_history)
CREATE TRIGGER trg_status_history_no_row_mutation
    BEFORE UPDATE OR DELETE ON public.status_history
    FOR EACH ROW EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

CREATE TRIGGER trg_status_history_no_truncate
    BEFORE TRUNCATE ON public.status_history
    FOR EACH STATEMENT EXECUTE FUNCTION public.trg_prevent_ledger_mutation();

-- State machine & audit trail on appointments
CREATE TRIGGER trg_appointments_state_machine
    BEFORE INSERT OR UPDATE ON public.appointments
    FOR EACH ROW EXECUTE FUNCTION public.trg_appointments_state_machine();

CREATE TRIGGER trg_appointments_log_status_history
    AFTER INSERT OR UPDATE OF status ON public.appointments
    FOR EACH ROW EXECUTE FUNCTION public.trg_appointments_log_status_history();

-- ============================================================================
-- 7. INDEXES (FOREIGN KEYS, COMPOSITE, PARTIAL & COVERING INDEXES)
-- ============================================================================

-- FK & lookup indexes
CREATE INDEX idx_practitioners_branch_id
    ON public.practitioners (branch_id);

CREATE INDEX idx_services_active_only
    ON public.services (id)
    WHERE is_active = TRUE AND deleted_at IS NULL;

CREATE INDEX idx_sph_service_changed_at
    ON public.service_price_history (service_id, changed_at DESC);

CREATE INDEX idx_staff_profiles_branch_id
    ON public.staff_profiles (branch_id)
    WHERE branch_id IS NOT NULL;

CREATE INDEX idx_appointments_customer_time
    ON public.appointments (customer_id, start_time DESC);

CREATE INDEX idx_appointments_branch_start
    ON public.appointments (branch_id, start_time DESC);

CREATE INDEX idx_appointment_items_service_id
    ON public.appointment_items (service_id);

CREATE INDEX idx_payment_transactions_appointment_time
    ON public.payment_transactions (appointment_id, transacted_at);

CREATE INDEX idx_status_history_appointment_time
    ON public.status_history (appointment_id, changed_at);

-- Reporting & analytics covering/partial indexes (target: < 25ms on 10k+ rows)
CREATE INDEX idx_pt_branch_transacted_inc
    ON public.payment_transactions (branch_id, transacted_at)
    INCLUDE (transaction_type, amount);

CREATE INDEX idx_pt_transacted_inc
    ON public.payment_transactions (transacted_at)
    INCLUDE (branch_id, transaction_type, amount);

CREATE INDEX idx_appointments_completed_branch_start_inc
    ON public.appointments (branch_id, start_time)
    INCLUDE (practitioner_id, customer_id, total_amount)
    WHERE status = 'completed';

CREATE INDEX idx_appointments_completed_start_inc
    ON public.appointments (start_time)
    INCLUDE (branch_id, practitioner_id, customer_id, total_amount)
    WHERE status = 'completed';

-- ============================================================================
-- 8. ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================================================

ALTER TABLE public.branches              ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.practitioners         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers             ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.services              ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_price_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_profiles        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appointments          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appointment_items     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_transactions  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.status_history        ENABLE ROW LEVEL SECURITY;

-- 8.1. branches
CREATE POLICY branches_anon_select
    ON public.branches FOR SELECT
    TO anon
    USING (is_active = TRUE);

CREATE POLICY branches_staff_select
    ON public.branches FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR id = (SELECT private.current_staff_branch_id())
    );

CREATE POLICY branches_hq_insert
    ON public.branches FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

CREATE POLICY branches_hq_update
    ON public.branches FOR UPDATE
    TO authenticated
    USING ((SELECT private.is_hq_admin()))
    WITH CHECK ((SELECT private.is_hq_admin()));

-- 8.2. practitioners
CREATE POLICY practitioners_anon_select
    ON public.practitioners FOR SELECT
    TO anon
    USING (
        is_active = TRUE
        AND EXISTS (
            SELECT 1 FROM public.branches b
            WHERE b.id = practitioners.branch_id
              AND b.is_active = TRUE
        )
    );

CREATE POLICY practitioners_staff_select
    ON public.practitioners FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR branch_id = (SELECT private.current_staff_branch_id())
    );

CREATE POLICY practitioners_hq_insert
    ON public.practitioners FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

CREATE POLICY practitioners_hq_update
    ON public.practitioners FOR UPDATE
    TO authenticated
    USING ((SELECT private.is_hq_admin()))
    WITH CHECK ((SELECT private.is_hq_admin()));

-- 8.3. services
CREATE POLICY services_anon_select
    ON public.services FOR SELECT
    TO anon
    USING (is_active = TRUE AND deleted_at IS NULL);

CREATE POLICY services_staff_select
    ON public.services FOR SELECT
    TO authenticated
    USING ((SELECT private.current_staff_role()) IS NOT NULL);

CREATE POLICY services_hq_insert
    ON public.services FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

CREATE POLICY services_hq_update
    ON public.services FOR UPDATE
    TO authenticated
    USING ((SELECT private.is_hq_admin()))
    WITH CHECK ((SELECT private.is_hq_admin()));

-- 8.4. service_price_history
CREATE POLICY sph_staff_select
    ON public.service_price_history FOR SELECT
    TO authenticated
    USING ((SELECT private.current_staff_role()) IS NOT NULL);

-- 8.5. customers (no anon access; branch_manager sees only customers who booked at their branch)
CREATE POLICY customers_staff_select
    ON public.customers FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR (
            (SELECT private.current_staff_role()) = 'branch_manager'
            AND EXISTS (
                SELECT 1
                FROM public.appointments a
                WHERE a.customer_id = customers.id
                  AND a.branch_id = (SELECT private.current_staff_branch_id())
            )
        )
    );

CREATE POLICY customers_hq_insert
    ON public.customers FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

CREATE POLICY customers_staff_update
    ON public.customers FOR UPDATE
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR (
            (SELECT private.current_staff_role()) = 'branch_manager'
            AND EXISTS (
                SELECT 1
                FROM public.appointments a
                WHERE a.customer_id = customers.id
                  AND a.branch_id = (SELECT private.current_staff_branch_id())
            )
        )
    )
    WITH CHECK (
        (SELECT private.is_hq_admin())
        OR (SELECT private.current_staff_role()) = 'branch_manager'
    );

-- 8.6. appointments (strict branch isolation; direct INSERT restricted to hq_admin so branch_manager cannot bind arbitrary customer_id)
CREATE POLICY appointments_staff_select
    ON public.appointments FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR branch_id = (SELECT private.current_staff_branch_id())
    );

CREATE POLICY appointments_hq_insert
    ON public.appointments FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

CREATE POLICY appointments_staff_update
    ON public.appointments FOR UPDATE
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR branch_id = (SELECT private.current_staff_branch_id())
    )
    WITH CHECK (
        (SELECT private.is_hq_admin())
        OR (
            (SELECT private.current_staff_role()) = 'branch_manager'
            AND branch_id = (SELECT private.current_staff_branch_id())
        )
    );

-- 8.7. appointment_items (direct INSERT restricted to hq_admin; normal bookings use create_public_booking)
CREATE POLICY appointment_items_staff_select
    ON public.appointment_items FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR EXISTS (
            SELECT 1
            FROM public.appointments a
            WHERE a.id = appointment_items.appointment_id
              AND a.branch_id = (SELECT private.current_staff_branch_id())
        )
    );

CREATE POLICY appointment_items_hq_insert
    ON public.appointment_items FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

-- 8.8. payment_transactions (strict branch isolation, append-only)
CREATE POLICY pt_staff_select
    ON public.payment_transactions FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR branch_id = (SELECT private.current_staff_branch_id())
    );

CREATE POLICY pt_staff_insert
    ON public.payment_transactions FOR INSERT
    TO authenticated
    WITH CHECK (
        (SELECT private.is_hq_admin())
        OR (
            (SELECT private.current_staff_role()) = 'branch_manager'
            AND branch_id = (SELECT private.current_staff_branch_id())
        )
    );

-- 8.9. status_history (read-only for authenticated staff in scope; writes happen via trigger only)
CREATE POLICY sh_staff_select
    ON public.status_history FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR branch_id = (SELECT private.current_staff_branch_id())
    );

-- 8.10. staff_profiles (self-read for branch_manager, full management only for hq_admin)
CREATE POLICY staff_profiles_select
    ON public.staff_profiles FOR SELECT
    TO authenticated
    USING (
        (SELECT private.is_hq_admin())
        OR id = (SELECT auth.uid())
    );

CREATE POLICY staff_profiles_hq_insert
    ON public.staff_profiles FOR INSERT
    TO authenticated
    WITH CHECK ((SELECT private.is_hq_admin()));

CREATE POLICY staff_profiles_hq_update
    ON public.staff_profiles FOR UPDATE
    TO authenticated
    USING ((SELECT private.is_hq_admin()))
    WITH CHECK ((SELECT private.is_hq_admin()));

-- ============================================================================
-- 9. REPORTING RPC FUNCTIONS (KPIs COMPUTED IN POSTGRESQL, ASIA/HO_CHI_MINH)
-- ============================================================================

-- 9.1. RPC 1: Net Revenue = SUM(deposit) + SUM(final_payment) - SUM(refund)
CREATE OR REPLACE FUNCTION public.rpc_net_revenue(
    p_from_date DATE,
    p_to_date   DATE,
    p_branch_id BIGINT DEFAULT NULL
)
RETURNS TABLE (
    branch_id           BIGINT,
    total_deposit       BIGINT,
    total_final_payment BIGINT,
    total_collected     BIGINT,
    total_refund        BIGINT,
    net_revenue         BIGINT,
    transaction_count   BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
#variable_conflict error
DECLARE
    v_role                public.staff_role;
    v_my_branch_id        BIGINT;
    v_effective_branch_id BIGINT;
    v_from_ts             TIMESTAMPTZ;
    v_to_ts               TIMESTAMPTZ;
BEGIN
    v_role := (SELECT private.current_staff_role());
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'Forbidden: active staff profile required' USING ERRCODE = '42501';
    END IF;
    v_my_branch_id := (SELECT private.current_staff_branch_id());

    IF v_role = 'branch_manager' THEN
        IF p_branch_id IS NOT NULL AND p_branch_id <> v_my_branch_id THEN
            RAISE EXCEPTION 'Forbidden: branch_manager cannot query revenue of another branch'
                USING ERRCODE = '42501';
        END IF;
        v_effective_branch_id := v_my_branch_id;
    ELSE
        v_effective_branch_id := p_branch_id;
    END IF;

    IF p_from_date IS NULL OR p_to_date IS NULL OR p_to_date < p_from_date THEN
        RAISE EXCEPTION 'Invalid date range: p_to_date must be >= p_from_date'
            USING ERRCODE = '22023';
    END IF;

    v_from_ts := (p_from_date::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');
    v_to_ts   := ((p_to_date + 1)::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');

    IF v_effective_branch_id IS NOT NULL THEN
        RETURN QUERY
        SELECT
            v_effective_branch_id,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'deposit'), 0)::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'final_payment'), 0)::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)::BIGINT,
            (
                COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)
                - COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)
            )::BIGINT,
            COUNT(*)::BIGINT
        FROM public.payment_transactions pt
        WHERE pt.branch_id = v_effective_branch_id
          AND pt.transacted_at >= v_from_ts
          AND pt.transacted_at < v_to_ts;
    ELSE
        RETURN QUERY
        SELECT
            NULL::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'deposit'), 0)::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'final_payment'), 0)::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)::BIGINT,
            COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)::BIGINT,
            (
                COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)
                - COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)
            )::BIGINT,
            COUNT(*)::BIGINT
        FROM public.payment_transactions pt
        WHERE pt.transacted_at >= v_from_ts
          AND pt.transacted_at < v_to_ts;
    END IF;
END;
$$;

-- 9.2. RPC 2: Top Practitioners by Completed Revenue (from immutable appointment snapshots)
CREATE OR REPLACE FUNCTION public.rpc_top_practitioners(
    p_from_date DATE,
    p_to_date   DATE,
    p_branch_id BIGINT DEFAULT NULL,
    p_limit     INTEGER DEFAULT 10
)
RETURNS TABLE (
    rank_position     BIGINT,
    practitioner_id   BIGINT,
    practitioner_name TEXT,
    branch_id         BIGINT,
    branch_name       TEXT,
    completed_count   BIGINT,
    completed_revenue BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
#variable_conflict error
DECLARE
    v_role                public.staff_role;
    v_my_branch_id        BIGINT;
    v_effective_branch_id BIGINT;
    v_from_ts             TIMESTAMPTZ;
    v_to_ts               TIMESTAMPTZ;
    v_safe_limit          INTEGER;
BEGIN
    v_role := (SELECT private.current_staff_role());
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'Forbidden: active staff profile required' USING ERRCODE = '42501';
    END IF;
    v_my_branch_id := (SELECT private.current_staff_branch_id());

    IF v_role = 'branch_manager' THEN
        IF p_branch_id IS NOT NULL AND p_branch_id <> v_my_branch_id THEN
            RAISE EXCEPTION 'Forbidden: branch_manager cannot query practitioners of another branch'
                USING ERRCODE = '42501';
        END IF;
        v_effective_branch_id := v_my_branch_id;
    ELSE
        v_effective_branch_id := p_branch_id;
    END IF;

    IF p_from_date IS NULL OR p_to_date IS NULL OR p_to_date < p_from_date THEN
        RAISE EXCEPTION 'Invalid date range: p_to_date must be >= p_from_date'
            USING ERRCODE = '22023';
    END IF;

    v_safe_limit := GREATEST(1, LEAST(COALESCE(p_limit, 10), 100));
    v_from_ts := (p_from_date::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');
    v_to_ts   := ((p_to_date + 1)::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');

    IF v_effective_branch_id IS NOT NULL THEN
        RETURN QUERY
        WITH agg AS (
            SELECT
                a.practitioner_id,
                a.branch_id,
                COUNT(*)::BIGINT AS completed_count,
                COALESCE(SUM(a.total_amount), 0)::BIGINT AS completed_revenue
            FROM public.appointments a
            WHERE a.status = 'completed'
              AND a.branch_id = v_effective_branch_id
              AND a.start_time >= v_from_ts
              AND a.start_time < v_to_ts
            GROUP BY a.practitioner_id, a.branch_id
        )
        SELECT
            DENSE_RANK() OVER (
                ORDER BY agg.completed_revenue DESC, agg.completed_count DESC
            )::BIGINT AS rank_position,
            agg.practitioner_id,
            p.full_name,
            agg.branch_id,
            b.name,
            agg.completed_count,
            agg.completed_revenue
        FROM agg
        JOIN public.practitioners p ON p.id = agg.practitioner_id
        JOIN public.branches b      ON b.id = agg.branch_id
        ORDER BY agg.completed_revenue DESC, agg.completed_count DESC, agg.practitioner_id ASC
        LIMIT v_safe_limit;
    ELSE
        RETURN QUERY
        WITH agg AS (
            SELECT
                a.practitioner_id,
                a.branch_id,
                COUNT(*)::BIGINT AS completed_count,
                COALESCE(SUM(a.total_amount), 0)::BIGINT AS completed_revenue
            FROM public.appointments a
            WHERE a.status = 'completed'
              AND a.start_time >= v_from_ts
              AND a.start_time < v_to_ts
            GROUP BY a.practitioner_id, a.branch_id
        )
        SELECT
            DENSE_RANK() OVER (
                ORDER BY agg.completed_revenue DESC, agg.completed_count DESC
            )::BIGINT AS rank_position,
            agg.practitioner_id,
            p.full_name,
            agg.branch_id,
            b.name,
            agg.completed_count,
            agg.completed_revenue
        FROM agg
        JOIN public.practitioners p ON p.id = agg.practitioner_id
        JOIN public.branches b      ON b.id = agg.branch_id
        ORDER BY agg.completed_revenue DESC, agg.completed_count DESC, agg.practitioner_id ASC
        LIMIT v_safe_limit;
    END IF;
END;
$$;

-- 9.3. RPC 3: Repeat Customer Rate (>= 2 completed appointments in selected period & scope)
CREATE OR REPLACE FUNCTION public.rpc_repeat_customer_rate(
    p_from_date DATE,
    p_to_date   DATE,
    p_branch_id BIGINT DEFAULT NULL
)
RETURNS TABLE (
    branch_id           BIGINT,
    total_customers     BIGINT,
    repeat_customers    BIGINT,
    repeat_rate_percent NUMERIC(5,2)
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
#variable_conflict error
DECLARE
    v_role                public.staff_role;
    v_my_branch_id        BIGINT;
    v_effective_branch_id BIGINT;
    v_from_ts             TIMESTAMPTZ;
    v_to_ts               TIMESTAMPTZ;
BEGIN
    v_role := (SELECT private.current_staff_role());
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'Forbidden: active staff profile required' USING ERRCODE = '42501';
    END IF;
    v_my_branch_id := (SELECT private.current_staff_branch_id());

    IF v_role = 'branch_manager' THEN
        IF p_branch_id IS NOT NULL AND p_branch_id <> v_my_branch_id THEN
            RAISE EXCEPTION 'Forbidden: branch_manager cannot query customer rate of another branch'
                USING ERRCODE = '42501';
        END IF;
        v_effective_branch_id := v_my_branch_id;
    ELSE
        v_effective_branch_id := p_branch_id;
    END IF;

    IF p_from_date IS NULL OR p_to_date IS NULL OR p_to_date < p_from_date THEN
        RAISE EXCEPTION 'Invalid date range: p_to_date must be >= p_from_date'
            USING ERRCODE = '22023';
    END IF;

    v_from_ts := (p_from_date::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');
    v_to_ts   := ((p_to_date + 1)::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');

    IF v_effective_branch_id IS NOT NULL THEN
        RETURN QUERY
        WITH per_customer AS (
            SELECT
                a.customer_id,
                COUNT(*)::BIGINT AS completed_cnt
            FROM public.appointments a
            WHERE a.status = 'completed'
              AND a.branch_id = v_effective_branch_id
              AND a.start_time >= v_from_ts
              AND a.start_time < v_to_ts
            GROUP BY a.customer_id
        )
        SELECT
            v_effective_branch_id,
            COUNT(*)::BIGINT AS total_customers,
            COUNT(*) FILTER (WHERE per_customer.completed_cnt >= 2)::BIGINT AS repeat_customers,
            CASE
                WHEN COUNT(*) = 0 THEN 0.00::NUMERIC(5,2)
                ELSE ROUND(
                    (COUNT(*) FILTER (WHERE per_customer.completed_cnt >= 2))::NUMERIC * 100.0
                    / COUNT(*)::NUMERIC,
                    2
                )::NUMERIC(5,2)
            END AS repeat_rate_percent
        FROM per_customer;
    ELSE
        RETURN QUERY
        WITH per_customer AS (
            SELECT
                a.customer_id,
                COUNT(*)::BIGINT AS completed_cnt
            FROM public.appointments a
            WHERE a.status = 'completed'
              AND a.start_time >= v_from_ts
              AND a.start_time < v_to_ts
            GROUP BY a.customer_id
        )
        SELECT
            NULL::BIGINT,
            COUNT(*)::BIGINT AS total_customers,
            COUNT(*) FILTER (WHERE per_customer.completed_cnt >= 2)::BIGINT AS repeat_customers,
            CASE
                WHEN COUNT(*) = 0 THEN 0.00::NUMERIC(5,2)
                ELSE ROUND(
                    (COUNT(*) FILTER (WHERE per_customer.completed_cnt >= 2))::NUMERIC * 100.0
                    / COUNT(*)::NUMERIC,
                    2
                )::NUMERIC(5,2)
            END AS repeat_rate_percent
        FROM per_customer;
    END IF;
END;
$$;

-- ============================================================================
-- 10. GRANTS & REVOKES (LEAST PRIVILEGE ENFORCEMENT)
-- ============================================================================

-- Schema usage
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA extensions TO postgres, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

-- Revoke table privileges first so only explicitly granted actions exist
REVOKE ALL ON public.branches, public.practitioners, public.customers,
    public.services, public.service_price_history, public.staff_profiles,
    public.appointments, public.appointment_items,
    public.payment_transactions, public.status_history
FROM PUBLIC, anon, authenticated;

-- Anon read-only public catalog
GRANT SELECT ON public.branches, public.practitioners, public.services TO anon;

-- Authenticated staff privileges (row scope enforced by RLS & triggers)
GRANT SELECT ON public.branches, public.practitioners, public.customers,
    public.services, public.service_price_history, public.staff_profiles,
    public.appointments, public.appointment_items,
    public.payment_transactions, public.status_history
TO authenticated;

GRANT INSERT, UPDATE ON public.branches, public.practitioners, public.customers,
    public.services, public.staff_profiles, public.appointments
TO authenticated;

GRANT INSERT ON public.appointment_items, public.payment_transactions TO authenticated;

GRANT USAGE, SELECT ON SEQUENCE public.booking_code_seq TO authenticated;

-- Explicit function permissions
REVOKE ALL ON FUNCTION private.current_staff_role() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.current_staff_branch_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_hq_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.current_staff_role(), private.current_staff_branch_id(), private.is_hq_admin() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.trg_services_audit_price() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_appointments_log_status_history() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.get_practitioner_busy_slots(BIGINT, DATE) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_practitioner_busy_slots(BIGINT, DATE) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.create_public_booking(BIGINT, BIGINT, TEXT, TEXT, TEXT, TIMESTAMPTZ, BIGINT[], TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_public_booking(BIGINT, BIGINT, TEXT, TEXT, TEXT, TIMESTAMPTZ, BIGINT[], TEXT) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.record_payment_and_transition(BIGINT, public.payment_transaction_type, BIGINT, TEXT, public.appointment_status, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_payment_and_transition(BIGINT, public.payment_transaction_type, BIGINT, TEXT, public.appointment_status, TEXT, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.cancel_appointment(BIGINT, TEXT, BIGINT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_appointment(BIGINT, TEXT, BIGINT, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_net_revenue(DATE, DATE, BIGINT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_net_revenue(DATE, DATE, BIGINT) TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_top_practitioners(DATE, DATE, BIGINT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_top_practitioners(DATE, DATE, BIGINT, INTEGER) TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_repeat_customer_rate(DATE, DATE, BIGINT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_repeat_customer_rate(DATE, DATE, BIGINT) TO authenticated;
