-- ============================================================================
-- ROADIX Migration 12: Private Verification Docs, Rejection Reason & Role Guard
-- ============================================================================
-- 1. Adds additive columns `trade_license_url` (private Storage path) and
--    `rejection_reason` to `public.mechanic_verifications`, preserving existing rows.
-- 2. Removes direct client INSERT/UPDATE/DELETE grants and policies on
--    `public.mechanic_verifications`; keeps SELECT isolated to owner or admin.
-- 3. Updates `protect_profile_privileged_fields` and `protect_mechanic_privileged_fields`
--    to `SECURITY INVOKER`, removing custom GUC bypasses in favor of unforgeable
--    `current_user = 'postgres'` execution-identity checks.
-- 4. Updates `submit_mechanic_verification` to enforce active mechanic/admin role,
--    10-17 digit numeric NID validation, private `<auth.uid()>/...` folder &
--    real `storage.objects` existence/ownership checks in `mechanic-verifications`,
--    distinct documents, and clean revocation of prior active verification/duty.
-- 5. Updates `review_mechanic_verification` to lock/verify target record + valid
--    active mechanic, block approval unless all required documents exist in
--    private storage, persist `rejection_reason`, and enforce ordered atomic updates.
-- 6. Restricts `list_nearby_verified_workshops` to active `motorist` and
--    `admin` callers (plus `service_role`), blocking mechanic enumeration.
-- ============================================================================

-- 1. Additive schema columns on `public.mechanic_verifications`
ALTER TABLE public.mechanic_verifications
    ADD COLUMN IF NOT EXISTS trade_license_url TEXT,
    ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

-- Enforce RLS and remove direct client INSERT/UPDATE/DELETE policies & grants
-- because `submit_mechanic_verification` (SECURITY DEFINER) handles all submissions.
ALTER TABLE public.mechanic_verifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS mechanic_verifications_insert_owner ON public.mechanic_verifications;
DROP POLICY IF EXISTS mechanic_verifications_update_owner ON public.mechanic_verifications;
DROP POLICY IF EXISTS mechanic_verifications_delete_owner_admin ON public.mechanic_verifications;
DROP POLICY IF EXISTS mechanic_verifications_select_owner_admin ON public.mechanic_verifications;

CREATE POLICY mechanic_verifications_select_owner_admin
    ON public.mechanic_verifications
    FOR SELECT
    TO authenticated
    USING (
        profile_id = (SELECT auth.uid())
        OR public.is_admin()
    );

REVOKE ALL ON TABLE public.mechanic_verifications FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.mechanic_verifications TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.mechanic_verifications TO service_role;

-- 2. Harden trigger as `SECURITY INVOKER` and restrict `is_nid_verified = FALSE`
--    downgrades to internal `postgres`-owned SECURITY DEFINER RPC execution only.
CREATE OR REPLACE FUNCTION public.protect_profile_privileged_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF NOT public.is_admin() THEN
        IF NEW.role IS DISTINCT FROM OLD.role THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot change profile role.';
        END IF;
        IF NEW.id IS DISTINCT FROM OLD.id THEN
            RAISE EXCEPTION 'Unauthorized: Profile ID cannot be modified.';
        END IF;
        IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
            RAISE EXCEPTION 'Unauthorized: User ID cannot be modified.';
        END IF;
        IF NEW.is_nid_verified IS DISTINCT FROM OLD.is_nid_verified
           AND NOT (
               NEW.is_nid_verified = FALSE
               AND current_user = 'postgres'
           ) THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot alter NID verification status.';
        END IF;
        IF NEW.is_active IS DISTINCT FROM OLD.is_active THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot alter account active status.';
        END IF;
        IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
            RAISE EXCEPTION 'Unauthorized: Created timestamp cannot be modified.';
        END IF;
    END IF;
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.protect_profile_privileged_fields() FROM PUBLIC, anon, authenticated;

-- 2b. Harden `mechanic_profiles` trigger identically (`SECURITY INVOKER` + `current_user = 'postgres'`)
CREATE OR REPLACE FUNCTION public.protect_mechanic_privileged_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF public.is_admin()
       OR current_user = 'postgres' THEN
        RETURN NEW;
    END IF;

    IF NEW.profile_id IS DISTINCT FROM OLD.profile_id THEN
        RAISE EXCEPTION 'Unauthorized: mechanic profile ID cannot change.';
    END IF;
    IF NEW.is_verified IS DISTINCT FROM OLD.is_verified THEN
        RAISE EXCEPTION 'Unauthorized: only administrators can alter mechanic verification status.';
    END IF;
    IF NEW.rating IS DISTINCT FROM OLD.rating OR NEW.total_rescues IS DISTINCT FROM OLD.total_rescues THEN
        RAISE EXCEPTION 'Unauthorized: mechanic trust metrics are server-managed.';
    END IF;
    IF NEW.is_on_duty = TRUE AND COALESCE(NEW.is_verified, FALSE) = FALSE THEN
        RAISE EXCEPTION 'Verified NID and trade license approval are required before going on duty.';
    END IF;

    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.protect_mechanic_privileged_fields() FROM PUBLIC, anon, authenticated;

-- 3. Replace 4-arg RPC signature cleanly with hardened 5-arg RPC
DROP FUNCTION IF EXISTS public.submit_mechanic_verification(TEXT, TEXT, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.submit_mechanic_verification(TEXT, TEXT, TEXT, TEXT, TEXT);

CREATE OR REPLACE FUNCTION public.submit_mechanic_verification(
    p_nid_number TEXT,
    p_trade_license_number TEXT,
    p_nid_front_url TEXT DEFAULT NULL,
    p_nid_back_url TEXT DEFAULT NULL,
    p_trade_license_url TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, storage, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_nid TEXT := btrim(COALESCE(p_nid_number, ''));
    v_trade TEXT := btrim(COALESCE(p_trade_license_number, ''));
    v_front TEXT := NULLIF(btrim(COALESCE(p_nid_front_url, '')), '');
    v_back TEXT := NULLIF(btrim(COALESCE(p_nid_back_url, '')), '');
    v_license TEXT := NULLIF(btrim(COALESCE(p_trade_license_url, '')), '');
    v_existing public.mechanic_verifications%ROWTYPE;
    v_has_existing BOOLEAN := FALSE;
    v_final_front TEXT;
    v_final_back TEXT;
    v_final_license TEXT;
    v_path TEXT;
    v_id UUID;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = v_uid
          AND p.role IN ('mechanic'::public.user_role, 'admin'::public.user_role)
          AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active technician accounts can submit workshop verification.';
    END IF;

    IF v_nid !~ '^\d{10,17}$' THEN
        RAISE EXCEPTION 'Valid 10 to 17 digit numeric National ID number is required.';
    END IF;

    IF length(v_trade) < 4 THEN
        RAISE EXCEPTION 'Valid workshop trade license number is required.';
    END IF;

    SELECT mv.*
    INTO v_existing
    FROM public.mechanic_verifications mv
    WHERE mv.profile_id = v_uid
    FOR UPDATE;
    v_has_existing := FOUND;

    -- Changing identification numbers must not reuse outdated documents
    IF v_has_existing THEN
        IF btrim(COALESCE(v_existing.nid_number, '')) IS DISTINCT FROM v_nid THEN
            IF v_front IS NULL OR v_back IS NULL THEN
                RAISE EXCEPTION 'Changing your National ID number requires uploading fresh NID front and back documents.';
            END IF;
            IF v_front IS NOT DISTINCT FROM v_existing.nid_front_url
               OR v_back IS NOT DISTINCT FROM v_existing.nid_back_url THEN
                RAISE EXCEPTION 'Changing your National ID number cannot reuse previously submitted NID documents.';
            END IF;
        END IF;

        IF btrim(COALESCE(v_existing.trade_license_number, '')) IS DISTINCT FROM v_trade THEN
            IF v_license IS NULL THEN
                RAISE EXCEPTION 'Changing your trade license number requires uploading a fresh trade license document.';
            END IF;
            IF v_license IS NOT DISTINCT FROM v_existing.trade_license_url THEN
                RAISE EXCEPTION 'Changing your trade license number cannot reuse a previously submitted trade license document.';
            END IF;
        END IF;
    END IF;

    v_final_front := COALESCE(v_front, v_existing.nid_front_url);
    v_final_back := COALESCE(v_back, v_existing.nid_back_url);
    v_final_license := COALESCE(v_license, v_existing.trade_license_url);

    IF v_final_front IS NULL OR v_final_back IS NULL OR v_final_license IS NULL THEN
        RAISE EXCEPTION 'NID front, NID back, and trade license documents are all required.';
    END IF;

    IF v_final_front = v_final_back
       OR v_final_front = v_final_license
       OR v_final_back = v_final_license THEN
        RAISE EXCEPTION 'Distinct documents are required for NID front, NID back, and trade license.';
    END IF;

    -- Validate every final document path against caller's folder and `storage.objects`
    FOREACH v_path IN ARRAY ARRAY[v_final_front, v_final_back, v_final_license]
    LOOP
        IF v_path ~* '^https?://'
           OR left(v_path, 1) = '/'
           OR position('..' IN v_path) > 0
           OR position('\' IN v_path) > 0
           OR v_path NOT LIKE (v_uid::TEXT || '/%')
           OR (storage.foldername(v_path))[1] IS DISTINCT FROM v_uid::TEXT THEN
            RAISE EXCEPTION 'Verification document must be a private storage path inside your account folder.';
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM storage.objects o
            WHERE o.bucket_id = 'mechanic-verifications'
              AND o.name = v_path
              AND (storage.foldername(o.name))[1] = v_uid::TEXT
              AND (o.owner = v_uid OR o.owner_id = v_uid::TEXT)
              AND o.is_delete_marker = FALSE
              AND o.archived_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Uploaded verification document (%) was not found in private storage.', v_path;
        END IF;
    END LOOP;

    INSERT INTO public.mechanic_verifications (
        profile_id, nid_number, trade_license_number, nid_front_url, nid_back_url, trade_license_url
    )
    VALUES (
        v_uid, v_nid, v_trade, v_final_front, v_final_back, v_final_license
    )
    ON CONFLICT (profile_id) DO UPDATE SET
        nid_number = EXCLUDED.nid_number,
        trade_license_number = EXCLUDED.trade_license_number,
        nid_front_url = COALESCE(EXCLUDED.nid_front_url, public.mechanic_verifications.nid_front_url),
        nid_back_url = COALESCE(EXCLUDED.nid_back_url, public.mechanic_verifications.nid_back_url),
        trade_license_url = COALESCE(EXCLUDED.trade_license_url, public.mechanic_verifications.trade_license_url),
        verified_at = NULL,
        verified_by = NULL,
        rejection_reason = NULL,
        updated_at = now()
    RETURNING profile_id INTO v_id;

    -- Resubmission must immediately revoke active verified & on-duty state
    UPDATE public.mechanic_profiles
    SET is_verified = FALSE,
        is_on_duty = FALSE,
        updated_at = now()
    WHERE profile_id = v_uid
      AND (is_verified = TRUE OR is_on_duty = TRUE);

    UPDATE public.profiles
    SET is_nid_verified = FALSE,
        updated_at = now()
    WHERE id = v_uid
      AND is_nid_verified = TRUE;

    RETURN jsonb_build_object(
        'verification_id', v_id,
        'status', 'pending_review'
    );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_mechanic_verification(TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_mechanic_verification(TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;

-- 4. Hardened admin review RPC with target, document & atomic update checks
CREATE OR REPLACE FUNCTION public.review_mechanic_verification(
    p_mechanic_id UUID,
    p_approved BOOLEAN,
    p_reason TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, storage, pg_temp
AS $$
DECLARE
    v_admin UUID := auth.uid();
    v_verif public.mechanic_verifications%ROWTYPE;
    v_updated_rows INTEGER;
BEGIN
    IF v_admin IS NULL OR NOT public.is_admin() THEN
        RAISE EXCEPTION 'Only administrators can review mechanic verification.';
    END IF;
    IF p_mechanic_id IS NULL THEN
        RAISE EXCEPTION 'Target mechanic ID is required.';
    END IF;
    IF p_approved IS NULL OR p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION 'Approval decision and review reason are required.';
    END IF;

    -- Confirm the target account is an active mechanic with a workshop profile
    IF NOT EXISTS (
        SELECT 1
        FROM public.profiles p
        JOIN public.mechanic_profiles mp ON mp.profile_id = p.id
        WHERE p.id = p_mechanic_id
          AND p.role = 'mechanic'::public.user_role
          AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Target account is not an active mechanic workshop profile.';
    END IF;

    -- Lock and verify target verification record exists before approving or rejecting
    SELECT mv.*
    INTO v_verif
    FROM public.mechanic_verifications mv
    WHERE mv.profile_id = p_mechanic_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Verification record not found for mechanic %.', p_mechanic_id;
    END IF;

    -- Prevent approval unless all required KYC fields & private Storage objects exist
    IF p_approved THEN
        IF COALESCE(btrim(v_verif.nid_number), '') !~ '^\d{10,17}$' THEN
            RAISE EXCEPTION 'Cannot approve verification: valid 10 to 17 digit National ID number is missing.';
        END IF;
        IF length(COALESCE(btrim(v_verif.trade_license_number), '')) < 4 THEN
            RAISE EXCEPTION 'Cannot approve verification: valid trade license number is missing.';
        END IF;
        IF NULLIF(btrim(COALESCE(v_verif.nid_front_url, '')), '') IS NULL
           OR NULLIF(btrim(COALESCE(v_verif.nid_back_url, '')), '') IS NULL
           OR NULLIF(btrim(COALESCE(v_verif.trade_license_url, '')), '') IS NULL THEN
            RAISE EXCEPTION 'Cannot approve verification: NID front, NID back, and trade license documents are required.';
        END IF;
        IF v_verif.nid_front_url = v_verif.nid_back_url
           OR v_verif.nid_front_url = v_verif.trade_license_url
           OR v_verif.nid_back_url = v_verif.trade_license_url THEN
            RAISE EXCEPTION 'Cannot approve verification: distinct documents are required for each verification slot.';
        END IF;

        IF (
            SELECT COUNT(DISTINCT o.name)
            FROM storage.objects o
            WHERE o.bucket_id = 'mechanic-verifications'
              AND o.name IN (v_verif.nid_front_url, v_verif.nid_back_url, v_verif.trade_license_url)
              AND (storage.foldername(o.name))[1] = p_mechanic_id::TEXT
              AND (o.owner = p_mechanic_id OR o.owner_id = p_mechanic_id::TEXT)
              AND o.is_delete_marker = FALSE
              AND o.archived_at IS NULL
        ) <> 3 THEN
            RAISE EXCEPTION 'Cannot approve verification: one or more required verification documents are missing from private storage.';
        END IF;
    END IF;

    -- Update verification record FIRST; abort before touching profiles/mechanic_profiles if it fails
    UPDATE public.mechanic_verifications
    SET verified_at = CASE WHEN p_approved THEN now() ELSE NULL END,
        verified_by = v_admin,
        rejection_reason = CASE WHEN p_approved THEN NULL ELSE btrim(p_reason) END,
        updated_at = now()
    WHERE profile_id = p_mechanic_id;

    GET DIAGNOSTICS v_updated_rows = ROW_COUNT;
    IF v_updated_rows <> 1 THEN
        RAISE EXCEPTION 'Verification record update failed.';
    END IF;

    UPDATE public.mechanic_profiles
    SET is_verified = p_approved,
        is_on_duty = CASE WHEN p_approved THEN is_on_duty ELSE FALSE END,
        updated_at = now()
    WHERE profile_id = p_mechanic_id;

    GET DIAGNOSTICS v_updated_rows = ROW_COUNT;
    IF v_updated_rows <> 1 THEN
        RAISE EXCEPTION 'Mechanic profile verification update failed.';
    END IF;

    UPDATE public.profiles
    SET is_nid_verified = p_approved,
        updated_at = now()
    WHERE id = p_mechanic_id;

    GET DIAGNOSTICS v_updated_rows = ROW_COUNT;
    IF v_updated_rows <> 1 THEN
        RAISE EXCEPTION 'User profile NID verification update failed.';
    END IF;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        v_admin,
        'REVIEW_MECHANIC_VERIFICATION',
        'mechanic_profiles',
        p_mechanic_id,
        jsonb_build_object('approved', p_approved, 'reason', btrim(p_reason))
    );
END;
$$;

REVOKE ALL ON FUNCTION public.review_mechanic_verification(UUID, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_mechanic_verification(UUID, BOOLEAN, TEXT) TO authenticated, service_role;

-- 5. Restrict nearby workshop directory to active `motorist` & `admin` roles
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
    IF auth.role() <> 'service_role' THEN
        IF v_user IS NULL THEN
            RAISE EXCEPTION 'Authentication required.';
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM public.profiles caller
            WHERE caller.id = v_user
              AND caller.role IN ('motorist'::public.user_role, 'admin'::public.user_role)
              AND caller.is_active = TRUE
        ) THEN
            RAISE EXCEPTION 'Only motorist and administrator accounts may search nearby workshops.';
        END IF;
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

REVOKE ALL ON FUNCTION public.list_nearby_verified_workshops(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_nearby_verified_workshops(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION) TO authenticated, service_role;
