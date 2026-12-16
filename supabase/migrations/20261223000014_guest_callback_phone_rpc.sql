-- Stage 10.1: Guest SOS callback_phone support and anonymous profiles.phone guard
-- Additive migration preserving all Migration 13 security invariants.
-- Do NOT store unverified guest callback numbers in public.profiles.phone
-- (which has a UNIQUE constraint `profiles_phone_key`); store them strictly in
-- public.service_requests.callback_phone instead.

-- Ensure column exists on fresh migration replays (already present on remote DB).
ALTER TABLE public.service_requests
    ADD COLUMN IF NOT EXISTS callback_phone TEXT;

-- 1. Replace 9-arg create_service_request with backward-compatible 10-arg signature
--    accepting optional p_callback_phone (DEFAULT NULL).
DROP FUNCTION IF EXISTS public.create_service_request(
    DOUBLE PRECISION,
    DOUBLE PRECISION,
    TEXT,
    JSONB,
    TEXT,
    TEXT[],
    TEXT,
    TEXT[],
    BOOLEAN
);

CREATE OR REPLACE FUNCTION public.create_service_request(
    p_breakdown_lat DOUBLE PRECISION,
    p_breakdown_lng DOUBLE PRECISION,
    p_breakdown_address TEXT,
    p_vehicle_snapshot JSONB,
    p_fault_type TEXT,
    p_symptoms TEXT[],
    p_diagnostic_notes TEXT,
    p_photo_urls TEXT[],
    p_is_high_priority BOOLEAN,
    p_callback_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_user UUID := auth.uid();
    v_request_id UUID;
    v_request_code TEXT;
    v_location GEOGRAPHY;
    v_attempts INTEGER := 0;
    v_recent_guest_count INTEGER;
    v_callback_phone TEXT;
    v_callback_digits TEXT;
BEGIN
    IF v_user IS NULL OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active authentication session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user
          AND p.role = 'motorist'::public.user_role
          AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active motorist accounts can create roadside service requests.';
    END IF;

    -- Validate and normalize optional callback phone before mutating state
    v_callback_phone := NULLIF(btrim(p_callback_phone), '');
    IF v_callback_phone IS NOT NULL THEN
        IF length(v_callback_phone) > 20 OR v_callback_phone !~ '^[+0-9][0-9[:space:]()-]{8,19}$' THEN
            RAISE EXCEPTION 'Invalid callback phone number format.';
        END IF;
        v_callback_digits := regexp_replace(v_callback_phone, '\D', '', 'g');
        IF length(v_callback_digits) < 10 OR length(v_callback_digits) > 15 THEN
            RAISE EXCEPTION 'Invalid callback phone number length.';
        END IF;
    END IF;

    -- Serialize concurrent creation per motorist to enforce active-request cap cleanly
    PERFORM pg_advisory_xact_lock(hashtext('roadix_create_sr:' || v_user::TEXT));

    IF EXISTS (
        SELECT 1 FROM public.service_requests sr
        WHERE sr.motorist_id = v_user
          AND sr.status NOT IN ('completed', 'cancelled')
    ) THEN
        RAISE EXCEPTION 'You already have an active roadside assistance request in progress.';
    END IF;

    -- Abuse guard for anonymous guests: allows initial emergency + 2 retries within 1 hour
    IF public.is_anonymous_user() THEN
        SELECT count(*)
        INTO v_recent_guest_count
        FROM public.service_requests sr
        WHERE sr.motorist_id = v_user
          AND sr.created_at >= now() - INTERVAL '1 hour';

        IF v_recent_guest_count >= 3 THEN
            RAISE EXCEPTION 'Guest emergency request limit reached (maximum 3 requests per hour). Please sign in or call 999 for immediate danger.';
        END IF;
    END IF;

    IF p_breakdown_lat IS NULL OR p_breakdown_lng IS NULL THEN
        RAISE EXCEPTION 'Breakdown coordinates are required.';
    END IF;

    IF p_breakdown_lat < 20.0 OR p_breakdown_lat > 27.0
       OR p_breakdown_lng < 88.0 OR p_breakdown_lng > 93.0 THEN
        RAISE EXCEPTION 'Coordinates are outside the supported Bangladesh operational bounds.';
    END IF;

    IF p_fault_type IS NULL OR btrim(p_fault_type) = '' THEN
        RAISE EXCEPTION 'Fault type is required.';
    END IF;

    PERFORM public.roadix_vehicle_type_from_snapshot(p_vehicle_snapshot);

    v_location := ST_SetSRID(ST_MakePoint(p_breakdown_lng, p_breakdown_lat), 4326)::geography;

    LOOP
        v_attempts := v_attempts + 1;
        v_request_code := 'RDX-' || to_char(now(), 'YYYYMMDD') || '-' ||
                          upper(substring(replace(gen_random_uuid()::text, '-', '') FROM 1 FOR 6));

        BEGIN
            INSERT INTO public.service_requests (
                request_code, motorist_id, status, breakdown_location,
                breakdown_address, vehicle_snapshot, fault_type, symptoms,
                diagnostic_notes, photo_urls, is_high_priority, search_radius_km,
                callback_phone, created_at, updated_at
            )
            VALUES (
                v_request_code, v_user, 'searching', v_location,
                COALESCE(p_breakdown_address, 'Dhaka Roadside Position'),
                p_vehicle_snapshot, p_fault_type, COALESCE(p_symptoms, '{}'),
                p_diagnostic_notes, COALESCE(p_photo_urls, '{}'),
                COALESCE(p_is_high_priority, FALSE), 5.00,
                v_callback_phone, now(), now()
            )
            RETURNING id INTO v_request_id;

            EXIT;
        EXCEPTION
            WHEN unique_violation THEN
                IF v_attempts > 5 THEN
                    RAISE EXCEPTION 'Could not generate unique request code after 5 attempts.';
                END IF;
        END;
    END LOOP;

    RETURN jsonb_build_object(
        'id', v_request_id,
        'request_code', v_request_code,
        'status', 'searching',
        'search_radius_km', 5.00
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.create_service_request(
    DOUBLE PRECISION,
    DOUBLE PRECISION,
    TEXT,
    JSONB,
    TEXT,
    TEXT[],
    TEXT,
    TEXT[],
    BOOLEAN,
    TEXT
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_service_request(
    DOUBLE PRECISION,
    DOUBLE PRECISION,
    TEXT,
    JSONB,
    TEXT,
    TEXT[],
    TEXT,
    TEXT[],
    BOOLEAN,
    TEXT
) TO authenticated, service_role;

-- 2. Make submitted callback_phone immutable after request creation
CREATE OR REPLACE FUNCTION public.check_service_request_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_user UUID := auth.uid();
    v_is_internal BOOLEAN := (current_user = 'postgres' OR auth.role() = 'service_role');
BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.request_code IS DISTINCT FROM OLD.request_code
       OR NEW.motorist_id IS DISTINCT FROM OLD.motorist_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.breakdown_location IS DISTINCT FROM OLD.breakdown_location
       OR NEW.breakdown_address IS DISTINCT FROM OLD.breakdown_address
       OR NEW.vehicle_snapshot IS DISTINCT FROM OLD.vehicle_snapshot
       OR NEW.fault_type IS DISTINCT FROM OLD.fault_type
       OR NEW.symptoms IS DISTINCT FROM OLD.symptoms
       OR NEW.diagnostic_notes IS DISTINCT FROM OLD.diagnostic_notes
       OR NEW.photo_urls IS DISTINCT FROM OLD.photo_urls
       OR NEW.is_high_priority IS DISTINCT FROM OLD.is_high_priority
       OR NEW.callback_phone IS DISTINCT FROM OLD.callback_phone THEN
        RAISE EXCEPTION 'Submitted service-request details are immutable.';
    END IF;

    IF NEW.search_radius_km IS DISTINCT FROM OLD.search_radius_km THEN
        IF NOT v_is_internal
           OR NEW.search_radius_km NOT IN (5.00, 7.50, 10.00, 12.50, 15.00)
           OR NEW.search_radius_km <= OLD.search_radius_km
           OR NEW.search_radius_km - OLD.search_radius_km > 2.50 THEN
            RAISE EXCEPTION 'Search radius may only expand by one approved 2.5 km step through expansion RPC.';
        END IF;
    END IF;

    IF NEW.mechanic_id IS DISTINCT FROM OLD.mechanic_id THEN
        IF NOT v_is_internal THEN
            RAISE EXCEPTION 'Mechanic assignment may only change through dispatch acceptance or admin override.';
        END IF;
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF v_is_internal THEN
            -- Trusted SECURITY DEFINER RPCs (`postgres`) and payment IPN (`service_role`).
            IF NEW.status = 'assigned' THEN
                NEW.assigned_at := COALESCE(NEW.assigned_at, now());
            ELSIF NEW.status = 'completed' THEN
                NEW.completed_at := COALESCE(NEW.completed_at, now());
            ELSIF NEW.status = 'cancelled' THEN
                NEW.cancelled_at := COALESCE(NEW.cancelled_at, now());
            END IF;
        ELSE
            IF NOT public.is_active_session() THEN
                RAISE EXCEPTION 'Active session required to update service request status.';
            END IF;

            IF v_user = OLD.motorist_id THEN
                IF NEW.status = 'cancelled' AND OLD.status IN ('created', 'searching', 'assigned') THEN
                    NEW.cancelled_at := COALESCE(NEW.cancelled_at, now());
                ELSE
                    RAISE EXCEPTION 'Motorist cannot perform this service-request status transition (% -> %).', OLD.status, NEW.status;
                END IF;

            ELSIF v_user = OLD.mechanic_id AND NOT public.is_anonymous_user() THEN
                IF (OLD.status = 'assigned' AND NEW.status = 'en_route')
                   OR (OLD.status = 'en_route' AND NEW.status = 'arrived')
                   OR (OLD.status = 'arrived' AND NEW.status = 'diagnosing') THEN
                    IF NEW.status = 'arrived' THEN
                        NEW.arrived_at := COALESCE(OLD.arrived_at, now());
                    END IF;
                ELSIF OLD.status = 'diagnosing' AND NEW.status = 'servicing' THEN
                    IF NOT EXISTS (
                        SELECT 1 FROM public.quotations q
                        WHERE q.request_id = NEW.id AND q.status = 'accepted'
                    ) THEN
                        RAISE EXCEPTION 'QUOTE_APPROVAL_REQUIRED: Motorist must approve quotation before servicing.';
                    END IF;
                ELSIF OLD.status = 'servicing' AND NEW.status = 'completed' THEN
                    IF NOT EXISTS (
                        SELECT 1 FROM public.quotations q
                        WHERE q.request_id = NEW.id AND q.status = 'accepted'
                    ) THEN
                        RAISE EXCEPTION 'QUOTE_APPROVAL_REQUIRED: Accepted quotation required before completing service.';
                    END IF;
                    NEW.completed_at := COALESCE(OLD.completed_at, now());
                ELSE
                    RAISE EXCEPTION 'Mechanic cannot perform this service-request status transition (% -> %).', OLD.status, NEW.status;
                END IF;
            ELSE
                RAISE EXCEPTION 'Unauthorized service-request status transition.';
            END IF;
        END IF;
    END IF;

    IF (NEW.cancellation_reason IS DISTINCT FROM OLD.cancellation_reason
        OR NEW.cancelled_at IS DISTINCT FROM OLD.cancelled_at)
       AND NEW.status <> 'cancelled' THEN
        RAISE EXCEPTION 'Cancellation metadata can only be changed when cancelling a request.';
    END IF;

    NEW.updated_at := now();
    RETURN NEW;
END;
$function$;

-- 3. Block anonymous guest sessions from reserving or overwriting profiles.phone
DROP POLICY IF EXISTS profiles_insert_own ON public.profiles;
CREATE POLICY profiles_insert_own ON public.profiles
    FOR INSERT
    WITH CHECK (
        id = (SELECT auth.uid())
        AND (user_id IS NULL OR user_id = (SELECT auth.uid()))
        AND role = 'motorist'::public.user_role
        AND COALESCE(is_nid_verified, FALSE) = FALSE
        AND is_active = TRUE
        AND ((NOT public.is_anonymous_user()) OR (phone IS NULL AND avatar_url IS NULL))
    );

DROP POLICY IF EXISTS profiles_update_own_or_admin ON public.profiles;
CREATE POLICY profiles_update_own_or_admin ON public.profiles
    FOR UPDATE
    USING (
        ((id = (SELECT auth.uid())) AND public.is_active_session())
        OR public.is_admin_mfa()
    )
    WITH CHECK (
        (
            (id = (SELECT auth.uid()))
            AND public.is_active_session()
            AND ((NOT public.is_anonymous_user()) OR (phone IS NULL AND avatar_url IS NULL))
        )
        OR public.is_admin_mfa()
    );
