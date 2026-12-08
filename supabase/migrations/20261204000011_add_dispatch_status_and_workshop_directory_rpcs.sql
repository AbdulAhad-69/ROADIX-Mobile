-- ============================================================================
-- ROADIX Migration 11: Sanitized Dispatch Status & Nearby Workshop Directory RPCs
-- ============================================================================
-- Preserves existing table schemas and strict RLS on `dispatch_offers` and
-- `mechanic_profiles` while allowing:
--   1. The requesting motorist to observe real-time offer state transitions
--      (offered / rejected / timed_out) and remaining offer TTL without
--      exposing mechanic PII or direct `dispatch_offers` row access.
--   2. Authenticated motorists to discover nearby verified workshops without
--      exposing mechanic `profile_id`, `full_name`, or personal `phone`.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_active_dispatch_status(p_request_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_req RECORD;
    v_offer RECORD;
    v_workshop_name TEXT;
    v_has_active_offer BOOLEAN := FALSE;
    v_effective_offer_status TEXT;
    v_remaining_seconds INTEGER := 0;
BEGIN
    IF v_user IS NULL THEN
        RAISE EXCEPTION 'Authentication required.';
    END IF;

    SELECT sr.id, sr.motorist_id, sr.mechanic_id, sr.status, sr.search_radius_km
    INTO v_req
    FROM public.service_requests sr
    WHERE sr.id = p_request_id;

    IF NOT FOUND OR (v_user <> v_req.motorist_id AND NOT public.is_admin()) THEN
        RAISE EXCEPTION 'Service request not found or unauthorized.';
    END IF;

    SELECT o.status::TEXT AS status_text, o.expires_at, o.mechanic_id
    INTO v_offer
    FROM public.dispatch_offers o
    WHERE o.request_id = p_request_id
    ORDER BY o.offered_at DESC
    LIMIT 1;

    IF FOUND THEN
        IF v_offer.status_text = 'offered' AND v_offer.expires_at > now() THEN
            v_has_active_offer := TRUE;
            v_effective_offer_status := 'offered';
            v_remaining_seconds := GREATEST(
                0,
                FLOOR(EXTRACT(EPOCH FROM (v_offer.expires_at - now())))::INTEGER
            );
            SELECT mp.workshop_name
            INTO v_workshop_name
            FROM public.mechanic_profiles mp
            WHERE mp.profile_id = v_offer.mechanic_id;
        ELSIF v_offer.status_text = 'offered' AND v_offer.expires_at <= now() THEN
            v_effective_offer_status := 'timed_out';
        ELSE
            v_effective_offer_status := v_offer.status_text;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'request_status', v_req.status::TEXT,
        'search_radius_km', v_req.search_radius_km,
        'is_assigned', v_req.mechanic_id IS NOT NULL,
        'has_active_offer', v_has_active_offer,
        'latest_offer_status', v_effective_offer_status,
        'workshop_name', v_workshop_name,
        'expires_at', v_offer.expires_at,
        'remaining_seconds', v_remaining_seconds
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.list_nearby_verified_workshops(
    p_lat DOUBLE PRECISION,
    p_lng DOUBLE PRECISION,
    p_radius_meters DOUBLE PRECISION DEFAULT 15000
)
RETURNS TABLE (
    workshop_name TEXT,
    workshop_address TEXT,
    latitude DOUBLE PRECISION,
    longitude DOUBLE PRECISION,
    distance_km DOUBLE PRECISION,
    rating NUMERIC,
    total_rescues INTEGER,
    is_on_duty BOOLEAN,
    specializations TEXT[],
    vehicle_specializations TEXT[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_origin GEOGRAPHY;
    v_radius DOUBLE PRECISION;
BEGIN
    IF v_user IS NULL THEN
        RAISE EXCEPTION 'Authentication required.';
    END IF;

    IF p_lat IS NULL OR p_lng IS NULL
       OR p_lat = 'NaN'::DOUBLE PRECISION OR p_lng = 'NaN'::DOUBLE PRECISION
       OR p_lat < 20.0 OR p_lat > 27.0
       OR p_lng < 88.0 OR p_lng > 93.0 THEN
        RAISE EXCEPTION 'Coordinates are outside supported Bangladesh operational bounds.';
    END IF;

    v_origin := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;
    IF p_radius_meters IS NULL OR p_radius_meters = 'NaN'::DOUBLE PRECISION THEN
        v_radius := 15000;
    ELSE
        v_radius := LEAST(GREATEST(p_radius_meters, 1000), 25000);
    END IF;

    RETURN QUERY
    SELECT
        m.workshop_name,
        m.workshop_address,
        ST_Y(m.current_location::geometry) AS latitude,
        ST_X(m.current_location::geometry) AS longitude,
        ROUND((ST_Distance(m.current_location, v_origin) / 1000.0)::NUMERIC, 2)::DOUBLE PRECISION AS distance_km,
        COALESCE(m.rating, 5.00)::NUMERIC AS rating,
        m.total_rescues,
        m.is_on_duty,
        m.specializations,
        m.vehicle_specializations
    FROM public.mechanic_profiles m
    JOIN public.profiles p ON p.id = m.profile_id
    WHERE p.role = 'mechanic'::public.user_role
      AND p.is_active = TRUE
      AND m.is_verified = TRUE
      AND m.current_location IS NOT NULL
      AND ST_DWithin(m.current_location, v_origin, v_radius)
    ORDER BY m.is_on_duty DESC, ST_Distance(m.current_location, v_origin) ASC
    LIMIT 20;
END;
$$;

REVOKE ALL ON FUNCTION public.get_active_dispatch_status(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.list_nearby_verified_workshops(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_active_dispatch_status(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.list_nearby_verified_workshops(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION) TO authenticated, service_role;
