-- ============================================================================
-- ROADIX Migration 13: Canonical Backend Identity, Session Revocation,
--                      Anonymous Guest Isolation, TOTP MFA & Admin API
-- ============================================================================
-- Security Summary:
-- 1. Establishes `public.profiles` (`role`, `is_active`, `session_not_before`)
--    as the SINGLE authoritative account-state source. Removes JWT
--    `app_metadata` authorization short-circuits from `public.is_admin()`.
-- 2. Adds `public.is_active_session()` enforcing fail-closed integer JWT `iat`,
--    valid UUID `session_id`, live non-expired `auth.sessions` row, active
--    `profiles.is_active = TRUE`, and microsecond-exact `session_not_before`
--    revocation cutoff (handling integer-second JWT `iat` vs microsecond
--    database timestamps without missing-claim fallbacks).
-- 3. Adds `public.is_admin_mfa()` enforcing: active non-anonymous admin profile
--    + live session + JWT `aal = 'aal2'` + JWT `amr` containing `totp` + live
--    verified `totp` factor in `auth.mfa_factors` (bound to session `factor_id`
--    when present).
-- 4. Adds `public.is_anonymous_user()` and hardens `handle_new_user()`, RLS,
--    Storage policies, and RPCs so anonymous guests keep emergency SOS &
--    dispatch (max 1 active request, <= 3 requests/hour) while being blocked
--    from mechanic/admin roles, garage/wallet/contact/review tables, and
--    avatar/KYC uploads.
-- 5. Attaches `trg_protect_profile_privileged_fields` idempotently and converts
--    `check_service_request_mutation()` to `SECURITY INVOKER` with unforgeable
--    `current_user = 'postgres'` checks, preserving M1/M2 dispatch, quotation,
--    mechanic `servicing -> completed` (requiring accepted quotation), and
--    payment settlement workflows.
-- 6. Adds `public.get_my_account_context()` and all nine (9) `is_admin_mfa()`-
--    gated Admin RPCs with strict validation and immutable `admin_audit_logs`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Schema Extension: Stateless JWT Revocation Cutoff on `public.profiles`
-- ----------------------------------------------------------------------------
ALTER TABLE public.profiles
    ADD COLUMN IF NOT EXISTS session_not_before TIMESTAMPTZ NOT NULL DEFAULT '-infinity';

-- Ensure authenticated role never receives INSERT/UPDATE on privileged columns
REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.profiles TO authenticated;
GRANT INSERT (id, user_id, full_name, phone, avatar_url) ON TABLE public.profiles TO authenticated;
GRANT UPDATE (full_name, phone, avatar_url) ON TABLE public.profiles TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.profiles TO service_role;

-- ----------------------------------------------------------------------------
-- 2. Core Identity, Session & TOTP MFA Authorization Helpers
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.is_anonymous_user()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
    SELECT
        lower(COALESCE(auth.jwt() ->> 'is_anonymous', '')) = 'true'
        OR EXISTS (
            SELECT 1
            FROM auth.users u
            WHERE u.id = auth.uid()
              AND COALESCE(u.is_anonymous, FALSE) = TRUE
        );
$$;

-- Verifies that the caller presents a live, non-revoked, active user session.
-- Fails closed on missing/malformed `iat`, missing/malformed `session_id`,
-- inactive profile, deleted/expired `auth.sessions` row, or pre-revocation
-- session/token timestamps.
CREATE OR REPLACE FUNCTION public.is_active_session()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_jwt JSONB := auth.jwt();
    v_iat_text TEXT;
    v_iat_ts TIMESTAMPTZ;
    v_sid_text TEXT;
    v_profile RECORD;
    v_session RECORD;
BEGIN
    IF v_uid IS NULL OR v_jwt IS NULL THEN
        RETURN FALSE;
    END IF;

    -- Fail closed: JWT `iat` (RFC 7519 integer seconds) is mandatory.
    v_iat_text := NULLIF(btrim(COALESCE(v_jwt ->> 'iat', '')), '');
    IF v_iat_text IS NULL OR v_iat_text !~ '^[1-9][0-9]*$' THEN
        RETURN FALSE;
    END IF;
    v_iat_ts := to_timestamp(v_iat_text::BIGINT);

    -- Fail closed: Supabase GoTrue `session_id` UUID is mandatory.
    v_sid_text := NULLIF(btrim(COALESCE(v_jwt ->> 'session_id', '')), '');
    IF v_sid_text IS NULL
       OR v_sid_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
        RETURN FALSE;
    END IF;

    -- Authoritative account status & revocation cutoff from `public.profiles`.
    SELECT p.is_active, p.session_not_before
    INTO v_profile
    FROM public.profiles p
    WHERE p.id = v_uid;

    IF NOT FOUND OR NOT COALESCE(v_profile.is_active, FALSE) THEN
        RETURN FALSE;
    END IF;

    -- Live session verification against `auth.sessions` (blocks revoked/signed-out JWTs).
    SELECT s.id, s.created_at, s.not_after
    INTO v_session
    FROM auth.sessions s
    WHERE s.id = v_sid_text::UUID
      AND s.user_id = v_uid;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    IF v_session.not_after IS NOT NULL AND v_session.not_after <= now() THEN
        RETURN FALSE;
    END IF;

    -- Microsecond-safe revocation boundary:
    -- 1. Any session created before `session_not_before` is immediately rejected
    --    (including sessions created earlier within the exact same second).
    -- 2. Any token whose integer-second `iat` precedes `floor(session_not_before)`
    --    is rejected, while a newly authenticated session created AFTER
    --    `session_not_before` in the same second (`created_at >= snb` and
    --    `iat = floor(snb)`) is cleanly permitted.
    IF v_profile.session_not_before > '-infinity'::TIMESTAMPTZ THEN
        IF v_session.created_at IS NULL OR v_session.created_at < v_profile.session_not_before THEN
            RETURN FALSE;
        END IF;
        IF v_iat_ts < date_trunc('second', v_profile.session_not_before) THEN
            RETURN FALSE;
        END IF;
    END IF;

    RETURN TRUE;
END;
$$;

-- Authoritative admin check backed strictly by `public.profiles` + active session.
-- Removes the legacy `auth.jwt() -> 'app_metadata'` shortcut completely.
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
BEGIN
    IF v_uid IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RETURN FALSE;
    END IF;

    RETURN EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = v_uid
          AND p.role = 'admin'::public.user_role
          AND p.is_active = TRUE
    );
END;
$$;

-- Strict Admin + Verified TOTP MFA check:
-- Requires (1) active non-anonymous admin session, (2) JWT `aal = 'aal2'`,
-- (3) JWT `amr` containing actual `totp` authentication method, and
-- (4) live verified `totp` factor in `auth.mfa_factors` (bound to session
-- `factor_id` when present, rejecting unenrolled/deleted factors mid-session).
CREATE OR REPLACE FUNCTION public.is_admin_mfa()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_jwt JSONB := auth.jwt();
    v_sid_text TEXT;
    v_session RECORD;
BEGIN
    IF NOT public.is_admin() THEN
        RETURN FALSE;
    END IF;

    IF COALESCE(v_jwt ->> 'aal', '') <> 'aal2' THEN
        RETURN FALSE;
    END IF;

    -- Confirm the JWT authentication methods (`amr`) explicitly include TOTP.
    IF jsonb_typeof(v_jwt -> 'amr') <> 'array'
       OR NOT EXISTS (
           SELECT 1
           FROM jsonb_array_elements(v_jwt -> 'amr') elem
           WHERE lower(COALESCE(elem ->> 'method', '')) = 'totp'
       ) THEN
        RETURN FALSE;
    END IF;

    v_sid_text := NULLIF(btrim(COALESCE(v_jwt ->> 'session_id', '')), '');
    SELECT s.factor_id, s.aal
    INTO v_session
    FROM auth.sessions s
    WHERE s.id = v_sid_text::UUID
      AND s.user_id = v_uid;

    IF NOT FOUND THEN
        RETURN FALSE;
    END IF;

    IF v_session.aal IS NOT NULL AND v_session.aal::TEXT <> 'aal2' THEN
        RETURN FALSE;
    END IF;

    -- Confirm an enrolled, currently verified TOTP factor still exists in DB.
    RETURN EXISTS (
        SELECT 1
        FROM auth.mfa_factors mf
        WHERE mf.user_id = v_uid
          AND mf.factor_type::TEXT = 'totp'
          AND mf.status::TEXT = 'verified'
          AND (v_session.factor_id IS NULL OR mf.id = v_session.factor_id)
    );
END;
$$;

-- Authoritative account context returned to Flutter & Admin Web clients.
-- Callable even by suspended/revoked/aal1 users so clients know why access is
-- denied and can route to `/restricted` or `/mfa-enroll` / `/mfa-verify`.
CREATE OR REPLACE FUNCTION public.get_my_account_context()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_jwt JSONB := auth.jwt();
    v_profile RECORD;
    v_mechanic RECORD;
    v_has_mechanic BOOLEAN := FALSE;
    v_mech_verified BOOLEAN := FALSE;
    v_workshop_name TEXT;
    v_has_verified_totp BOOLEAN := FALSE;
    v_session_valid BOOLEAN := FALSE;
    v_is_anon BOOLEAN := FALSE;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required.';
    END IF;

    v_is_anon := public.is_anonymous_user();
    v_session_valid := public.is_active_session();

    SELECT p.id, p.role, p.is_active, p.is_nid_verified
    INTO v_profile
    FROM public.profiles p
    WHERE p.id = v_uid;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'user_id', v_uid,
            'role', NULL,
            'is_active', FALSE,
            'session_valid', FALSE,
            'is_nid_verified', FALSE,
            'is_anonymous', v_is_anon,
            'has_mechanic_profile', FALSE,
            'mechanic_verified', FALSE,
            'workshop_name', NULL,
            'aal', NULLIF(btrim(COALESCE(v_jwt ->> 'aal', '')), ''),
            'has_verified_totp_factor', FALSE,
            'is_admin_mfa', FALSE
        );
    END IF;

    IF v_profile.role = 'mechanic'::public.user_role THEN
        SELECT mp.profile_id, mp.is_verified, mp.workshop_name
        INTO v_mechanic
        FROM public.mechanic_profiles mp
        WHERE mp.profile_id = v_uid;

        IF FOUND THEN
            v_has_mechanic := TRUE;
            v_mech_verified := COALESCE(v_mechanic.is_verified, FALSE);
            v_workshop_name := v_mechanic.workshop_name;
        END IF;
    END IF;

    IF v_profile.role = 'admin'::public.user_role THEN
        SELECT EXISTS (
            SELECT 1
            FROM auth.mfa_factors mf
            WHERE mf.user_id = v_uid
              AND mf.factor_type::TEXT = 'totp'
              AND mf.status::TEXT = 'verified'
        ) INTO v_has_verified_totp;
    END IF;

    RETURN jsonb_build_object(
        'user_id', v_profile.id,
        'role', v_profile.role::TEXT,
        'is_active', COALESCE(v_profile.is_active, FALSE),
        'session_valid', v_session_valid,
        'is_nid_verified', COALESCE(v_profile.is_nid_verified, FALSE),
        'is_anonymous', v_is_anon,
        'has_mechanic_profile', v_has_mechanic,
        'mechanic_verified', v_mech_verified,
        'workshop_name', v_workshop_name,
        'aal', NULLIF(btrim(COALESCE(v_jwt ->> 'aal', '')), ''),
        'has_verified_totp_factor', v_has_verified_totp,
        'is_admin_mfa', public.is_admin_mfa()
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Profile Triggers & Anonymous Signup Guard
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_is_anon BOOLEAN := COALESCE(NEW.is_anonymous, FALSE);
    v_requested_role TEXT := lower(COALESCE(NULLIF(btrim(NEW.raw_user_meta_data ->> 'role'), ''), 'motorist'));
    -- Anonymous sessions are unconditionally forced to 'motorist'.
    -- Public signup can never self-assign 'admin'.
    v_safe_role public.user_role := CASE
        WHEN v_is_anon THEN 'motorist'::public.user_role
        WHEN v_requested_role IN ('mechanic', 'technician') THEN 'mechanic'::public.user_role
        ELSE 'motorist'::public.user_role
    END;
    v_avatar TEXT := CASE
        WHEN v_is_anon THEN NULL
        ELSE COALESCE(
            NULLIF(btrim(NEW.raw_user_meta_data ->> 'avatar_url'), ''),
            NULLIF(btrim(NEW.raw_user_meta_data ->> 'picture'), '')
        )
    END;
BEGIN
    INSERT INTO public.profiles (id, user_id, full_name, phone, avatar_url, role)
    VALUES (
        NEW.id,
        NEW.id,
        COALESCE(
            NULLIF(btrim(NEW.raw_user_meta_data ->> 'full_name'), ''),
            NULLIF(btrim(NEW.raw_user_meta_data ->> 'name'), ''),
            CASE
                WHEN v_is_anon THEN 'Guest Motorist'
                WHEN v_safe_role = 'mechanic'::public.user_role THEN 'Technician'
                ELSE 'Motorist'
            END
        ),
        NEW.phone,
        v_avatar,
        v_safe_role
    )
    ON CONFLICT (id) DO UPDATE SET
        user_id = EXCLUDED.user_id,
        phone = COALESCE(EXCLUDED.phone, public.profiles.phone),
        avatar_url = COALESCE(public.profiles.avatar_url, EXCLUDED.avatar_url),
        updated_at = now();
    RETURN NEW;
END;
$$;

-- Hardened SECURITY INVOKER trigger protecting role, status, NID, and session_not_before.
-- Trusted internal SECURITY DEFINER RPCs execute with `current_user = 'postgres'`.
CREATE OR REPLACE FUNCTION public.protect_profile_privileged_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF current_user = 'postgres' THEN
        NEW.updated_at := now();
        RETURN NEW;
    END IF;

    IF NOT public.is_admin_mfa() THEN
        IF NEW.role IS DISTINCT FROM OLD.role THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot change profile role.';
        END IF;
        IF NEW.id IS DISTINCT FROM OLD.id THEN
            RAISE EXCEPTION 'Unauthorized: Profile ID cannot be modified.';
        END IF;
        IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
            RAISE EXCEPTION 'Unauthorized: User ID cannot be modified.';
        END IF;
        IF NEW.is_nid_verified IS DISTINCT FROM OLD.is_nid_verified THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot alter NID verification status.';
        END IF;
        IF NEW.is_active IS DISTINCT FROM OLD.is_active THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot alter account active status.';
        END IF;
        IF NEW.session_not_before IS DISTINCT FROM OLD.session_not_before THEN
            RAISE EXCEPTION 'Unauthorized: Non-admin users cannot alter session revocation timestamp.';
        END IF;
        IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
            RAISE EXCEPTION 'Unauthorized: Created timestamp cannot be modified.';
        END IF;
        IF public.is_anonymous_user() AND NEW.avatar_url IS DISTINCT FROM OLD.avatar_url THEN
            RAISE EXCEPTION 'Unauthorized: Guest accounts cannot modify profile avatars.';
        END IF;
    END IF;

    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_profile_privileged_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_privileged_fields
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.protect_profile_privileged_fields();

CREATE OR REPLACE FUNCTION public.protect_mechanic_privileged_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF public.is_admin_mfa()
       OR current_user = 'postgres' THEN
        NEW.updated_at := now();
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

-- ----------------------------------------------------------------------------
-- 4. Service-Request Lifecycle Trigger (SECURITY INVOKER, No Custom GUCs)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_service_request_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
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
       OR NEW.is_high_priority IS DISTINCT FROM OLD.is_high_priority THEN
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
            -- Trusted SECURITY DEFINER RPCs (`postgres`) and `sslcommerz-ipn` (`service_role`).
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
                    -- Preserve SRS FR-M08 & MechanicHomeScreen completion button while
                    -- guaranteeing an accepted quotation exists before marking completed.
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
$$;

-- ----------------------------------------------------------------------------
-- 5. Hardened Row-Level Security Policies (Active Session, Guest Isolation, MFA)
-- ----------------------------------------------------------------------------

-- 5.1 PROFILES
DROP POLICY IF EXISTS profiles_select_authorized ON public.profiles;
CREATE POLICY profiles_select_authorized
ON public.profiles FOR SELECT TO authenticated
USING (
    id = (SELECT auth.uid())
    OR public.is_admin_mfa()
    OR (public.is_active_session() AND public.is_service_counterparty(id))
);

DROP POLICY IF EXISTS profiles_insert_own ON public.profiles;
CREATE POLICY profiles_insert_own
ON public.profiles FOR INSERT TO authenticated
WITH CHECK (
    id = (SELECT auth.uid())
    AND (user_id IS NULL OR user_id = (SELECT auth.uid()))
    AND role = 'motorist'::public.user_role
    AND COALESCE(is_nid_verified, FALSE) = FALSE
    AND is_active = TRUE
    AND (NOT public.is_anonymous_user() OR avatar_url IS NULL)
);

DROP POLICY IF EXISTS profiles_update_own_or_admin ON public.profiles;
CREATE POLICY profiles_update_own_or_admin
ON public.profiles FOR UPDATE TO authenticated
USING (
    (id = (SELECT auth.uid()) AND public.is_active_session())
    OR public.is_admin_mfa()
)
WITH CHECK (
    (id = (SELECT auth.uid()) AND public.is_active_session())
    OR public.is_admin_mfa()
);

-- 5.2 MECHANIC_PROFILES
DROP POLICY IF EXISTS mechanics_select_authorized ON public.mechanic_profiles;
CREATE POLICY mechanics_select_authorized
ON public.mechanic_profiles FOR SELECT TO authenticated
USING (
    (profile_id = (SELECT auth.uid()) AND public.is_active_session() AND NOT public.is_anonymous_user())
    OR public.is_admin_mfa()
    OR (
        public.is_active_session()
        AND EXISTS (
            SELECT 1
            FROM public.service_requests sr
            WHERE sr.mechanic_id = mechanic_profiles.profile_id
              AND sr.motorist_id = (SELECT auth.uid())
              AND sr.status IN (
                  'assigned', 'en_route', 'arrived', 'diagnosing',
                  'quote_pending', 'servicing', 'completed'
              )
        )
    )
);

DROP POLICY IF EXISTS mechanics_insert_own ON public.mechanic_profiles;
CREATE POLICY mechanics_insert_own
ON public.mechanic_profiles FOR INSERT TO authenticated
WITH CHECK (
    profile_id = (SELECT auth.uid())
    AND public.is_active_session()
    AND NOT public.is_anonymous_user()
    AND is_verified = FALSE
    AND is_on_duty = FALSE
    AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = (SELECT auth.uid())
          AND p.role = 'mechanic'::public.user_role
          AND p.is_active = TRUE
    )
);

DROP POLICY IF EXISTS mechanics_update_own ON public.mechanic_profiles;
CREATE POLICY mechanics_update_own
ON public.mechanic_profiles FOR UPDATE TO authenticated
USING (
    (profile_id = (SELECT auth.uid()) AND public.is_active_session() AND NOT public.is_anonymous_user())
    OR public.is_admin_mfa()
)
WITH CHECK (
    public.is_admin_mfa()
    OR (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid())
              AND p.role = 'mechanic'::public.user_role
              AND p.is_active = TRUE
        )
        AND (is_on_duty = FALSE OR is_verified = TRUE)
    )
);

-- 5.3 MECHANIC_VERIFICATIONS (SELECT only; submissions strictly via RPC)
DROP POLICY IF EXISTS mechanic_verifications_select_owner_admin ON public.mechanic_verifications;
CREATE POLICY mechanic_verifications_select_owner_admin
ON public.mechanic_verifications FOR SELECT TO authenticated
USING (
    (profile_id = (SELECT auth.uid()) AND public.is_active_session() AND NOT public.is_anonymous_user())
    OR public.is_admin_mfa()
);

-- 5.4 VEHICLES, EMERGENCY_CONTACTS, WALLETS, RESCUE_TICKETS (Registered active motorists + MFA admin)
DROP POLICY IF EXISTS vehicles_owner_or_admin ON public.vehicles;
CREATE POLICY vehicles_owner_or_admin
ON public.vehicles FOR ALL TO authenticated
USING (
    (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
        )
    )
    OR public.is_admin_mfa()
)
WITH CHECK (
    (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
        )
    )
    OR public.is_admin_mfa()
);

DROP POLICY IF EXISTS emergency_contacts_owner_or_admin ON public.emergency_contacts;
CREATE POLICY emergency_contacts_owner_or_admin
ON public.emergency_contacts FOR ALL TO authenticated
USING (
    (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
        )
    )
    OR public.is_admin_mfa()
)
WITH CHECK (
    (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
        )
    )
    OR public.is_admin_mfa()
);

DROP POLICY IF EXISTS wallets_owner_or_admin ON public.wallets;
CREATE POLICY wallets_owner_or_admin
ON public.wallets FOR ALL TO authenticated
USING (
    (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
        )
    )
    OR public.is_admin_mfa()
)
WITH CHECK (
    (
        profile_id = (SELECT auth.uid())
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
        )
    )
    OR public.is_admin_mfa()
);

DO $$
BEGIN
    IF to_regclass('public.rescue_tickets') IS NOT NULL THEN
        EXECUTE 'DROP POLICY IF EXISTS rescue_tickets_owner_or_admin ON public.rescue_tickets;';
        EXECUTE 'CREATE POLICY rescue_tickets_owner_or_admin ON public.rescue_tickets FOR ALL TO authenticated USING ((profile_id = (SELECT auth.uid()) AND public.is_active_session() AND NOT public.is_anonymous_user()) OR public.is_admin_mfa()) WITH CHECK ((profile_id = (SELECT auth.uid()) AND public.is_active_session() AND NOT public.is_anonymous_user()) OR public.is_admin_mfa());';
    END IF;
END $$;

-- 5.5 SERVICE_REQUESTS, DISPATCH_OFFERS, QUOTATIONS, TRANSACTIONS, REVIEWS, RATE_CARDS, AUDIT_LOGS
DROP POLICY IF EXISTS service_requests_select_participants ON public.service_requests;
CREATE POLICY service_requests_select_participants
ON public.service_requests FOR SELECT TO authenticated
USING (
    (
        public.is_active_session()
        AND (motorist_id = (SELECT auth.uid()) OR mechanic_id = (SELECT auth.uid()))
    )
    OR public.is_admin_mfa()
);

DROP POLICY IF EXISTS service_requests_update_motorist ON public.service_requests;
DROP POLICY IF EXISTS service_requests_update_mechanic ON public.service_requests;
DROP POLICY IF EXISTS service_requests_update_authorized ON public.service_requests;
CREATE POLICY service_requests_update_authorized
ON public.service_requests FOR UPDATE TO authenticated
USING (
    public.is_active_session()
    AND (
        (
            motorist_id = (SELECT auth.uid())
            AND status IN ('created', 'searching', 'assigned')
        )
        OR (
            mechanic_id = (SELECT auth.uid())
            AND NOT public.is_anonymous_user()
            AND status IN ('assigned', 'en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing')
        )
    )
)
WITH CHECK (
    public.is_active_session()
    AND (
        (
            motorist_id = (SELECT auth.uid())
            AND status IN ('searching', 'cancelled')
        )
        OR (
            mechanic_id = (SELECT auth.uid())
            AND NOT public.is_anonymous_user()
            AND status IN ('en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing', 'completed')
        )
    )
);

DROP POLICY IF EXISTS dispatch_offers_select_recipient ON public.dispatch_offers;
CREATE POLICY dispatch_offers_select_recipient
ON public.dispatch_offers FOR SELECT TO authenticated
USING (
    (mechanic_id = (SELECT auth.uid()) AND public.is_active_session() AND NOT public.is_anonymous_user())
    OR public.is_admin_mfa()
);

DROP POLICY IF EXISTS quotations_select_participants ON public.quotations;
CREATE POLICY quotations_select_participants
ON public.quotations FOR SELECT TO authenticated
USING (
    (
        public.is_active_session()
        AND (
            mechanic_id = (SELECT auth.uid())
            OR EXISTS (
                SELECT 1 FROM public.service_requests sr
                WHERE sr.id = quotations.request_id AND sr.motorist_id = (SELECT auth.uid())
            )
        )
    )
    OR public.is_admin_mfa()
);

DROP POLICY IF EXISTS transactions_select_participants ON public.transactions;
CREATE POLICY transactions_select_participants
ON public.transactions FOR SELECT TO authenticated
USING (
    (
        public.is_active_session()
        AND EXISTS (
            SELECT 1 FROM public.service_requests sr
            WHERE sr.id = transactions.request_id
              AND (sr.motorist_id = (SELECT auth.uid()) OR sr.mechanic_id = (SELECT auth.uid()))
        )
    )
    OR public.is_admin_mfa()
);

DROP POLICY IF EXISTS reviews_select_authenticated ON public.reviews;
CREATE POLICY reviews_select_authenticated
ON public.reviews FOR SELECT TO authenticated
USING (public.is_active_session() OR public.is_admin_mfa());

DROP POLICY IF EXISTS reviews_insert_motorist ON public.reviews;
CREATE POLICY reviews_insert_motorist
ON public.reviews FOR INSERT TO authenticated
WITH CHECK (
    motorist_id = (SELECT auth.uid())
    AND public.is_active_session()
    AND NOT public.is_anonymous_user()
    AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = (SELECT auth.uid()) AND p.role = 'motorist'::public.user_role
    )
    AND rating BETWEEN 1 AND 5
    AND EXISTS (
        SELECT 1 FROM public.service_requests sr
        WHERE sr.id = reviews.request_id
          AND sr.motorist_id = (SELECT auth.uid())
          AND sr.mechanic_id = reviews.mechanic_id
          AND sr.status = 'completed'
    )
);

DROP POLICY IF EXISTS rate_cards_admin_write ON public.standard_rate_cards;
CREATE POLICY rate_cards_admin_write
ON public.standard_rate_cards FOR ALL TO authenticated
USING (public.is_admin_mfa())
WITH CHECK (public.is_admin_mfa());

DROP POLICY IF EXISTS audit_logs_select_admin ON public.admin_audit_logs;
CREATE POLICY audit_logs_select_admin
ON public.admin_audit_logs FOR SELECT TO authenticated
USING (public.is_admin_mfa());

-- 5.6 STORAGE POLICIES (Private `mechanic-verifications` + active/guest guards)
DO $$
BEGIN
    DROP POLICY IF EXISTS roadix_avatars_owner_insert ON storage.objects;
    DROP POLICY IF EXISTS roadix_avatars_owner_update ON storage.objects;
    DROP POLICY IF EXISTS roadix_avatars_owner_delete ON storage.objects;
    DROP POLICY IF EXISTS roadix_fault_photos_owner_insert ON storage.objects;
    DROP POLICY IF EXISTS roadix_fault_photos_authorized_select ON storage.objects;
    DROP POLICY IF EXISTS roadix_verifications_owner_insert ON storage.objects;
    DROP POLICY IF EXISTS roadix_verifications_owner_admin_select ON storage.objects;

    CREATE POLICY roadix_avatars_owner_insert
    ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'avatars'
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
    );

    CREATE POLICY roadix_avatars_owner_update
    ON storage.objects FOR UPDATE TO authenticated
    USING (
        bucket_id = 'avatars'
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
    )
    WITH CHECK (
        bucket_id = 'avatars'
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
    );

    CREATE POLICY roadix_avatars_owner_delete
    ON storage.objects FOR DELETE TO authenticated
    USING (
        bucket_id = 'avatars'
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
    );

    CREATE POLICY roadix_fault_photos_owner_insert
    ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'fault-photos'
        AND public.is_active_session()
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
    );

    CREATE POLICY roadix_fault_photos_authorized_select
    ON storage.objects FOR SELECT TO authenticated
    USING (
        bucket_id = 'fault-photos'
        AND (
            (public.is_active_session() AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT)
            OR public.is_admin_mfa()
            OR (
                public.is_active_session()
                AND NOT public.is_anonymous_user()
                AND EXISTS (
                    SELECT 1
                    FROM public.service_requests sr
                    WHERE sr.mechanic_id = (SELECT auth.uid())
                      AND sr.motorist_id::TEXT = (storage.foldername(name))[1]
                )
            )
        )
    );

    CREATE POLICY roadix_verifications_owner_insert
    ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (
        bucket_id = 'mechanic-verifications'
        AND public.is_active_session()
        AND NOT public.is_anonymous_user()
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
        AND EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = (SELECT auth.uid())
              AND p.role = 'mechanic'::public.user_role
              AND p.is_active = TRUE
        )
    );

    CREATE POLICY roadix_verifications_owner_admin_select
    ON storage.objects FOR SELECT TO authenticated
    USING (
        bucket_id = 'mechanic-verifications'
        AND (
            (
                public.is_active_session()
                AND NOT public.is_anonymous_user()
                AND (storage.foldername(name))[1] = (SELECT auth.uid())::TEXT
            )
            OR public.is_admin_mfa()
        )
    );
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE 'Skipping storage.objects policies: supabase_storage_admin required.';
END $$;

-- ----------------------------------------------------------------------------
-- 6. Hardened Operational RPCs (Preserving M1 & M2 Signatures)
-- ----------------------------------------------------------------------------

-- 6.1 Exclude inactive mechanics from dispatch eligibility
CREATE OR REPLACE FUNCTION public.find_eligible_mechanics(
    p_breakdown_location GEOGRAPHY,
    p_radius_meters DOUBLE PRECISION,
    p_fault_type TEXT,
    p_vehicle_type TEXT
)
RETURNS TABLE (
    mechanic_id UUID,
    workshop_name TEXT,
    distance_meters DOUBLE PRECISION,
    rating NUMERIC,
    total_rescues INTEGER,
    specializations TEXT[],
    dispatch_score NUMERIC
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_radius DOUBLE PRECISION := LEAST(GREATEST(COALESCE(p_radius_meters, 5000), 1000), 15000);
    v_vehicle_type TEXT := COALESCE(NULLIF(btrim(p_vehicle_type), ''), 'Passenger Car');
BEGIN
    RETURN QUERY
    SELECT
        m.profile_id AS mechanic_id,
        m.workshop_name,
        ST_Distance(m.current_location, p_breakdown_location)::DOUBLE PRECISION AS distance_meters,
        COALESCE(rv.average_rating, m.rating, 5.00)::NUMERIC(3,2) AS rating,
        m.total_rescues,
        m.specializations,
        (
            CASE
                WHEN p_fault_type IS NOT NULL AND p_fault_type = ANY(m.specializations) THEN 15.0
                ELSE 0.0
            END
            + public.calculate_dispatch_score(
                ST_Distance(m.current_location, p_breakdown_location)::DOUBLE PRECISION,
                v_radius,
                v_vehicle_type,
                COALESCE(m.vehicle_specializations, ARRAY['Passenger Car', 'Motorcycle', 'Light Commercial']),
                COALESCE(rv.average_rating, m.rating, 5.00),
                COALESCE(m.total_rescues, 0),
                CASE
                    WHEN COALESCE(op.total_decided_offers, 0) > 0
                        THEN (op.accepted_offers::NUMERIC / op.total_decided_offers::NUMERIC)
                    ELSE 0.85
                END
            )
        )::NUMERIC(5,2)
    FROM public.mechanic_profiles m
    JOIN public.profiles p ON p.id = m.profile_id
    LEFT JOIN LATERAL (
        SELECT AVG(r.rating)::NUMERIC AS average_rating, COUNT(*)::BIGINT AS review_count
        FROM public.reviews r
        WHERE r.mechanic_id = m.profile_id
    ) rv ON TRUE
    LEFT JOIN LATERAL (
        SELECT
            COUNT(*) FILTER (WHERE o.status = 'accepted')::BIGINT AS accepted_offers,
            COUNT(*) FILTER (WHERE o.status IN ('accepted', 'rejected', 'timed_out'))::BIGINT AS total_decided_offers
        FROM public.dispatch_offers o
        WHERE o.mechanic_id = m.profile_id
    ) op ON TRUE
    WHERE p.role = 'mechanic'::public.user_role
      AND p.is_active = TRUE
      AND m.is_on_duty = TRUE
      AND m.is_verified = TRUE
      AND m.current_location IS NOT NULL
      AND ST_DWithin(m.current_location, p_breakdown_location, v_radius)
      AND NOT EXISTS (
          SELECT 1
          FROM public.service_requests active_sr
          WHERE active_sr.mechanic_id = m.profile_id
            AND active_sr.status IN ('assigned', 'en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing')
      )
    ORDER BY 7 DESC, (p_fault_type = ANY(m.specializations)) DESC, 3 ASC;
END;
$$;

-- 6.2 `create_service_request`: active motorist check + max 1 active request + guest hourly cap (<= 3/hr)
CREATE OR REPLACE FUNCTION public.create_service_request(
    p_breakdown_lat DOUBLE PRECISION,
    p_breakdown_lng DOUBLE PRECISION,
    p_breakdown_address TEXT,
    p_vehicle_snapshot JSONB,
    p_fault_type TEXT,
    p_symptoms TEXT[],
    p_diagnostic_notes TEXT,
    p_photo_urls TEXT[],
    p_is_high_priority BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_request_id UUID;
    v_request_code TEXT;
    v_location GEOGRAPHY;
    v_attempts INTEGER := 0;
    v_recent_guest_count INTEGER;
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
                created_at, updated_at
            )
            VALUES (
                v_request_code, v_user, 'searching', v_location,
                COALESCE(p_breakdown_address, 'Dhaka Roadside Position'),
                p_vehicle_snapshot, p_fault_type, COALESCE(p_symptoms, '{}'),
                p_diagnostic_notes, COALESCE(p_photo_urls, '{}'),
                COALESCE(p_is_high_priority, FALSE), 5.00,
                now(), now()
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
$$;

-- 6.3 `dispatch_next_candidate`
CREATE OR REPLACE FUNCTION public.dispatch_next_candidate(p_request_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_req RECORD;
    v_user UUID := auth.uid();
    v_candidate RECORD;
    v_offer_id UUID;
    v_expires_at TIMESTAMPTZ;
    v_vehicle_type TEXT;
BEGIN
    IF v_user IS NULL OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active authentication session required.';
    END IF;

    SELECT id, motorist_id, breakdown_location, search_radius_km,
           fault_type, vehicle_snapshot, status
    INTO v_req
    FROM public.service_requests
    WHERE id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service request not found.';
    END IF;

    IF v_user <> v_req.motorist_id AND NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'Not authorized to dispatch this request.';
    END IF;

    IF v_req.status <> 'searching' THEN
        RAISE EXCEPTION 'Request is not in searching state.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.dispatch_offers o
        WHERE o.request_id = p_request_id AND o.status = 'offered' AND o.expires_at > now()
    ) THEN
        RAISE EXCEPTION 'An offer is already active for this request.';
    END IF;

    UPDATE public.dispatch_offers
    SET status = 'timed_out', responded_at = now()
    WHERE request_id = p_request_id AND status = 'offered' AND expires_at <= now();

    v_vehicle_type := public.roadix_vehicle_type_from_snapshot(v_req.vehicle_snapshot);

    SELECT c.*
    INTO v_candidate
    FROM public.find_eligible_mechanics(
        v_req.breakdown_location,
        v_req.search_radius_km * 1000.0,
        v_req.fault_type,
        v_vehicle_type
    ) c
    WHERE NOT EXISTS (
        SELECT 1 FROM public.dispatch_offers o
        WHERE o.request_id = p_request_id AND o.mechanic_id = c.mechanic_id
    )
    ORDER BY c.dispatch_score DESC, c.distance_meters ASC
    LIMIT 1;

    IF v_candidate.mechanic_id IS NULL THEN
        RETURN jsonb_build_object(
            'status', 'exhausted',
            'search_radius_km', v_req.search_radius_km,
            'can_expand', v_req.search_radius_km < 15.00,
            'message', 'No unoffered eligible mechanics remain within the current radius.'
        );
    END IF;

    v_expires_at := now() + INTERVAL '45 seconds';

    INSERT INTO public.dispatch_offers (
        request_id, mechanic_id, offer_radius_km, score, status, offered_at, expires_at
    )
    VALUES (
        p_request_id, v_candidate.mechanic_id, v_req.search_radius_km,
        v_candidate.dispatch_score, 'offered', now(), v_expires_at
    )
    RETURNING id INTO v_offer_id;

    RETURN jsonb_build_object(
        'status', 'offered',
        'offer_id', v_offer_id,
        'mechanic_id', v_candidate.mechanic_id,
        'workshop_name', v_candidate.workshop_name,
        'dispatch_score', v_candidate.dispatch_score,
        'search_radius_km', v_req.search_radius_km,
        'expires_at', v_expires_at
    );
END;
$$;

-- 6.4 `expand_dispatch_radius`
CREATE OR REPLACE FUNCTION public.expand_dispatch_radius(p_request_id UUID)
RETURNS NUMERIC
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_req RECORD;
    v_user UUID := auth.uid();
    v_unoffered INTEGER;
    v_new_radius NUMERIC(4,2);
    v_vehicle_type TEXT;
BEGIN
    IF v_user IS NULL OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active authentication session required.';
    END IF;

    SELECT id, motorist_id, breakdown_location, search_radius_km,
           fault_type, vehicle_snapshot, status
    INTO v_req
    FROM public.service_requests
    WHERE id = p_request_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service request not found.';
    END IF;

    IF v_user <> v_req.motorist_id AND NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'Not authorized to expand this request radius.';
    END IF;

    IF v_req.status <> 'searching' THEN
        RAISE EXCEPTION 'Only searching requests can expand radius.';
    END IF;

    IF v_req.search_radius_km >= 15.00 THEN
        RETURN 15.00;
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.dispatch_offers o
        WHERE o.request_id = p_request_id AND o.status = 'offered' AND o.expires_at > now()
    ) THEN
        RAISE EXCEPTION 'Wait for the active offer to receive a response or expire.';
    END IF;

    UPDATE public.dispatch_offers
    SET status = 'timed_out', responded_at = now()
    WHERE request_id = p_request_id AND status = 'offered' AND expires_at <= now();

    v_vehicle_type := public.roadix_vehicle_type_from_snapshot(v_req.vehicle_snapshot);

    SELECT count(*) INTO v_unoffered
    FROM public.find_eligible_mechanics(
        v_req.breakdown_location,
        v_req.search_radius_km * 1000.0,
        v_req.fault_type,
        v_vehicle_type
    ) c
    WHERE NOT EXISTS (
        SELECT 1 FROM public.dispatch_offers o
        WHERE o.request_id = p_request_id AND o.mechanic_id = c.mechanic_id
    );

    IF v_unoffered > 0 THEN
        RAISE EXCEPTION 'Cannot expand: % eligible mechanic(s) have not yet received an offer.', v_unoffered;
    END IF;

    v_new_radius := LEAST(v_req.search_radius_km + 2.50, 15.00);

    UPDATE public.service_requests
    SET search_radius_km = v_new_radius, updated_at = now()
    WHERE id = p_request_id;

    RETURN v_new_radius;
END;
$$;

-- 6.5 `get_active_dispatch_status`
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
    IF v_user IS NULL OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active authentication session required.';
    END IF;

    SELECT sr.id, sr.motorist_id, sr.mechanic_id, sr.status, sr.search_radius_km
    INTO v_req
    FROM public.service_requests sr
    WHERE sr.id = p_request_id;

    IF NOT FOUND OR (v_user <> v_req.motorist_id AND NOT public.is_admin_mfa()) THEN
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

-- 6.6 `list_nearby_verified_workshops`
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
        IF v_user IS NULL OR NOT public.is_active_session() THEN
            RAISE EXCEPTION 'Active authentication session required.';
        END IF;

        IF NOT (
            public.is_admin_mfa()
            OR EXISTS (
                SELECT 1
                FROM public.profiles caller
                WHERE caller.id = v_user
                  AND caller.role = 'motorist'::public.user_role
                  AND caller.is_active = TRUE
            )
        ) THEN
            RAISE EXCEPTION 'Only active motorist and MFA-verified administrator accounts may search nearby workshops.';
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

-- 6.7 Mechanic Operational RPCs (`accept_dispatch_offer`, `reject_dispatch_offer`, `update_mechanic_location`, `submit_quotation`)
CREATE OR REPLACE FUNCTION public.accept_dispatch_offer(p_request_id UUID, p_offer_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_mechanic RECORD;
    v_offer RECORD;
    v_request RECORD;
BEGIN
    IF v_user IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active mechanic session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user AND p.role = 'mechanic'::public.user_role AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active mechanic accounts can accept dispatch offers.';
    END IF;

    SELECT profile_id, is_verified, is_on_duty
    INTO v_mechanic
    FROM public.mechanic_profiles
    WHERE profile_id = v_user
    FOR UPDATE;

    IF NOT FOUND OR NOT v_mechanic.is_verified OR NOT v_mechanic.is_on_duty THEN
        RAISE EXCEPTION 'Only verified, on-duty mechanics can accept offers.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.service_requests sr
        WHERE sr.mechanic_id = v_user
          AND sr.status IN ('assigned', 'en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing')
    ) THEN
        RAISE EXCEPTION 'Finish or release your current active assignment before accepting another.';
    END IF;

    SELECT id, status, expires_at
    INTO v_offer
    FROM public.dispatch_offers
    WHERE id = p_offer_id AND request_id = p_request_id AND mechanic_id = v_user
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Offer not found or unauthorized.';
    END IF;

    IF v_offer.status <> 'offered' THEN
        RETURN FALSE;
    END IF;

    IF v_offer.expires_at <= now() THEN
        UPDATE public.dispatch_offers
        SET status = 'timed_out', responded_at = now()
        WHERE id = p_offer_id;
        RETURN FALSE;
    END IF;

    SELECT id, status
    INTO v_request
    FROM public.service_requests
    WHERE id = p_request_id
    FOR UPDATE;

    IF NOT FOUND OR v_request.status <> 'searching' THEN
        UPDATE public.dispatch_offers
        SET status = 'cancelled', responded_at = now()
        WHERE id = p_offer_id;
        RETURN FALSE;
    END IF;

    UPDATE public.service_requests
    SET mechanic_id = v_user,
        status = 'assigned',
        assigned_at = now(),
        updated_at = now()
    WHERE id = p_request_id AND status = 'searching';

    UPDATE public.dispatch_offers
    SET status = 'accepted', responded_at = now()
    WHERE id = p_offer_id;

    UPDATE public.dispatch_offers
    SET status = 'cancelled', responded_at = now()
    WHERE request_id = p_request_id AND id <> p_offer_id AND status = 'offered';

    RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.reject_dispatch_offer(p_offer_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_offer RECORD;
BEGIN
    IF v_user IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active mechanic session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user AND p.role = 'mechanic'::public.user_role AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active mechanic accounts can reject dispatch offers.';
    END IF;

    SELECT id, status, expires_at
    INTO v_offer
    FROM public.dispatch_offers
    WHERE id = p_offer_id AND mechanic_id = v_user
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Offer not found or unauthorized.';
    END IF;

    IF v_offer.status <> 'offered' THEN
        RETURN FALSE;
    END IF;

    IF v_offer.expires_at <= now() THEN
        UPDATE public.dispatch_offers
        SET status = 'timed_out', responded_at = now()
        WHERE id = p_offer_id;
        RETURN FALSE;
    END IF;

    UPDATE public.dispatch_offers
    SET status = 'rejected', responded_at = now()
    WHERE id = p_offer_id;

    RETURN TRUE;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_mechanic_location(p_lat DOUBLE PRECISION, p_lng DOUBLE PRECISION)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_verified BOOLEAN;
BEGIN
    IF v_user IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active mechanic session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user AND p.role = 'mechanic'::public.user_role AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active mechanic accounts can update live telemetry.';
    END IF;

    IF p_lat IS NULL OR p_lng IS NULL OR p_lat < 20.0 OR p_lat > 27.0 OR p_lng < 88.0 OR p_lng > 93.0 THEN
        RAISE EXCEPTION 'Coordinates are outside supported Bangladesh bounds.';
    END IF;

    SELECT is_verified INTO v_verified
    FROM public.mechanic_profiles
    WHERE profile_id = v_user;

    IF NOT FOUND OR NOT COALESCE(v_verified, FALSE) THEN
        RAISE EXCEPTION 'Verified mechanic profile required for live telemetry.';
    END IF;

    UPDATE public.mechanic_profiles
    SET current_location = ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography,
        updated_at = now()
    WHERE profile_id = v_user;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_quotation(
    p_request_id UUID,
    p_diagnostic_fee NUMERIC,
    p_labor_fee NUMERIC,
    p_parts_fee NUMERIC,
    p_line_items JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_req RECORD;
    v_verified BOOLEAN;
    v_quote_id UUID;
    v_total NUMERIC;
BEGIN
    IF v_user IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active mechanic session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user AND p.role = 'mechanic'::public.user_role AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active mechanic accounts can submit quotations.';
    END IF;

    SELECT is_verified INTO v_verified
    FROM public.mechanic_profiles
    WHERE profile_id = v_user;

    IF NOT COALESCE(v_verified, FALSE) THEN
        RAISE EXCEPTION 'Only verified mechanics can submit quotations.';
    END IF;

    IF COALESCE(p_diagnostic_fee, 0) < 0 OR COALESCE(p_labor_fee, 0) < 0 OR COALESCE(p_parts_fee, 0) < 0 THEN
        RAISE EXCEPTION 'Quotation fees cannot be negative.';
    END IF;

    SELECT id, mechanic_id, status INTO v_req
    FROM public.service_requests
    WHERE id = p_request_id
    FOR UPDATE;

    IF NOT FOUND OR v_req.mechanic_id <> v_user THEN
        RAISE EXCEPTION 'Only the assigned mechanic can submit quotations.';
    END IF;

    IF v_req.status <> 'diagnosing' THEN
        RAISE EXCEPTION 'Quotations can only be submitted during diagnosing state (current: %).', v_req.status;
    END IF;

    UPDATE public.quotations
    SET status = 'rejected', updated_at = now()
    WHERE request_id = p_request_id AND status = 'pending';

    v_total := COALESCE(p_diagnostic_fee, 0) + COALESCE(p_labor_fee, 0) + COALESCE(p_parts_fee, 0);

    INSERT INTO public.quotations (
        request_id, mechanic_id, diagnostic_fee, labor_fee, parts_fee, total_amount, line_items, status
    )
    VALUES (
        p_request_id, v_user, p_diagnostic_fee, p_labor_fee, COALESCE(p_parts_fee, 0), v_total, COALESCE(p_line_items, '{}'::jsonb), 'pending'
    )
    RETURNING id INTO v_quote_id;

    UPDATE public.service_requests
    SET status = 'quote_pending', updated_at = now()
    WHERE id = p_request_id;

    RETURN jsonb_build_object(
        'quotation_id', v_quote_id,
        'total_amount', v_total,
        'status', 'pending'
    );
END;
$$;

-- 6.8 `respond_to_quotation`, `set_primary_wallet`, `confirm_cash_settlement`
CREATE OR REPLACE FUNCTION public.respond_to_quotation(
    p_quotation_id UUID,
    p_decision TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_quote RECORD;
BEGIN
    IF v_user IS NULL OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active authentication session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user AND p.role = 'motorist'::public.user_role AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active motorist accounts can respond to quotations.';
    END IF;

    IF p_decision IS NULL OR p_decision NOT IN ('accepted', 'rejected') THEN
        RAISE EXCEPTION 'Decision must be accepted or rejected.';
    END IF;

    SELECT q.id, q.request_id, q.status AS quote_status, sr.motorist_id, sr.status AS req_status
    INTO v_quote
    FROM public.quotations q
    JOIN public.service_requests sr ON sr.id = q.request_id
    WHERE q.id = p_quotation_id
    FOR UPDATE OF q, sr;

    IF NOT FOUND OR v_quote.motorist_id <> v_user THEN
        RAISE EXCEPTION 'Only the requesting motorist can respond to quotations.';
    END IF;

    IF v_quote.quote_status <> 'pending' OR v_quote.req_status <> 'quote_pending' THEN
        RAISE EXCEPTION 'Quotation is no longer pending approval.';
    END IF;

    IF p_decision = 'accepted' THEN
        UPDATE public.quotations SET status = 'accepted', updated_at = now() WHERE id = p_quotation_id;
        UPDATE public.service_requests SET status = 'servicing', updated_at = now() WHERE id = v_quote.request_id;
        RETURN TRUE;
    ELSE
        UPDATE public.quotations SET status = 'rejected', updated_at = now() WHERE id = p_quotation_id;
        UPDATE public.service_requests SET status = 'diagnosing', updated_at = now() WHERE id = v_quote.request_id;
        RETURN FALSE;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_primary_wallet(p_wallet_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
BEGIN
    IF v_user IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active registered motorist session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = v_user AND p.role = 'motorist'::public.user_role AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Only active registered motorists can manage wallets.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.wallets WHERE id = p_wallet_id AND profile_id = v_user) THEN
        RAISE EXCEPTION 'Wallet not found or unauthorized.';
    END IF;

    UPDATE public.wallets SET is_primary = FALSE WHERE profile_id = v_user AND is_primary = TRUE;
    UPDATE public.wallets SET is_primary = TRUE WHERE id = p_wallet_id AND profile_id = v_user;
END;
$$;

CREATE OR REPLACE FUNCTION public.confirm_cash_settlement(p_request_id UUID, p_quotation_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_req RECORD;
    v_quote RECORD;
    v_tx_id UUID;
BEGIN
    IF v_user IS NULL OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active authentication session required.';
    END IF;

    SELECT id, motorist_id, mechanic_id, status
    INTO v_req
    FROM public.service_requests
    WHERE id = p_request_id
    FOR UPDATE;

    IF NOT FOUND OR (v_req.motorist_id <> v_user AND v_req.mechanic_id <> v_user) THEN
        RAISE EXCEPTION 'Unauthorized settlement request.';
    END IF;

    IF v_req.mechanic_id = v_user AND public.is_anonymous_user() THEN
        RAISE EXCEPTION 'Anonymous sessions cannot act as mechanics.';
    END IF;

    IF v_req.status NOT IN ('servicing', 'completed') THEN
        RAISE EXCEPTION 'Cash settlement requires servicing or completed status.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.transactions t
        WHERE t.request_id = p_request_id AND t.status = 'completed'
    ) THEN
        RAISE EXCEPTION 'Service request has already been settled.';
    END IF;

    SELECT id, total_amount
    INTO v_quote
    FROM public.quotations
    WHERE request_id = p_request_id
      AND (p_quotation_id IS NULL OR id = p_quotation_id)
      AND status = 'accepted'
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Accepted quotation required for settlement.';
    END IF;

    INSERT INTO public.transactions (
        request_id, quotation_id, amount, payment_method, status, gateway_transaction_id, metadata
    )
    VALUES (
        p_request_id, v_quote.id, v_quote.total_amount, 'Cash', 'completed',
        'CASH-' || replace(gen_random_uuid()::TEXT, '-', ''),
        jsonb_build_object('confirmed_by', v_user, 'channel', 'in_person_cash')
    )
    RETURNING id INTO v_tx_id;

    IF v_req.status = 'servicing' THEN
        UPDATE public.service_requests
        SET status = 'completed', completed_at = now(), updated_at = now()
        WHERE id = p_request_id;
    END IF;

    RETURN jsonb_build_object('transaction_id', v_tx_id, 'status', 'completed');
END;
$$;

-- 6.9 `submit_mechanic_verification`: strictly active non-anonymous `mechanic` only (removes `admin`)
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
    IF v_uid IS NULL OR public.is_anonymous_user() OR NOT public.is_active_session() THEN
        RAISE EXCEPTION 'Active technician session required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = v_uid
          AND p.role = 'mechanic'::public.user_role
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

-- ----------------------------------------------------------------------------
-- 7. Hardened Existing Admin RPCs (All Gated by `public.is_admin_mfa()`)
-- ----------------------------------------------------------------------------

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
    IF v_admin IS NULL OR NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'Only MFA-verified administrators can review mechanic verification.';
    END IF;
    IF p_mechanic_id IS NULL THEN
        RAISE EXCEPTION 'Target mechanic ID is required.';
    END IF;
    IF p_approved IS NULL OR p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION 'Approval decision and review reason are required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.profiles p
        JOIN public.mechanic_profiles mp ON mp.profile_id = p.id
        WHERE p.id = p_mechanic_id
          AND p.role = 'mechanic'::public.user_role
          AND p.is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Target account is not an active mechanic with a workshop profile.';
    END IF;

    SELECT mv.*
    INTO v_verif
    FROM public.mechanic_verifications mv
    WHERE mv.profile_id = p_mechanic_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No mechanic verification record found for target account.';
    END IF;

    IF p_approved THEN
        IF NULLIF(btrim(COALESCE(v_verif.nid_number, '')), '') IS NULL
           OR NULLIF(btrim(COALESCE(v_verif.trade_license_number, '')), '') IS NULL
           OR NULLIF(btrim(COALESCE(v_verif.nid_front_url, '')), '') IS NULL
           OR NULLIF(btrim(COALESCE(v_verif.nid_back_url, '')), '') IS NULL
           OR NULLIF(btrim(COALESCE(v_verif.trade_license_url, '')), '') IS NULL THEN
            RAISE EXCEPTION 'Cannot approve verification: NID front, NID back, and trade license documents are required.';
        END IF;

        IF NOT EXISTS (
            SELECT 1 FROM storage.objects o
            WHERE o.bucket_id = 'mechanic-verifications'
              AND o.name = v_verif.nid_front_url
              AND o.is_delete_marker = FALSE AND o.archived_at IS NULL
        ) OR NOT EXISTS (
            SELECT 1 FROM storage.objects o
            WHERE o.bucket_id = 'mechanic-verifications'
              AND o.name = v_verif.nid_back_url
              AND o.is_delete_marker = FALSE AND o.archived_at IS NULL
        ) OR NOT EXISTS (
            SELECT 1 FROM storage.objects o
            WHERE o.bucket_id = 'mechanic-verifications'
              AND o.name = v_verif.trade_license_url
              AND o.is_delete_marker = FALSE AND o.archived_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Cannot approve verification: one or more required documents are missing from private storage.';
        END IF;
    END IF;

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
        RAISE EXCEPTION 'Mechanic profile update failed.';
    END IF;

    UPDATE public.profiles
    SET is_nid_verified = p_approved,
        updated_at = now()
    WHERE id = p_mechanic_id;

    GET DIAGNOSTICS v_updated_rows = ROW_COUNT;
    IF v_updated_rows <> 1 THEN
        RAISE EXCEPTION 'Profile verification status update failed.';
    END IF;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        v_admin,
        'REVIEW_MECHANIC_VERIFICATION',
        'mechanic_profiles',
        p_mechanic_id,
        jsonb_build_object(
            'approved', p_approved,
            'reason', btrim(p_reason),
            'rejection_reason', CASE WHEN p_approved THEN NULL ELSE btrim(p_reason) END
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_user_role(p_target_user_id UUID, p_new_role TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_admin UUID := auth.uid();
    v_target_user RECORD;
    v_target_profile RECORD;
    v_active_admin_count INTEGER;
    v_now TIMESTAMPTZ := now();
BEGIN
    IF v_admin IS NULL OR NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'Only an MFA-verified platform administrator can change roles.';
    END IF;
    IF p_target_user_id IS NULL THEN
        RAISE EXCEPTION 'Target user ID is required.';
    END IF;
    IF p_new_role IS NULL OR p_new_role NOT IN ('motorist', 'mechanic', 'admin') THEN
        RAISE EXCEPTION 'Role must be motorist, mechanic, or admin.';
    END IF;

    SELECT id, is_anonymous
    INTO v_target_user
    FROM auth.users
    WHERE id = p_target_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Target Auth user not found.';
    END IF;

    IF COALESCE(v_target_user.is_anonymous, FALSE) THEN
        RAISE EXCEPTION 'Anonymous guest accounts cannot be assigned permanent roles via set_user_role.';
    END IF;

    SELECT id, role, is_active
    INTO v_target_profile
    FROM public.profiles
    WHERE id = p_target_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Target profile not found.';
    END IF;

    -- Prevent last-admin lockout when demoting an active admin
    IF v_target_profile.role = 'admin'::public.user_role
       AND p_new_role <> 'admin' THEN
        SELECT count(*)
        INTO v_active_admin_count
        FROM public.profiles
        WHERE role = 'admin'::public.user_role
          AND is_active = TRUE
          AND id <> p_target_user_id;

        IF v_active_admin_count < 1 THEN
            RAISE EXCEPTION 'Cannot demote the last active platform administrator.';
        END IF;
    END IF;

    -- Keep auth.users.raw_app_meta_data synchronized as non-authoritative metadata
    UPDATE auth.users
    SET raw_app_meta_data = COALESCE(raw_app_meta_data, '{}'::JSONB) || jsonb_build_object('user_role', p_new_role),
        updated_at = v_now
    WHERE id = p_target_user_id;

    UPDATE public.profiles
    SET role = p_new_role::public.user_role,
        session_not_before = v_now,
        updated_at = v_now
    WHERE id = p_target_user_id;

    IF v_target_profile.role = 'mechanic'::public.user_role
       AND p_new_role <> 'mechanic' THEN
        UPDATE public.mechanic_profiles
        SET is_on_duty = FALSE,
            updated_at = v_now
        WHERE profile_id = p_target_user_id;
    END IF;

    -- Invalidate target sessions & refresh tokens immediately on role change
    DELETE FROM auth.refresh_tokens WHERE user_id = p_target_user_id::TEXT;
    DELETE FROM auth.sessions WHERE user_id = p_target_user_id;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        v_admin,
        'SET_USER_ROLE',
        'profiles',
        p_target_user_id,
        jsonb_build_object(
            'previous_role', v_target_profile.role::TEXT,
            'new_role', p_new_role,
            'sessions_revoked_at', v_now
        )
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_override_service_request(
    p_request_id UUID,
    p_action TEXT,
    p_reason TEXT,
    p_metadata JSONB DEFAULT '{}'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_admin UUID := auth.uid();
    v_req RECORD;
    v_new_status TEXT;
    v_now TIMESTAMPTZ := now();
BEGIN
    IF v_admin IS NULL OR NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'Only MFA-verified administrators can override service requests.';
    END IF;
    IF p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION 'A non-empty audit reason is required.';
    END IF;
    IF p_action IS NULL OR p_action NOT IN ('cancel_request', 'force_complete', 'reassign_searching') THEN
        RAISE EXCEPTION 'Unsupported administrative action.';
    END IF;

    SELECT * INTO v_req FROM public.service_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Service request not found.';
    END IF;
    IF v_req.status IN ('completed', 'cancelled') THEN
        RAISE EXCEPTION 'Terminal requests cannot be overridden.';
    END IF;

    IF p_action = 'cancel_request' THEN
        v_new_status := 'cancelled';
        UPDATE public.service_requests
        SET status = 'cancelled',
            cancellation_reason = 'Admin override: ' || btrim(p_reason),
            cancelled_at = v_now,
            updated_at = v_now
        WHERE id = p_request_id;

        UPDATE public.dispatch_offers
        SET status = 'cancelled', responded_at = v_now
        WHERE request_id = p_request_id AND status = 'offered';

    ELSIF p_action = 'force_complete' THEN
        IF v_req.mechanic_id IS NULL OR v_req.status IN ('created', 'searching') THEN
            RAISE EXCEPTION 'Cannot force-complete an unassigned or searching service request.';
        END IF;
        v_new_status := 'completed';
        UPDATE public.service_requests
        SET status = 'completed',
            completed_at = v_now,
            updated_at = v_now
        WHERE id = p_request_id;

    ELSE
        v_new_status := 'searching';
        UPDATE public.service_requests
        SET status = 'searching',
            mechanic_id = NULL,
            assigned_at = NULL,
            arrived_at = NULL,
            updated_at = v_now
        WHERE id = p_request_id;

        UPDATE public.dispatch_offers
        SET status = 'cancelled', responded_at = v_now
        WHERE request_id = p_request_id AND status = 'offered';
    END IF;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        v_admin,
        'ADMIN_OVERRIDE_' || upper(p_action),
        'service_requests',
        p_request_id,
        jsonb_build_object(
            'reason', btrim(p_reason),
            'previous_status', v_req.status::TEXT,
            'new_status', v_new_status,
            'previous_mechanic_id', v_req.mechanic_id,
            'custom_metadata', COALESCE(p_metadata, '{}'::JSONB)
        )
    );

    RETURN jsonb_build_object(
        'request_id', p_request_id,
        'action', p_action,
        'previous_status', v_req.status::TEXT,
        'new_status', v_new_status,
        'admin_id', v_admin,
        'overridden_at', v_now
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 8. Nine (9) New `is_admin_mfa()`-Gated Admin RPCs (Initial Confirmed Scope)
-- ----------------------------------------------------------------------------

-- 8.1 admin_get_dashboard_metrics
CREATE OR REPLACE FUNCTION public.admin_get_dashboard_metrics(
    p_window_days INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_days INTEGER := LEAST(GREATEST(COALESCE(p_window_days, 30), 1), 365);
    v_since TIMESTAMPTZ := now() - make_interval(days => v_days);
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    RETURN jsonb_build_object(
        'window_days', v_days,
        'generated_at', now(),
        'users', jsonb_build_object(
            'total', (SELECT count(*) FROM public.profiles),
            'motorists', (SELECT count(*) FROM public.profiles WHERE role = 'motorist'::public.user_role),
            'mechanics', (SELECT count(*) FROM public.profiles WHERE role = 'mechanic'::public.user_role),
            'admins', (SELECT count(*) FROM public.profiles WHERE role = 'admin'::public.user_role),
            'suspended', (SELECT count(*) FROM public.profiles WHERE is_active = FALSE)
        ),
        'mechanics', jsonb_build_object(
            'verified', (SELECT count(*) FROM public.mechanic_profiles WHERE is_verified = TRUE),
            'on_duty', (SELECT count(*) FROM public.mechanic_profiles mp JOIN public.profiles p ON p.id = mp.profile_id WHERE mp.is_verified = TRUE AND mp.is_on_duty = TRUE AND p.is_active = TRUE),
            'pending_verifications', (SELECT count(*) FROM public.mechanic_verifications WHERE verified_at IS NULL AND rejection_reason IS NULL)
        ),
        'dispatches', jsonb_build_object(
            'active', (SELECT count(*) FROM public.service_requests WHERE status NOT IN ('completed', 'cancelled')),
            'searching', (SELECT count(*) FROM public.service_requests WHERE status = 'searching'),
            'completed_in_window', (SELECT count(*) FROM public.service_requests WHERE status = 'completed' AND created_at >= v_since),
            'cancelled_in_window', (SELECT count(*) FROM public.service_requests WHERE status = 'cancelled' AND created_at >= v_since)
        ),
        'financials', jsonb_build_object(
            'completed_count_in_window', (SELECT count(*) FROM public.transactions WHERE status = 'completed' AND created_at >= v_since),
            'gross_volume_bdt_in_window', COALESCE((SELECT SUM(amount) FROM public.transactions WHERE status = 'completed' AND created_at >= v_since), 0)
        )
    );
END;
$$;

-- 8.2 admin_list_verifications
CREATE OR REPLACE FUNCTION public.admin_list_verifications(
    p_status TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50,
    p_offset INTEGER DEFAULT 0
)
RETURNS TABLE (
    profile_id UUID,
    full_name TEXT,
    workshop_name TEXT,
    workshop_address TEXT,
    is_active BOOLEAN,
    is_verified BOOLEAN,
    verification_status TEXT,
    nid_number_masked TEXT,
    trade_license_number TEXT,
    nid_front_url TEXT,
    nid_back_url TEXT,
    trade_license_url TEXT,
    rejection_reason TEXT,
    verified_at TIMESTAMPTZ,
    verified_by UUID,
    submitted_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
    v_offset INTEGER := GREATEST(COALESCE(p_offset, 0), 0);
    v_status TEXT := lower(NULLIF(btrim(COALESCE(p_status, '')), ''));
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    IF v_status IS NOT NULL AND v_status NOT IN ('pending', 'approved', 'rejected') THEN
        RAISE EXCEPTION 'Invalid verification status filter (expected pending, approved, or rejected).';
    END IF;

    RETURN QUERY
    SELECT
        mv.profile_id,
        p.full_name,
        mp.workshop_name,
        mp.workshop_address,
        p.is_active,
        COALESCE(mp.is_verified, FALSE) AS is_verified,
        CASE
            WHEN mv.verified_at IS NOT NULL THEN 'approved'
            WHEN NULLIF(btrim(COALESCE(mv.rejection_reason, '')), '') IS NOT NULL THEN 'rejected'
            ELSE 'pending'
        END AS verification_status,
        CASE
            WHEN length(COALESCE(mv.nid_number, '')) >= 4
                THEN repeat('*', GREATEST(length(mv.nid_number) - 4, 0)) || right(mv.nid_number, 4)
            ELSE mv.nid_number
        END AS nid_number_masked,
        mv.trade_license_number,
        mv.nid_front_url,
        mv.nid_back_url,
        mv.trade_license_url,
        mv.rejection_reason,
        mv.verified_at,
        mv.verified_by,
        mv.created_at AS submitted_at,
        mv.updated_at
    FROM public.mechanic_verifications mv
    JOIN public.profiles p ON p.id = mv.profile_id
    LEFT JOIN public.mechanic_profiles mp ON mp.profile_id = mv.profile_id
    WHERE v_status IS NULL
       OR (v_status = 'approved' AND mv.verified_at IS NOT NULL)
       OR (v_status = 'rejected' AND mv.verified_at IS NULL AND NULLIF(btrim(COALESCE(mv.rejection_reason, '')), '') IS NOT NULL)
       OR (v_status = 'pending' AND mv.verified_at IS NULL AND NULLIF(btrim(COALESCE(mv.rejection_reason, '')), '') IS NULL)
    ORDER BY (mv.verified_at IS NULL AND mv.rejection_reason IS NULL) DESC, mv.updated_at DESC
    LIMIT v_limit OFFSET v_offset;
END;
$$;

-- 8.3 admin_list_users
CREATE OR REPLACE FUNCTION public.admin_list_users(
    p_role TEXT DEFAULT NULL,
    p_is_active BOOLEAN DEFAULT NULL,
    p_search TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50,
    p_offset INTEGER DEFAULT 0
)
RETURNS TABLE (
    id UUID,
    full_name TEXT,
    email TEXT,
    phone TEXT,
    role TEXT,
    is_active BOOLEAN,
    is_anonymous BOOLEAN,
    is_nid_verified BOOLEAN,
    workshop_name TEXT,
    mechanic_verified BOOLEAN,
    mechanic_on_duty BOOLEAN,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
    v_offset INTEGER := GREATEST(COALESCE(p_offset, 0), 0);
    v_role TEXT := lower(NULLIF(btrim(COALESCE(p_role, '')), ''));
    v_search TEXT := NULLIF(btrim(COALESCE(p_search, '')), '');
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    IF v_role IS NOT NULL AND v_role NOT IN ('motorist', 'mechanic', 'admin') THEN
        RAISE EXCEPTION 'Invalid role filter.';
    END IF;

    RETURN QUERY
    SELECT
        p.id,
        p.full_name,
        u.email::TEXT,
        p.phone,
        p.role::TEXT,
        p.is_active,
        COALESCE(u.is_anonymous, FALSE) AS is_anonymous,
        COALESCE(p.is_nid_verified, FALSE) AS is_nid_verified,
        mp.workshop_name,
        mp.is_verified AS mechanic_verified,
        mp.is_on_duty AS mechanic_on_duty,
        p.created_at,
        p.updated_at
    FROM public.profiles p
    LEFT JOIN auth.users u ON u.id = p.id
    LEFT JOIN public.mechanic_profiles mp ON mp.profile_id = p.id
    WHERE (v_role IS NULL OR p.role::TEXT = v_role)
      AND (p_is_active IS NULL OR p.is_active = p_is_active)
      AND (
          v_search IS NULL
          OR p.full_name ILIKE '%' || v_search || '%'
          OR COALESCE(u.email::TEXT, '') ILIKE '%' || v_search || '%'
          OR COALESCE(p.phone, '') ILIKE '%' || v_search || '%'
          OR COALESCE(mp.workshop_name, '') ILIKE '%' || v_search || '%'
      )
    ORDER BY p.created_at DESC NULLS LAST
    LIMIT v_limit OFFSET v_offset;
END;
$$;

-- 8.4 admin_set_user_active
CREATE OR REPLACE FUNCTION public.admin_set_user_active(
    p_target_user_id UUID,
    p_is_active BOOLEAN,
    p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_admin UUID := auth.uid();
    v_target RECORD;
    v_active_admin_count INTEGER;
    v_now TIMESTAMPTZ := now();
BEGIN
    IF v_admin IS NULL OR NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;
    IF p_target_user_id IS NULL OR p_is_active IS NULL THEN
        RAISE EXCEPTION 'Target user ID and active flag are required.';
    END IF;
    IF p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION 'A non-empty audit reason is required.';
    END IF;

    SELECT id, role, is_active
    INTO v_target
    FROM public.profiles
    WHERE id = p_target_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Target profile not found.';
    END IF;

    IF NOT p_is_active THEN
        IF p_target_user_id = v_admin THEN
            RAISE EXCEPTION 'Administrators cannot suspend their own active account.';
        END IF;

        IF v_target.role = 'admin'::public.user_role THEN
            SELECT count(*)
            INTO v_active_admin_count
            FROM public.profiles
            WHERE role = 'admin'::public.user_role
              AND is_active = TRUE
              AND id <> p_target_user_id;

            IF v_active_admin_count < 1 THEN
                RAISE EXCEPTION 'Cannot suspend the last active platform administrator.';
            END IF;
        END IF;
    END IF;

    UPDATE public.profiles
    SET is_active = p_is_active,
        session_not_before = CASE WHEN NOT p_is_active THEN v_now ELSE session_not_before END,
        updated_at = v_now
    WHERE id = p_target_user_id;

    IF NOT p_is_active THEN
        UPDATE public.mechanic_profiles
        SET is_on_duty = FALSE,
            updated_at = v_now
        WHERE profile_id = p_target_user_id;

        DELETE FROM auth.refresh_tokens WHERE user_id = p_target_user_id::TEXT;
        DELETE FROM auth.sessions WHERE user_id = p_target_user_id;
    END IF;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        v_admin,
        CASE WHEN p_is_active THEN 'REACTIVATE_USER' ELSE 'SUSPEND_USER' END,
        'profiles',
        p_target_user_id,
        jsonb_build_object(
            'previous_is_active', v_target.is_active,
            'new_is_active', p_is_active,
            'reason', btrim(p_reason),
            'sessions_revoked_at', CASE WHEN NOT p_is_active THEN v_now ELSE NULL END
        )
    );

    RETURN jsonb_build_object(
        'target_user_id', p_target_user_id,
        'is_active', p_is_active,
        'updated_at', v_now
    );
END;
$$;

-- 8.5 admin_list_dispatches
CREATE OR REPLACE FUNCTION public.admin_list_dispatches(
    p_status TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50,
    p_offset INTEGER DEFAULT 0
)
RETURNS TABLE (
    id UUID,
    request_code TEXT,
    status TEXT,
    fault_type TEXT,
    breakdown_address TEXT,
    latitude DOUBLE PRECISION,
    longitude DOUBLE PRECISION,
    search_radius_km NUMERIC,
    is_high_priority BOOLEAN,
    motorist_id UUID,
    motorist_name TEXT,
    mechanic_id UUID,
    workshop_name TEXT,
    created_at TIMESTAMPTZ,
    assigned_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    cancelled_at TIMESTAMPTZ,
    cancellation_reason TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
    v_offset INTEGER := GREATEST(COALESCE(p_offset, 0), 0);
    v_status TEXT := lower(NULLIF(btrim(COALESCE(p_status, '')), ''));
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    IF v_status IS NOT NULL AND v_status NOT IN (
        'created', 'searching', 'assigned', 'en_route', 'arrived',
        'diagnosing', 'quote_pending', 'servicing', 'completed', 'cancelled', 'active'
    ) THEN
        RAISE EXCEPTION 'Invalid dispatch status filter.';
    END IF;

    RETURN QUERY
    SELECT
        sr.id,
        sr.request_code,
        sr.status::TEXT,
        sr.fault_type,
        sr.breakdown_address,
        ST_Y(sr.breakdown_location::geometry)::DOUBLE PRECISION AS latitude,
        ST_X(sr.breakdown_location::geometry)::DOUBLE PRECISION AS longitude,
        sr.search_radius_km,
        sr.is_high_priority,
        sr.motorist_id,
        mp_user.full_name AS motorist_name,
        sr.mechanic_id,
        mech.workshop_name,
        sr.created_at,
        sr.assigned_at,
        sr.completed_at,
        sr.cancelled_at,
        sr.cancellation_reason
    FROM public.service_requests sr
    LEFT JOIN public.profiles mp_user ON mp_user.id = sr.motorist_id
    LEFT JOIN public.mechanic_profiles mech ON mech.profile_id = sr.mechanic_id
    WHERE v_status IS NULL
       OR (v_status = 'active' AND sr.status NOT IN ('completed', 'cancelled'))
       OR (v_status <> 'active' AND sr.status::TEXT = v_status)
    ORDER BY (sr.status NOT IN ('completed', 'cancelled')) DESC, sr.created_at DESC
    LIMIT v_limit OFFSET v_offset;
END;
$$;

-- 8.6 admin_list_active_mechanics (for Live Operations Radar)
CREATE OR REPLACE FUNCTION public.admin_list_active_mechanics(
    p_limit INTEGER DEFAULT 100,
    p_offset INTEGER DEFAULT 0
)
RETURNS TABLE (
    profile_id UUID,
    full_name TEXT,
    workshop_name TEXT,
    workshop_address TEXT,
    latitude DOUBLE PRECISION,
    longitude DOUBLE PRECISION,
    is_on_duty BOOLEAN,
    is_verified BOOLEAN,
    rating NUMERIC,
    total_rescues INTEGER,
    specializations TEXT[],
    vehicle_specializations TEXT[],
    has_active_job BOOLEAN,
    updated_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_limit, 100), 1), 200);
    v_offset INTEGER := GREATEST(COALESCE(p_offset, 0), 0);
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    RETURN QUERY
    SELECT
        mp.profile_id,
        p.full_name,
        mp.workshop_name,
        mp.workshop_address,
        CASE WHEN mp.current_location IS NOT NULL THEN ST_Y(mp.current_location::geometry)::DOUBLE PRECISION ELSE NULL END AS latitude,
        CASE WHEN mp.current_location IS NOT NULL THEN ST_X(mp.current_location::geometry)::DOUBLE PRECISION ELSE NULL END AS longitude,
        mp.is_on_duty,
        mp.is_verified,
        mp.rating,
        mp.total_rescues,
        mp.specializations,
        mp.vehicle_specializations,
        EXISTS (
            SELECT 1 FROM public.service_requests sr
            WHERE sr.mechanic_id = mp.profile_id
              AND sr.status IN ('assigned', 'en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing')
        ) AS has_active_job,
        mp.updated_at
    FROM public.mechanic_profiles mp
    JOIN public.profiles p ON p.id = mp.profile_id
    WHERE p.role = 'mechanic'::public.user_role
      AND p.is_active = TRUE
      AND mp.is_verified = TRUE
    ORDER BY mp.is_on_duty DESC, mp.updated_at DESC
    LIMIT v_limit OFFSET v_offset;
END;
$$;

-- 8.7 admin_list_transactions
CREATE OR REPLACE FUNCTION public.admin_list_transactions(
    p_status TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50,
    p_offset INTEGER DEFAULT 0
)
RETURNS TABLE (
    id UUID,
    request_id UUID,
    request_code TEXT,
    quotation_id UUID,
    amount NUMERIC,
    payment_method TEXT,
    status TEXT,
    gateway_transaction_id TEXT,
    motorist_id UUID,
    mechanic_id UUID,
    workshop_name TEXT,
    created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
    v_offset INTEGER := GREATEST(COALESCE(p_offset, 0), 0);
    v_status TEXT := lower(NULLIF(btrim(COALESCE(p_status, '')), ''));
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    IF v_status IS NOT NULL AND v_status NOT IN ('pending', 'completed', 'failed', 'refunded') THEN
        RAISE EXCEPTION 'Invalid transaction status filter.';
    END IF;

    RETURN QUERY
    SELECT
        t.id,
        t.request_id,
        sr.request_code,
        t.quotation_id,
        t.amount,
        t.payment_method,
        t.status::TEXT,
        t.gateway_transaction_id,
        sr.motorist_id,
        sr.mechanic_id,
        mp.workshop_name,
        t.created_at
    FROM public.transactions t
    LEFT JOIN public.service_requests sr ON sr.id = t.request_id
    LEFT JOIN public.mechanic_profiles mp ON mp.profile_id = sr.mechanic_id
    WHERE v_status IS NULL OR t.status::TEXT = v_status
    ORDER BY t.created_at DESC
    LIMIT v_limit OFFSET v_offset;
END;
$$;

-- 8.8 admin_upsert_rate_card
CREATE OR REPLACE FUNCTION public.admin_upsert_rate_card(
    p_fault_type TEXT,
    p_vehicle_type TEXT,
    p_base_diagnostic_fee NUMERIC,
    p_max_diagnostic_fee NUMERIC,
    p_currency TEXT DEFAULT 'BDT',
    p_reason TEXT DEFAULT 'Rate card update'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_admin UUID := auth.uid();
    v_fault TEXT := btrim(COALESCE(p_fault_type, ''));
    v_vehicle TEXT := btrim(COALESCE(p_vehicle_type, ''));
    v_currency TEXT := upper(COALESCE(NULLIF(btrim(p_currency), ''), 'BDT'));
    v_reason TEXT := btrim(COALESCE(p_reason, ''));
    v_card_id UUID;
BEGIN
    IF v_admin IS NULL OR NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;
    IF length(v_fault) < 2 THEN
        RAISE EXCEPTION 'Valid fault_type is required.';
    END IF;
    IF v_vehicle NOT IN ('Passenger Car', 'Motorcycle', 'Light Commercial') THEN
        RAISE EXCEPTION 'vehicle_type must be Passenger Car, Motorcycle, or Light Commercial.';
    END IF;
    IF p_base_diagnostic_fee IS NULL OR p_max_diagnostic_fee IS NULL
       OR p_base_diagnostic_fee < 0 OR p_max_diagnostic_fee < p_base_diagnostic_fee THEN
        RAISE EXCEPTION 'Invalid diagnostic fee range (0 <= base <= max required).';
    END IF;
    IF v_reason = '' THEN
        RAISE EXCEPTION 'A non-empty audit reason is required.';
    END IF;

    INSERT INTO public.standard_rate_cards (
        fault_type, vehicle_type, base_diagnostic_fee, max_diagnostic_fee, currency
    )
    VALUES (
        v_fault, v_vehicle, p_base_diagnostic_fee, p_max_diagnostic_fee, v_currency
    )
    ON CONFLICT (fault_type, vehicle_type) DO UPDATE SET
        base_diagnostic_fee = EXCLUDED.base_diagnostic_fee,
        max_diagnostic_fee = EXCLUDED.max_diagnostic_fee,
        currency = EXCLUDED.currency
    RETURNING id INTO v_card_id;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        v_admin,
        'UPSERT_RATE_CARD',
        'standard_rate_cards',
        v_card_id,
        jsonb_build_object(
            'fault_type', v_fault,
            'vehicle_type', v_vehicle,
            'base_diagnostic_fee', p_base_diagnostic_fee,
            'max_diagnostic_fee', p_max_diagnostic_fee,
            'currency', v_currency,
            'reason', v_reason
        )
    );

    RETURN jsonb_build_object(
        'id', v_card_id,
        'fault_type', v_fault,
        'vehicle_type', v_vehicle,
        'base_diagnostic_fee', p_base_diagnostic_fee,
        'max_diagnostic_fee', p_max_diagnostic_fee,
        'currency', v_currency
    );
END;
$$;

-- 8.9 admin_list_audit_logs
CREATE OR REPLACE FUNCTION public.admin_list_audit_logs(
    p_action TEXT DEFAULT NULL,
    p_target_entity TEXT DEFAULT NULL,
    p_limit INTEGER DEFAULT 50,
    p_offset INTEGER DEFAULT 0
)
RETURNS TABLE (
    id UUID,
    admin_id UUID,
    admin_name TEXT,
    action TEXT,
    target_entity TEXT,
    target_id UUID,
    payload JSONB,
    created_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_limit INTEGER := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
    v_offset INTEGER := GREATEST(COALESCE(p_offset, 0), 0);
    v_action TEXT := NULLIF(btrim(COALESCE(p_action, '')), '');
    v_entity TEXT := NULLIF(btrim(COALESCE(p_target_entity, '')), '');
BEGIN
    IF NOT public.is_admin_mfa() THEN
        RAISE EXCEPTION 'MFA-verified administrator access required.';
    END IF;

    RETURN QUERY
    SELECT
        l.id,
        l.admin_id,
        p.full_name AS admin_name,
        l.action,
        l.target_entity,
        l.target_id,
        l.payload,
        l.created_at
    FROM public.admin_audit_logs l
    LEFT JOIN public.profiles p ON p.id = l.admin_id
    WHERE (v_action IS NULL OR l.action = v_action)
      AND (v_entity IS NULL OR l.target_entity = v_entity)
    ORDER BY l.created_at DESC
    LIMIT v_limit OFFSET v_offset;
END;
$$;

-- 8.10 Service-role-only helper for `admin-revoke-session` Edge Function
-- Atomically advances session_not_before, clears live sessions & refresh tokens,
-- and writes an immutable audit log entry. Never granted to anon/authenticated.
CREATE OR REPLACE FUNCTION public._internal_revoke_user_sessions(
    p_admin_id UUID,
    p_target_user_id UUID,
    p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
    v_reason TEXT := btrim(COALESCE(p_reason, ''));
    v_cutoff TIMESTAMPTZ := now();
    v_sessions_deleted INTEGER := 0;
    v_tokens_deleted INTEGER := 0;
BEGIN
    IF p_admin_id IS NULL OR p_target_user_id IS NULL THEN
        RAISE EXCEPTION 'admin_id and target_user_id are required.';
    END IF;
    IF length(v_reason) < 3 THEN
        RAISE EXCEPTION 'A revocation reason (at least 3 characters) is required.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.profiles
        WHERE id = p_admin_id AND role = 'admin' AND is_active = TRUE
    ) THEN
        RAISE EXCEPTION 'Valid active administrator required.';
    END IF;

    UPDATE public.profiles
    SET session_not_before = v_cutoff,
        updated_at = v_cutoff
    WHERE id = p_target_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Target user profile not found.';
    END IF;

    DELETE FROM auth.refresh_tokens
    WHERE user_id = p_target_user_id::TEXT;
    GET DIAGNOSTICS v_tokens_deleted = ROW_COUNT;

    DELETE FROM auth.sessions
    WHERE user_id = p_target_user_id;
    GET DIAGNOSTICS v_sessions_deleted = ROW_COUNT;

    INSERT INTO public.admin_audit_logs (admin_id, action, target_entity, target_id, payload)
    VALUES (
        p_admin_id,
        'REVOKE_USER_SESSION',
        'profiles',
        p_target_user_id,
        jsonb_build_object(
            'reason', v_reason,
            'session_not_before', v_cutoff,
            'sessions_deleted', v_sessions_deleted,
            'refresh_tokens_deleted', v_tokens_deleted
        )
    );

    RETURN jsonb_build_object(
        'revoked', TRUE,
        'target_user_id', p_target_user_id,
        'session_not_before', v_cutoff,
        'sessions_deleted', v_sessions_deleted,
        'refresh_tokens_deleted', v_tokens_deleted
    );
END;
$$;

-- ----------------------------------------------------------------------------
-- 9. Strict Function Execute Grants & Revokes
-- ----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.is_anonymous_user() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_active_session() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_admin_mfa() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_my_account_context() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.protect_profile_privileged_fields() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.protect_mechanic_privileged_fields() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.check_service_request_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.find_eligible_mechanics(GEOGRAPHY, DOUBLE PRECISION, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._internal_revoke_user_sessions(UUID, UUID, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._internal_revoke_user_sessions(UUID, UUID, TEXT) TO service_role;

REVOKE ALL ON FUNCTION public.admin_get_dashboard_metrics(INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_list_verifications(TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_list_users(TEXT, BOOLEAN, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_user_active(UUID, BOOLEAN, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_list_dispatches(TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_list_active_mechanics(INTEGER, INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_list_transactions(TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_upsert_rate_card(TEXT, TEXT, NUMERIC, NUMERIC, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_list_audit_logs(TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.is_anonymous_user() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_active_session() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin_mfa() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_my_account_context() TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.admin_get_dashboard_metrics(INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_verifications(TEXT, INTEGER, INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_users(TEXT, BOOLEAN, TEXT, INTEGER, INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_set_user_active(UUID, BOOLEAN, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_dispatches(TEXT, INTEGER, INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_active_mechanics(INTEGER, INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_transactions(TEXT, INTEGER, INTEGER) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_upsert_rate_card(TEXT, TEXT, NUMERIC, NUMERIC, TEXT, TEXT) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_list_audit_logs(TEXT, TEXT, INTEGER, INTEGER) TO authenticated, service_role;
