-- Apply together in one transaction after 001. Abort instead of waiting on busy tables.
SET LOCAL lock_timeout = '3s';

-- Restore the covering columns if a previous benchmark recreated a narrower index.
DO $index$
BEGIN
    IF pg_catalog.to_regclass('public.idx_pt_transacted_inc') IS NOT NULL
       AND pg_catalog.pg_get_indexdef(pg_catalog.to_regclass('public.idx_pt_transacted_inc'))
           NOT LIKE '%INCLUDE (branch_id, transaction_type, amount)' THEN
        DROP INDEX public.idx_pt_transacted_inc;
    END IF;
END;
$index$;

CREATE INDEX IF NOT EXISTS idx_pt_transacted_inc
    ON public.payment_transactions (transacted_at)
    INCLUDE (branch_id, transaction_type, amount);

-- One optional deposit and one settlement per appointment. Multiple partial
-- refunds are possible, but retrying a transaction reference must fail.
CREATE UNIQUE INDEX uq_payment_charge
    ON public.payment_transactions (appointment_id, transaction_type)
    WHERE transaction_type IN ('deposit', 'final_payment');
CREATE UNIQUE INDEX uq_payment_reference
    ON public.payment_transactions (appointment_id, btrim(reference_code))
    WHERE reference_code IS NOT NULL AND btrim(reference_code) <> '';

-- Authenticated clients must use the atomic RPCs, including HQ users.
-- Notes are the only directly editable appointment field.
REVOKE INSERT ON public.appointments, public.appointment_items,
    public.payment_transactions FROM authenticated;
REVOKE UPDATE ON public.appointments FROM authenticated;
GRANT UPDATE (notes) ON public.appointments TO authenticated;
REVOKE ALL ON SEQUENCE public.booking_code_seq FROM PUBLIC, anon, authenticated;
DROP POLICY appointments_hq_insert ON public.appointments;
DROP POLICY appointment_items_hq_insert ON public.appointment_items;
DROP POLICY pt_staff_insert ON public.payment_transactions;

-- A customer can be shared by several branches.
ALTER POLICY customers_staff_update ON public.customers
    USING ((SELECT private.is_hq_admin()))
    WITH CHECK ((SELECT private.is_hq_admin()));

-- Historical imports should log the deposit time, not the import time.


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
                    WHEN NEW.status = 'deposit_paid' THEN (
                        SELECT pt.transacted_at
                        FROM public.payment_transactions pt
                        WHERE pt.appointment_id = NEW.id AND pt.transaction_type = 'deposit'
                    )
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
    IF auth.uid() IS NOT NULL AND NOT private.is_hq_admin() AND NOT EXISTS (
        SELECT 1 FROM public.practitioners p
        WHERE p.id = p_practitioner_id AND p.branch_id = private.current_staff_branch_id()
    ) THEN
        RAISE EXCEPTION 'Forbidden: practitioner outside assigned branch' USING ERRCODE = '42501';
    END IF;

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

    IF auth.uid() IS NOT NULL AND (
        NOT v_is_staff OR (NOT private.is_hq_admin()
            AND p_branch_id IS DISTINCT FROM private.current_staff_branch_id())
    ) THEN
        RAISE EXCEPTION 'Forbidden: active staff in requested branch required' USING ERRCODE = '42501';
    END IF;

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

    SELECT b.id, b.timezone, b.open_time, b.close_time, b.is_active
    INTO v_branch
    FROM public.branches b
    WHERE b.id = p_branch_id FOR SHARE;

    IF NOT FOUND OR v_branch.is_active = FALSE THEN
        RAISE EXCEPTION 'Branch % is not found or inactive', p_branch_id
            USING ERRCODE = '22023';
    END IF;

    SELECT p.id, p.branch_id, p.work_start_time, p.work_end_time, p.working_days, p.is_active
    INTO v_prac
    FROM public.practitioners p
    -- Serialize concurrent inserts per practitioner to prevent GiST deadlocks.
    -- The exclusion constraint still decides whether intervals conflict.
    WHERE p.id = p_practitioner_id FOR NO KEY UPDATE;

    IF NOT FOUND OR v_prac.is_active = FALSE THEN
        RAISE EXCEPTION 'Practitioner % is not found or inactive', p_practitioner_id
            USING ERRCODE = '22023';
    END IF;

    IF v_prac.branch_id <> p_branch_id THEN
        RAISE EXCEPTION 'Practitioner % does not belong to branch %', p_practitioner_id, p_branch_id
            USING ERRCODE = '22023';
    END IF;

    v_requested_count := pg_catalog.cardinality(p_service_ids);
    -- Keep the aggregate and item trigger on the same catalog version.
    PERFORM s.id FROM public.services s
    WHERE s.id = ANY(p_service_ids) ORDER BY s.id FOR SHARE;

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

    v_end_time := p_start_time + pg_catalog.make_interval(mins => v_total_duration);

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

    v_phone := public.normalize_vn_phone(p_customer_phone);

    INSERT INTO public.customers AS c (phone_normalized, full_name, email)
    VALUES (
        v_phone,
        pg_catalog.btrim(p_customer_name),
        NULLIF(pg_catalog.btrim(COALESCE(p_customer_email, '')), '')
    )
    ON CONFLICT (phone_normalized) DO NOTHING
    RETURNING c.id INTO v_customer_id;

    IF NOT FOUND THEN
        SELECT c.id INTO STRICT v_customer_id
        FROM public.customers c WHERE c.phone_normalized = v_phone FOR SHARE;

        -- A manager must not attach a foreign customer by guessing their phone.
        IF private.current_staff_role() = 'branch_manager' AND NOT EXISTS (
            SELECT 1 FROM public.appointments a
            WHERE a.customer_id = v_customer_id AND a.branch_id = p_branch_id
        ) THEN
            RAISE EXCEPTION 'Forbidden: customer outside assigned branch' USING ERRCODE = '42501';
        END IF;
    END IF;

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

-- These two RPCs now own the write privilege. Each checks active staff
-- membership and restricts the locked row to the permitted branch.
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
SECURITY DEFINER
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
      AND (v_role = 'hq_admin' OR a.branch_id = v_my_branch_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Appointment % not found or not accessible', p_appointment_id
            USING ERRCODE = '42501';
    END IF;

    IF v_role = 'branch_manager' AND v_appt.branch_id <> v_my_branch_id THEN
        RAISE EXCEPTION 'Forbidden: branch_manager cannot operate on another branch'
            USING ERRCODE = '42501';
    END IF;

    -- Derive the matching transition if the caller omitted it.
    IF p_transaction_type = 'deposit' THEN
        p_target_status := COALESCE(p_target_status, 'deposit_paid');
        IF p_target_status <> 'deposit_paid' THEN
            RAISE EXCEPTION 'Deposit requires deposit_paid' USING ERRCODE = '22023';
        END IF;
    ELSIF p_transaction_type = 'final_payment' THEN
        p_target_status := COALESCE(p_target_status, 'completed');
        IF p_target_status <> 'completed' THEN
            RAISE EXCEPTION 'Settlement requires completed' USING ERRCODE = '22023';
        END IF;
    ELSIF p_transaction_type = 'refund' THEN
        p_target_status := COALESCE(p_target_status, 'cancelled');
        IF p_target_status <> 'cancelled' THEN
            RAISE EXCEPTION 'Refund requires cancellation' USING ERRCODE = '22023';
        END IF;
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
SECURITY DEFINER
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

    IF p_refund_amount IS NULL OR p_refund_amount < 0 THEN
        RAISE EXCEPTION 'p_refund_amount cannot be negative' USING ERRCODE = '22023';
    END IF;

    SELECT a.id, a.branch_id, a.status
    INTO v_appt
    FROM public.appointments a
    WHERE a.id = p_appointment_id
      AND (v_role = 'hq_admin' OR a.branch_id = v_my_branch_id)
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

REVOKE EXECUTE ON FUNCTION public.record_payment_and_transition(
    BIGINT, public.payment_transaction_type, BIGINT, TEXT, public.appointment_status, TEXT, TEXT
), public.cancel_appointment(BIGINT, TEXT, BIGINT, TEXT) FROM PUBLIC, anon;

-- Keep immutable import timestamps available alongside business event times.
CREATE VIEW public.status_timeline WITH (security_invoker = true) AS
SELECT h.*, coalesce(t.transacted_at, h.changed_at) AS effective_at
FROM public.status_history h
LEFT JOIN public.payment_transactions t
  ON h.new_status = 'deposit_paid' AND t.transaction_type = 'deposit'
 AND t.appointment_id = h.appointment_id AND t.branch_id = h.branch_id;
REVOKE ALL ON public.status_timeline FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.status_timeline TO authenticated;
