-- ============================================================================
-- ROADIX Migration 15: Disable Anonymous Guest Access (Additive, Non-Destructive)
-- ============================================================================
-- Security Summary:
-- 1. Hardens `public.is_active_session()` to unconditionally return FALSE
--    when `public.is_anonymous_user()` is TRUE. This blocks all anonymous
--    sessions from executing active-session-gated RPCs and RLS mutations
--    (including service_requests creation/updates, profiles updates, storage
--    uploads, and mechanic/admin operations) even if Supabase Auth's anonymous
--    provider were temporarily re-enabled.
-- 2. Tightens `profiles_insert_own` to reject anonymous direct inserts without
--    blocking newly registered (non-anonymous) Motorists who do not yet have a
--    `public.profiles` row.
-- 3. Non-destructive: does NOT drop any columns (`callback_phone` preserved),
--    does NOT delete any historical user or request rows, and preserves
--    `handle_new_user()`, `is_admin()`, `is_admin_mfa()`, and all registered
--    Motorist & Mechanic workflows unchanged.
-- ============================================================================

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

    -- Guest Login disabled: reject all anonymous sessions unconditionally.
    IF public.is_anonymous_user() THEN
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

    -- Microsecond-safe revocation boundary (preserved verbatim from Migration 13).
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

REVOKE ALL ON FUNCTION public.is_active_session() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_active_session() TO authenticated, service_role;

-- Block direct anonymous INSERTs and self-UPDATEs on `public.profiles` while
-- still allowing newly registered non-anonymous motorists/mechanics.
DROP POLICY IF EXISTS profiles_insert_own ON public.profiles;
CREATE POLICY profiles_insert_own ON public.profiles
    FOR INSERT TO authenticated
    WITH CHECK (
        id = (SELECT auth.uid())
        AND (user_id IS NULL OR user_id = (SELECT auth.uid()))
        AND role = 'motorist'::public.user_role
        AND COALESCE(is_nid_verified, FALSE) = FALSE
        AND is_active = TRUE
        AND NOT public.is_anonymous_user()
    );

DROP POLICY IF EXISTS profiles_update_own_or_admin ON public.profiles;
CREATE POLICY profiles_update_own_or_admin ON public.profiles
    FOR UPDATE TO authenticated
    USING (
        ((id = (SELECT auth.uid())) AND public.is_active_session())
        OR public.is_admin_mfa()
    )
    WITH CHECK (
        (
            (id = (SELECT auth.uid()))
            AND public.is_active_session()
            AND NOT public.is_anonymous_user()
        )
        OR public.is_admin_mfa()
    );

-- Split `rate_cards_admin_write` (FOR ALL) into INSERT/UPDATE/DELETE so
-- `authenticated` SELECT only evaluates `rate_cards_select_all` (eliminates
-- Supabase Advisor `multiple_permissive_policies` warning).
DROP POLICY IF EXISTS rate_cards_admin_write ON public.standard_rate_cards;
CREATE POLICY rate_cards_admin_insert ON public.standard_rate_cards
    FOR INSERT TO authenticated
    WITH CHECK (public.is_admin_mfa());

CREATE POLICY rate_cards_admin_update ON public.standard_rate_cards
    FOR UPDATE TO authenticated
    USING (public.is_admin_mfa())
    WITH CHECK (public.is_admin_mfa());

CREATE POLICY rate_cards_admin_delete ON public.standard_rate_cards
    FOR DELETE TO authenticated
    USING (public.is_admin_mfa());
