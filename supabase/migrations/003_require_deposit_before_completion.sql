-- Apply after 002. Preserve all historical payments and status events.
SET LOCAL lock_timeout = '3s';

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

    IF NEW.transaction_type = 'final_payment' THEN
        IF v_appt.status <> 'deposit_paid' THEN
            RAISE EXCEPTION 'Final payment requires deposit_paid' USING ERRCODE = '22023';
        END IF;
        IF v_net_paid <= 0 OR v_net_paid + NEW.amount <> v_appt.total_amount THEN
            RAISE EXCEPTION 'Final payment must settle the outstanding balance'
                USING ERRCODE = '22023';
        END IF;
    ELSIF NEW.transaction_type = 'deposit' AND NEW.amount >= v_appt.total_amount THEN
        RAISE EXCEPTION 'Deposit must be smaller than the appointment total'
            USING ERRCODE = '22023';
    END IF;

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
    --   booked       -> deposit_paid | cancelled
    --   deposit_paid -> completed    | cancelled
    IF OLD.status = 'booked' AND NEW.status NOT IN ('deposit_paid', 'cancelled') THEN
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
            RAISE EXCEPTION 'Deposit balance (%) must be below total_amount (%)',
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
