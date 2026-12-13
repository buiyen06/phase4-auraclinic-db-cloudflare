-- Allow exact-phone booking without giving the receiving branch profile access.
SET LOCAL lock_timeout = '3s';

-- A local appointment must not grant access to the name/email/phone originally
-- supplied at another branch. Only return a boolean for the current staff user.
CREATE FUNCTION private.owns_customer_origin(p_customer bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
    SELECT COALESCE((
        SELECT a.branch_id FROM public.appointments a
        WHERE a.customer_id = p_customer ORDER BY a.id LIMIT 1
    ) = private.current_staff_branch_id(), false);
$$;
REVOKE ALL ON FUNCTION private.owns_customer_origin(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.owns_customer_origin(bigint) TO authenticated;

ALTER POLICY customers_staff_select ON public.customers USING (
    (SELECT private.is_hq_admin())
    OR ((SELECT private.current_staff_role()) = 'branch_manager'
        AND private.owns_customer_origin(id))
);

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
