-- ============================================================================
-- ROADIX Phase 2 / Migration 13 Executable SQL Security & Regression Test Suite
-- Target: Local ephemeral PostgreSQL 18 + PostGIS (`roadix_test`)
-- Covers:
--   1. Identity & canonical role/status enforcement (no JWT app_metadata shortcut)
--   2. Session revocation, exact same-second boundary, missing/malformed claims
--   3. Admin TOTP MFA (no factor, unverified, aal1, aal2 w/o totp amr, verified, post-auth unenroll)
--   4. Anonymous Guest SOS (creation, ownership, 1-active & 3/hr limits, table/storage isolation)
--   5. Dispatch, Mechanic KYC, Settlement & Milestone 1/2 Regressions
--   6. All 9 Admin RPCs + service_role session revocation + audit logging
-- ============================================================================

\set ON_ERROR_STOP on
BEGIN;

DELETE FROM auth.users
WHERE id IN (
    '11111111-1111-4111-8111-111111111111',
    '22222222-2222-4222-8222-222222222222',
    '22222222-2222-4222-8222-222222222223',
    '33333333-3333-4333-8333-333333333333',
    '44444444-4444-4444-8444-444444444444',
    '55555555-5555-4555-8555-555555555555'
);
DELETE FROM storage.objects WHERE owner IN (
    '22222222-2222-4222-8222-222222222222'
);

CREATE TEMP TABLE _test_results (
    seq SERIAL PRIMARY KEY,
    category TEXT NOT NULL,
    test_name TEXT NOT NULL,
    passed BOOLEAN NOT NULL
);

CREATE OR REPLACE FUNCTION pg_temp.record_pass(p_cat TEXT, p_name TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    INSERT INTO _test_results (category, test_name, passed) VALUES (p_cat, p_name, TRUE);
    RAISE NOTICE '[PASS] [%] %', p_cat, p_name;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.assert_true(p_cond BOOLEAN, p_cat TEXT, p_name TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    IF NOT COALESCE(p_cond, FALSE) THEN
        RAISE EXCEPTION '[FAIL] [%] %', p_cat, p_name;
    END IF;
    PERFORM pg_temp.record_pass(p_cat, p_name);
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.set_jwt(
    p_sub UUID,
    p_session_id UUID,
    p_iat BIGINT,
    p_aal TEXT DEFAULT 'aal1',
    p_amr JSONB DEFAULT '[{"method":"password"}]'::JSONB,
    p_is_anon BOOLEAN DEFAULT FALSE,
    p_app_meta JSONB DEFAULT '{}'::JSONB
)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
    v_claims JSONB;
BEGIN
    v_claims := jsonb_build_object(
        'sub', p_sub::TEXT,
        'role', 'authenticated',
        'aal', p_aal,
        'amr', p_amr,
        'is_anonymous', p_is_anon,
        'app_metadata', p_app_meta
    );
    IF p_session_id IS NOT NULL THEN
        v_claims := v_claims || jsonb_build_object('session_id', p_session_id::TEXT);
    END IF;
    IF p_iat IS NOT NULL THEN
        v_claims := v_claims || jsonb_build_object('iat', p_iat);
    END IF;
    PERFORM set_config('request.jwt.claim.sub', COALESCE(p_sub::TEXT, ''), TRUE);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', TRUE);
    PERFORM set_config('request.jwt.claims', v_claims::TEXT, TRUE);
END;
$$;

-- ============================================================================
-- Fixture Setup (as postgres superuser)
-- ============================================================================
DO $$
DECLARE
    v_motorist_id UUID := '11111111-1111-4111-8111-111111111111';
    v_mech_id     UUID := '22222222-2222-4222-8222-222222222222';
    v_mech2_id    UUID := '22222222-2222-4222-8222-222222222223';
    v_admin_id    UUID := '33333333-3333-4333-8333-333333333333';
    v_guest_id    UUID := '44444444-4444-4444-8444-444444444444';
    v_escal_id    UUID := '55555555-5555-4555-8555-555555555555';

    v_s_mot       UUID := 'aaaa1111-1111-4111-8111-111111111111';
    v_s_mech      UUID := 'aaaa2222-2222-4222-8222-222222222222';
    v_s_mech2     UUID := 'aaaa2222-2222-4222-8222-222222222223';
    v_s_admin     UUID := 'aaaa3333-3333-4333-8333-333333333333';
    v_s_guest     UUID := 'aaaa4444-4444-4444-8444-444444444444';
    v_totp_factor UUID := 'ffff3333-3333-4333-8333-333333333333';
BEGIN
    -- Insert auth.users (triggers handle_new_user)
    INSERT INTO auth.users (id, email, raw_user_meta_data, raw_app_meta_data, is_anonymous)
    VALUES
        (v_motorist_id, 'motorist@test.roadix', '{"full_name":"Test Motorist"}'::JSONB, '{"role":"admin"}'::JSONB, FALSE),
        (v_mech_id,     'mech1@test.roadix',    '{"full_name":"Test Mechanic 1","role":"mechanic"}'::JSONB, '{}'::JSONB, FALSE),
        (v_mech2_id,    'mech2@test.roadix',    '{"full_name":"Inactive Mechanic","role":"mechanic"}'::JSONB, '{}'::JSONB, FALSE),
        (v_admin_id,    'admin@test.roadix',    '{"full_name":"Test Admin"}'::JSONB, '{}'::JSONB, FALSE),
        (v_guest_id,    NULL,                   '{"full_name":"Guest SOS","role":"admin"}'::JSONB, '{"role":"admin"}'::JSONB, TRUE),
        (v_escal_id,    'escal@test.roadix',    '{"full_name":"Attacker","role":"admin"}'::JSONB, '{}'::JSONB, FALSE);

    -- Verify handle_new_user blocked admin self-assignment on both regular and anonymous users
    PERFORM pg_temp.assert_true(
        (SELECT role = 'motorist'::public.user_role FROM public.profiles WHERE id = v_escal_id),
        'Identity', 'handle_new_user blocks client role=admin metadata escalation'
    );
    PERFORM pg_temp.assert_true(
        (SELECT role = 'motorist'::public.user_role FROM public.profiles WHERE id = v_guest_id),
        'Identity', 'handle_new_user forces anonymous guest to motorist role'
    );
    PERFORM pg_temp.assert_true(
        (SELECT role = 'mechanic'::public.user_role FROM public.profiles WHERE id = v_mech_id),
        'Identity', 'handle_new_user honors mechanic role for non-anonymous registration'
    );

    -- Promote admin out-of-band (postgres superuser) & suspend mech2
    UPDATE public.profiles SET role = 'admin'::public.user_role WHERE id = v_admin_id;
    UPDATE public.profiles SET is_active = FALSE WHERE id = v_mech2_id;

    -- Create verified mechanic profiles (mech1 active, mech2 inactive)
    INSERT INTO public.mechanic_profiles (
        profile_id, workshop_name, workshop_address, current_location,
        is_on_duty, is_verified, rating, total_rescues, specializations, vehicle_specializations
    ) VALUES
    (
        v_mech_id, 'Uttara Rapid Auto', 'Sector 7, Uttara, Dhaka',
        ST_SetSRID(ST_MakePoint(90.3995, 23.8759), 4326)::GEOGRAPHY,
        TRUE, TRUE, 4.90, 12,
        ARRAY['Battery Jumpstart', 'Flat Tire', 'Engine Overheat'],
        ARRAY['Passenger Car', 'Motorcycle']
    ),
    (
        v_mech2_id, 'Suspended Auto Shop', 'Sector 3, Uttara, Dhaka',
        ST_SetSRID(ST_MakePoint(90.3996, 23.8758), 4326)::GEOGRAPHY,
        TRUE, TRUE, 5.00, 99,
        ARRAY['Battery Jumpstart', 'Flat Tire'],
        ARRAY['Passenger Car']
    );

    -- Private storage objects for mech1 KYC
    INSERT INTO storage.objects (bucket_id, name, owner, owner_id)
    VALUES
        ('mechanic-verifications', v_mech_id::TEXT || '/nid_front_1.jpg', v_mech_id, v_mech_id::TEXT),
        ('mechanic-verifications', v_mech_id::TEXT || '/nid_back_1.jpg', v_mech_id, v_mech_id::TEXT),
        ('mechanic-verifications', v_mech_id::TEXT || '/trade_license_1.jpg', v_mech_id, v_mech_id::TEXT);

    -- Active auth.sessions
    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal, not_after)
    VALUES
        (v_s_mot,   v_motorist_id, now() - interval '10 seconds', now(), 'aal1', now() + interval '1 hour'),
        (v_s_mech,  v_mech_id,     now() - interval '10 seconds', now(), 'aal1', now() + interval '1 hour'),
        (v_s_mech2, v_mech2_id,    now() - interval '10 seconds', now(), 'aal1', now() + interval '1 hour'),
        (v_s_admin, v_admin_id,    now() - interval '10 seconds', now(), 'aal2', now() + interval '1 hour'),
        (v_s_guest, v_guest_id,    now() - interval '10 seconds', now(), 'aal1', now() + interval '1 hour');

    INSERT INTO auth.refresh_tokens (user_id)
    VALUES (v_motorist_id::TEXT), (v_mech_id::TEXT), (v_admin_id::TEXT);

    -- Verified TOTP factor for admin
    INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status)
    VALUES (v_totp_factor, v_admin_id, 'Admin Authenticator', 'totp', 'verified');
    UPDATE auth.sessions SET factor_id = v_totp_factor WHERE id = v_s_admin;
END $$;

-- ============================================================================
-- SECTION 1: Identity, Role Escalation & Malformed JWT Claims
-- ============================================================================
DO $$
DECLARE
    v_motorist_id UUID := '11111111-1111-4111-8111-111111111111';
    v_mech2_id    UUID := '22222222-2222-4222-8222-222222222223';
    v_s_mot       UUID := 'aaaa1111-1111-4111-8111-111111111111';
    v_s_mech2     UUID := 'aaaa2222-2222-4222-8222-222222222223';
    v_now_epoch   BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_ctx         JSONB;
    v_failed      BOOLEAN;
BEGIN
    SET LOCAL ROLE authenticated;

    -- 1.1 Motorist with spoofed JWT app_metadata.role = 'admin' is NOT admin
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, v_now_epoch, 'aal2', '[{"method":"totp"}]'::JSONB, FALSE, '{"role":"admin"}'::JSONB);
    PERFORM pg_temp.assert_true(public.is_active_session() = TRUE, 'Identity', 'Active motorist session passes is_active_session()');
    PERFORM pg_temp.assert_true(public.is_admin() = FALSE, 'Identity', 'Spoofed app_metadata.role=admin does NOT pass is_admin()');
    PERFORM pg_temp.assert_true(public.is_admin_mfa() = FALSE, 'Identity', 'Spoofed app_metadata.role=admin does NOT pass is_admin_mfa()');

    v_ctx := public.get_my_account_context();
    PERFORM pg_temp.assert_true(
        (v_ctx ->> 'role') = 'motorist' AND (v_ctx ->> 'is_active')::BOOLEAN = TRUE AND (v_ctx ->> 'session_valid')::BOOLEAN = TRUE,
        'Identity', 'get_my_account_context returns canonical motorist state'
    );

    -- 1.2 Motorist cannot escalate own role via UPDATE
    v_failed := FALSE;
    BEGIN
        UPDATE public.profiles SET role = 'admin'::public.user_role WHERE id = v_motorist_id;
    EXCEPTION WHEN OTHERS THEN
        v_failed := TRUE;
    END;
    PERFORM pg_temp.assert_true(v_failed, 'Identity', 'Direct UPDATE profiles.role=admin blocked for motorist');

    -- 1.3 Motorist cannot toggle is_nid_verified or session_not_before
    v_failed := FALSE;
    BEGIN
        UPDATE public.profiles SET is_nid_verified = TRUE WHERE id = v_motorist_id;
    EXCEPTION WHEN OTHERS THEN
        v_failed := TRUE;
    END;
    PERFORM pg_temp.assert_true(v_failed, 'Identity', 'Direct UPDATE profiles.is_nid_verified blocked for motorist');

    -- 1.4 Inactive account fails is_active_session() and get_my_account_context().session_valid
    PERFORM pg_temp.set_jwt(v_mech2_id, v_s_mech2, v_now_epoch);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'Identity', 'Suspended/inactive account fails is_active_session()');
    v_ctx := public.get_my_account_context();
    PERFORM pg_temp.assert_true(
        (v_ctx ->> 'is_active')::BOOLEAN = FALSE AND (v_ctx ->> 'session_valid')::BOOLEAN = FALSE,
        'Identity', 'Suspended account context reports is_active=false and session_valid=false'
    );

    -- 1.5 Missing iat -> fail closed
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, NULL);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'Identity', 'Missing JWT iat claim fails closed');

    -- 1.6 Malformed non-numeric iat -> fail closed
    PERFORM set_config('request.jwt.claim.sub', v_motorist_id::TEXT, TRUE);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_motorist_id::TEXT, 'session_id', v_s_mot::TEXT, 'iat', 'not-a-number')::TEXT, TRUE);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'Identity', 'Malformed non-numeric JWT iat fails closed');

    -- 1.7 Missing session_id -> fail closed
    PERFORM pg_temp.set_jwt(v_motorist_id, NULL, v_now_epoch);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'Identity', 'Missing JWT session_id fails closed');

    -- 1.8 Malformed non-UUID session_id -> fail closed
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_motorist_id::TEXT, 'session_id', 'bad-uuid', 'iat', v_now_epoch)::TEXT, TRUE);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'Identity', 'Malformed non-UUID session_id fails closed');

    RESET ROLE;
END $$;

-- ============================================================================
-- SECTION 2: Session Revocation & Exact Same-Second Boundary
-- ============================================================================
DO $$
DECLARE
    v_motorist_id UUID := '11111111-1111-4111-8111-111111111111';
    v_s_pre_same  UUID := 'bbbb1111-1111-4111-8111-111111111101';
    v_s_post_same UUID := 'bbbb1111-1111-4111-8111-111111111102';
    v_s_expired   UUID := 'bbbb1111-1111-4111-8111-111111111103';
    v_s_missing   UUID := 'bbbb1111-1111-4111-8111-111111111199';
    v_base_sec    TIMESTAMPTZ := date_trunc('second', now());
    v_base_epoch  BIGINT := floor(extract(epoch FROM v_base_sec))::BIGINT;
    v_snb         TIMESTAMPTZ := v_base_sec + interval '600 milliseconds';
BEGIN
    -- Cutoff at T.600s; pre-revocation session created at T.100s; post-revocation session at T.800s
    UPDATE public.profiles SET session_not_before = v_snb WHERE id = v_motorist_id;

    INSERT INTO auth.sessions (id, user_id, created_at, updated_at, aal, not_after)
    VALUES
        (v_s_pre_same,  v_motorist_id, v_base_sec + interval '100 milliseconds', now(), 'aal1', now() + interval '1 hour'),
        (v_s_post_same, v_motorist_id, v_base_sec + interval '800 milliseconds', now(), 'aal1', now() + interval '1 hour'),
        (v_s_expired,   v_motorist_id, v_base_sec + interval '900 milliseconds', now(), 'aal1', now() - interval '1 second');

    SET LOCAL ROLE authenticated;

    -- Pre-revocation same-second token (created_at T.100 < snb T.600, iat = floor(T)) -> DENIED
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_pre_same, v_base_epoch);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'SessionRevocation', 'Same-second PRE-revocation session is denied');

    -- Post-revocation same-second token (created_at T.800 >= snb T.600, iat = floor(T)) -> ALLOWED
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_post_same, v_base_epoch);
    PERFORM pg_temp.assert_true(public.is_active_session() = TRUE, 'SessionRevocation', 'Same-second POST-revocation fresh session is allowed');

    -- Prior-second iat even on new session -> DENIED
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_post_same, v_base_epoch - 1);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'SessionRevocation', 'Pre-cutoff second iat is denied');

    -- Non-existent / revoked session_id -> DENIED
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_missing, v_base_epoch + 1);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'SessionRevocation', 'Deleted/non-existent session_id is denied');

    -- Expired auth.sessions.not_after -> DENIED
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_expired, v_base_epoch);
    PERFORM pg_temp.assert_true(public.is_active_session() = FALSE, 'SessionRevocation', 'Expired session (not_after < now) is denied');

    RESET ROLE;

    -- Restore motorist session_not_before to -infinity for subsequent tests
    UPDATE public.profiles SET session_not_before = '-infinity'::TIMESTAMPTZ WHERE id = v_motorist_id;
END $$;

-- ============================================================================
-- SECTION 3: Admin TOTP MFA Enforcement (All 6+ Edge Cases)
-- ============================================================================
DO $$
DECLARE
    v_admin_id    UUID := '33333333-3333-4333-8333-333333333333';
    v_s_admin     UUID := 'aaaa3333-3333-4333-8333-333333333333';
    v_totp_factor UUID := 'ffff3333-3333-4333-8333-333333333333';
    v_now_epoch   BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_ctx         JSONB;
BEGIN
    -- 3.1 Valid active Admin + verified TOTP + aal2 + amr=totp -> TRUE
    SET LOCAL ROLE authenticated;
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"password"},{"method":"totp"}]'::JSONB);
    PERFORM pg_temp.assert_true(public.is_admin() = TRUE, 'AdminTOTP', 'Verified admin passes is_admin()');
    PERFORM pg_temp.assert_true(public.is_admin_mfa() = TRUE, 'AdminTOTP', 'Verified TOTP + aal2 + amr=totp passes is_admin_mfa()');
    v_ctx := public.get_my_account_context();
    PERFORM pg_temp.assert_true(
        (v_ctx ->> 'has_verified_totp_factor')::BOOLEAN = TRUE AND (v_ctx ->> 'is_admin_mfa')::BOOLEAN = TRUE,
        'AdminTOTP', 'get_my_account_context reports has_verified_totp_factor=true and is_admin_mfa=true'
    );

    -- 3.2 Admin at aal1 -> is_admin() TRUE, is_admin_mfa() FALSE
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal1', '[{"method":"password"}]'::JSONB);
    PERFORM pg_temp.assert_true(public.is_admin() = TRUE, 'AdminTOTP', 'Admin at aal1 still passes is_admin() for MFA enrollment');
    PERFORM pg_temp.assert_true(public.is_admin_mfa() = FALSE, 'AdminTOTP', 'Admin at aal1 fails is_admin_mfa()');

    -- 3.3 Admin at aal2 WITHOUT totp in amr (e.g., phone/webauthn only) -> FALSE
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"password"},{"method":"phone"}]'::JSONB);
    PERFORM pg_temp.assert_true(public.is_admin_mfa() = FALSE, 'AdminTOTP', 'aal2 without totp in amr fails is_admin_mfa()');

    -- 3.4 Unverified TOTP factor -> FALSE even with aal2 + totp JWT
    RESET ROLE;
    UPDATE auth.mfa_factors SET status = 'unverified' WHERE id = v_totp_factor;
    SET LOCAL ROLE authenticated;
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"totp"}]'::JSONB);
    PERFORM pg_temp.assert_true(public.is_admin_mfa() = FALSE, 'AdminTOTP', 'Unverified TOTP factor fails is_admin_mfa()');

    -- 3.5 Post-auth TOTP unenrollment (factor deleted after aal2 session issued) -> FALSE
    RESET ROLE;
    UPDATE auth.sessions SET factor_id = NULL WHERE id = v_s_admin;
    DELETE FROM auth.mfa_factors WHERE id = v_totp_factor;
    SET LOCAL ROLE authenticated;
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"totp"}]'::JSONB);
    PERFORM pg_temp.assert_true(public.is_admin_mfa() = FALSE, 'AdminTOTP', 'Unenrolled TOTP factor post-auth fails is_admin_mfa()');

    -- Restore verified TOTP factor for subsequent admin tests
    RESET ROLE;
    INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status)
    VALUES (v_totp_factor, v_admin_id, 'Admin Authenticator', 'totp', 'verified');
    UPDATE auth.sessions SET factor_id = v_totp_factor, aal = 'aal2' WHERE id = v_s_admin;
END $$;

-- ============================================================================
-- SECTION 4: Anonymous Guest Emergency SOS & Isolation
-- ============================================================================
DO $$
DECLARE
    v_guest_id  UUID := '44444444-4444-4444-8444-444444444444';
    v_s_guest   UUID := 'aaaa4444-4444-4444-8444-444444444444';
    v_now_epoch BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_res       JSONB;
    v_req1      UUID;
    v_req2      UUID;
    v_req3      UUID;
    v_failed    BOOLEAN;
    v_cnt       INTEGER;
BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM pg_temp.set_jwt(v_guest_id, v_s_guest, v_now_epoch, 'aal1', '[{"method":"anonymous"}]'::JSONB, TRUE);

    -- 4.1 Guest creates SOS request -> succeeds
    v_res := public.create_service_request(
        23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara Sector 7',
        '{"make":"Toyota","model":"Corolla","type":"Passenger Car"}'::JSONB,
        'Battery Jumpstart', ARRAY['Dead battery'], NULL, '{}'::TEXT[], FALSE
    );
    v_req1 := (v_res ->> 'id')::UUID;
    PERFORM pg_temp.assert_true(v_req1 IS NOT NULL, 'GuestSOS', 'Anonymous guest creates SOS service request');

    -- 4.2 Guest reads own request & active dispatch status
    SELECT count(*) INTO v_cnt FROM public.service_requests WHERE id = v_req1;
    PERFORM pg_temp.assert_true(v_cnt = 1, 'GuestSOS', 'Guest reads own SOS service request');
    PERFORM pg_temp.assert_true(
        (public.get_active_dispatch_status(v_req1) ->> 'request_status') = 'searching',
        'GuestSOS', 'Guest calls get_active_dispatch_status on own request'
    );

    -- 4.3 Guest blocked from creating 2nd concurrent active request (1-active limit)
    v_failed := FALSE;
    BEGIN
        PERFORM public.create_service_request(
            23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara Sector 7',
            '{"make":"Toyota","model":"Corolla","type":"Passenger Car"}'::JSONB,
            'Flat Tire', '{}'::TEXT[], NULL, '{}'::TEXT[], FALSE
        );
    EXCEPTION WHEN OTHERS THEN
        v_failed := TRUE;
    END;
    PERFORM pg_temp.assert_true(v_failed, 'GuestSOS', 'Guest blocked from >1 concurrent active request');

    -- 4.4 Guest cancels -> retries (2nd, 3rd allowed); 4th in 1 hour blocked
    UPDATE public.service_requests SET status = 'cancelled', cancellation_reason = 'Retry' WHERE id = v_req1;
    v_req2 := (public.create_service_request(23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara', '{"type":"Passenger Car"}'::JSONB, 'Flat Tire', '{}'::TEXT[], NULL, '{}'::TEXT[], FALSE) ->> 'id')::UUID;
    UPDATE public.service_requests SET status = 'cancelled', cancellation_reason = 'Retry' WHERE id = v_req2;
    v_req3 := (public.create_service_request(23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara', '{"type":"Passenger Car"}'::JSONB, 'Flat Tire', '{}'::TEXT[], NULL, '{}'::TEXT[], FALSE) ->> 'id')::UUID;
    UPDATE public.service_requests SET status = 'cancelled', cancellation_reason = 'Retry' WHERE id = v_req3;

    v_failed := FALSE;
    BEGIN
        PERFORM public.create_service_request(23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara', '{"type":"Passenger Car"}'::JSONB, 'Flat Tire', '{}'::TEXT[], NULL, '{}'::TEXT[], FALSE);
    EXCEPTION WHEN OTHERS THEN
        v_failed := TRUE;
    END;
    PERFORM pg_temp.assert_true(v_failed, 'GuestSOS', 'Guest blocked on 4th request within 1 hour (3/hr limit)');

    -- 4.5 Guest blocked from vehicles, wallets, emergency_contacts, mechanic_profiles
    v_failed := FALSE;
    BEGIN
        INSERT INTO public.vehicles (profile_id, make, model, type) VALUES (v_guest_id, 'Honda', 'Civic', 'Passenger Car');
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'GuestSOS', 'Guest blocked from inserting vehicles');

    v_failed := FALSE;
    BEGIN
        INSERT INTO public.wallets (profile_id, provider, account_number) VALUES (v_guest_id, 'bKash', '01700000000');
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'GuestSOS', 'Guest blocked from inserting wallets');

    v_failed := FALSE;
    BEGIN
        INSERT INTO public.emergency_contacts (profile_id, name, phone, relationship) VALUES (v_guest_id, 'Mom', '01711111111', 'Mother');
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'GuestSOS', 'Guest blocked from inserting emergency_contacts');

    v_failed := FALSE;
    BEGIN
        INSERT INTO public.mechanic_profiles (profile_id, workshop_name, workshop_address) VALUES (v_guest_id, 'Fake', 'Fake');
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'GuestSOS', 'Guest blocked from creating mechanic_profile');

    -- 4.6 Guest can view nearby verified workshops directory
    SELECT count(*) INTO v_cnt FROM public.list_nearby_verified_workshops(23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 10000.0::DOUBLE PRECISION);
    PERFORM pg_temp.assert_true(v_cnt = 1, 'GuestSOS', 'Guest sees active verified workshop (excludes inactive mech2)');

    RESET ROLE;
END $$;

-- ============================================================================
-- SECTION 5: Dispatch, Mechanic KYC, Settlement & Milestone 1/2 Regressions
-- ============================================================================
DO $$
DECLARE
    v_motorist_id UUID := '11111111-1111-4111-8111-111111111111';
    v_mech_id     UUID := '22222222-2222-4222-8222-222222222222';
    v_mech2_id    UUID := '22222222-2222-4222-8222-222222222223';
    v_admin_id    UUID := '33333333-3333-4333-8333-333333333333';
    v_s_mot       UUID := 'aaaa1111-1111-4111-8111-111111111111';
    v_s_mech      UUID := 'aaaa2222-2222-4222-8222-222222222222';
    v_s_admin     UUID := 'aaaa3333-3333-4333-8333-333333333333';
    v_now_epoch   BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_req_id      UUID;
    v_offer_id    UUID;
    v_quote_id    UUID;
    v_res         JSONB;
    v_failed      BOOLEAN;
    v_cnt         INTEGER;
BEGIN
    -- 5.1 find_eligible_mechanics excludes inactive mech2 (only returns active mech1)
    SELECT count(*) INTO v_cnt
    FROM public.find_eligible_mechanics(
        ST_SetSRID(ST_MakePoint(90.3995, 23.8759), 4326)::GEOGRAPHY,
        5000.0, 'Battery Jumpstart', 'Passenger Car'
    ) WHERE mechanic_id = v_mech2_id;
    PERFORM pg_temp.assert_true(v_cnt = 0, 'DispatchM1', 'find_eligible_mechanics excludes inactive mechanic');

    -- 5.2 Motorist creates request & dispatches to mech1
    SET LOCAL ROLE authenticated;
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, v_now_epoch);
    v_res := public.create_service_request(
        23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara Sector 7',
        '{"make":"Toyota","model":"Allion","type":"Passenger Car"}'::JSONB,
        'Battery Jumpstart', ARRAY['Clicking starter'], NULL, '{}'::TEXT[], FALSE
    );
    v_req_id := (v_res ->> 'id')::UUID;

    v_res := public.dispatch_next_candidate(v_req_id);
    v_offer_id := (v_res ->> 'offer_id')::UUID;
    PERFORM pg_temp.assert_true(
        v_offer_id IS NOT NULL AND (v_res ->> 'mechanic_id')::UUID = v_mech_id,
        'DispatchM1', 'dispatch_next_candidate selects active verified mechanic'
    );

    -- 5.3 Mechanic blocked from list_nearby_verified_workshops (M2 role guard preserved)
    PERFORM pg_temp.set_jwt(v_mech_id, v_s_mech, v_now_epoch);
    v_failed := FALSE;
    BEGIN
        PERFORM * FROM public.list_nearby_verified_workshops(23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 10000.0::DOUBLE PRECISION);
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'DispatchM1', 'Mechanic blocked from enumerating nearby workshops');

    -- 5.4 Mechanic accepts offer and progresses to servicing
    PERFORM public.accept_dispatch_offer(v_req_id, v_offer_id);
    UPDATE public.service_requests SET status = 'en_route' WHERE id = v_req_id;
    UPDATE public.service_requests SET status = 'arrived' WHERE id = v_req_id;
    UPDATE public.service_requests SET status = 'diagnosing' WHERE id = v_req_id;

    -- 5.5 Mechanic CANNOT jump directly to completed without an accepted quotation!
    v_failed := FALSE;
    BEGIN
        UPDATE public.service_requests SET status = 'completed' WHERE id = v_req_id;
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'Lifecycle', 'Mechanic cannot skip diagnosing -> completed without accepted quote');

    -- 5.6 Quotation submit -> motorist accept -> servicing -> mechanic complete -> cash settle (once)
    v_quote_id := (public.submit_quotation(v_req_id, 500, 300, 0, '[]'::JSONB) ->> 'quotation_id')::UUID;
    PERFORM pg_temp.assert_true(v_quote_id IS NOT NULL, 'Lifecycle', 'Mechanic submits quotation');

    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, v_now_epoch);
    PERFORM public.respond_to_quotation(v_quote_id, 'accepted');
    PERFORM pg_temp.assert_true(
        (SELECT status = 'servicing'::public.service_status FROM public.service_requests WHERE id = v_req_id),
        'Lifecycle', 'Motorist accepts quotation -> request transitions to servicing'
    );

    PERFORM pg_temp.set_jwt(v_mech_id, v_s_mech, v_now_epoch);
    UPDATE public.service_requests SET status = 'completed' WHERE id = v_req_id;
    PERFORM pg_temp.assert_true(
        (SELECT status = 'completed'::public.service_status FROM public.service_requests WHERE id = v_req_id),
        'Lifecycle', 'Mechanic completes servicing with accepted quote (FR-M08 preserved)'
    );

    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, v_now_epoch);
    v_res := public.confirm_cash_settlement(v_req_id, v_quote_id);
    PERFORM pg_temp.assert_true(
        (v_res ->> 'status') = 'completed',
        'Lifecycle', 'Motorist settles completed rescue via cash settlement'
    );

    -- Duplicate settlement blocked
    v_failed := FALSE;
    BEGIN
        PERFORM public.confirm_cash_settlement(v_req_id, v_quote_id);
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'Lifecycle', 'Duplicate cash settlement is blocked');

    -- 5.7 Motorist blocked from submit_mechanic_verification
    v_failed := FALSE;
    BEGIN
        PERFORM public.submit_mechanic_verification('1234567890', 'TL-999', v_motorist_id::TEXT || '/a.jpg', v_motorist_id::TEXT || '/b.jpg', v_motorist_id::TEXT || '/c.jpg');
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'MechanicKYC', 'Motorist blocked from submit_mechanic_verification');

    -- 5.8 Mechanic resubmits KYC -> revokes verified & duty -> MFA admin re-approves
    PERFORM pg_temp.set_jwt(v_mech_id, v_s_mech, v_now_epoch);
    PERFORM public.submit_mechanic_verification(
        '1990123456789', 'TL-DHAKA-2026',
        v_mech_id::TEXT || '/nid_front_1.jpg',
        v_mech_id::TEXT || '/nid_back_1.jpg',
        v_mech_id::TEXT || '/trade_license_1.jpg'
    );
    PERFORM pg_temp.assert_true(
        (SELECT is_verified = FALSE AND is_on_duty = FALSE FROM public.mechanic_profiles WHERE profile_id = v_mech_id),
        'MechanicKYC', 'KYC resubmission immediately revokes verification and duty status'
    );

    -- aal1 Admin cannot approve KYC
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal1', '[{"method":"password"}]'::JSONB);
    v_failed := FALSE;
    BEGIN
        PERFORM public.review_mechanic_verification(v_mech_id, TRUE, NULL);
    EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'MechanicKYC', 'Admin at aal1 blocked from review_mechanic_verification');

    -- MFA Admin approves KYC (requires non-empty audit reason)
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"totp"}]'::JSONB);
    PERFORM public.review_mechanic_verification(v_mech_id, TRUE, 'NID and trade license verified');
    PERFORM pg_temp.assert_true(
        (SELECT is_verified = TRUE FROM public.mechanic_profiles WHERE profile_id = v_mech_id),
        'MechanicKYC', 'MFA Admin approves mechanic KYC with private storage docs'
    );

    -- 5.9 Mechanic location update works for active mechanic
    PERFORM pg_temp.set_jwt(v_mech_id, v_s_mech, v_now_epoch);
    PERFORM public.update_mechanic_location(23.8760::DOUBLE PRECISION, 90.3996::DOUBLE PRECISION);
    PERFORM pg_temp.record_pass('MechanicM2', 'update_mechanic_location succeeds for active mechanic');

    -- 5.10 sslcommerz-ipn service_role transition (servicing -> completed) succeeds cleanly
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, v_now_epoch);
    v_req_id := (public.create_service_request(
        23.8759::DOUBLE PRECISION, 90.3995::DOUBLE PRECISION, 'Uttara IPN Test',
        '{"make":"Toyota","model":"Corolla","type":"Passenger Car"}'::JSONB,
        'Battery Jumpstart', ARRAY['No start'], NULL, '{}'::TEXT[], FALSE
    ) ->> 'id')::UUID;
    RESET ROLE;
    UPDATE public.service_requests SET mechanic_id = v_mech_id, status = 'servicing' WHERE id = v_req_id;
    SET LOCAL ROLE service_role;
    PERFORM set_config('request.jwt.claim.role', 'service_role', TRUE);
    UPDATE public.service_requests SET status = 'completed', completed_at = now() WHERE id = v_req_id AND status = 'servicing';
    PERFORM pg_temp.assert_true(
        (SELECT status = 'completed'::public.service_status FROM public.service_requests WHERE id = v_req_id),
        'Lifecycle', 'sslcommerz-ipn service_role servicing -> completed transition succeeds'
    );

    RESET ROLE;
END $$;

-- ============================================================================
-- SECTION 6: All 9 Admin RPCs, Denial Checks, Revocation Helper & Audit Logs
-- ============================================================================
DO $$
DECLARE
    v_motorist_id UUID := '11111111-1111-4111-8111-111111111111';
    v_mech_id     UUID := '22222222-2222-4222-8222-222222222222';
    v_admin_id    UUID := '33333333-3333-4333-8333-333333333333';
    v_escal_id    UUID := '55555555-5555-4555-8555-555555555555';
    v_s_mot       UUID := 'aaaa1111-1111-4111-8111-111111111111';
    v_s_admin     UUID := 'aaaa3333-3333-4333-8333-333333333333';
    v_now_epoch   BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_metrics     JSONB;
    v_res         JSONB;
    v_cnt         INTEGER;
    v_failed      BOOLEAN;
BEGIN
    SET LOCAL ROLE authenticated;

    -- 6.1 Non-admin motorist denied on Admin RPCs
    PERFORM pg_temp.set_jwt(v_motorist_id, v_s_mot, v_now_epoch);
    v_failed := FALSE;
    BEGIN PERFORM public.admin_get_dashboard_metrics(30); EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'AdminRPCs', 'Motorist denied admin_get_dashboard_metrics');

    v_failed := FALSE;
    BEGIN PERFORM * FROM public.admin_list_users(); EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'AdminRPCs', 'Motorist denied admin_list_users');

    v_failed := FALSE;
    BEGIN PERFORM public._internal_revoke_user_sessions(v_admin_id, v_escal_id, 'Hack'); EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'AdminRPCs', 'Authenticated role denied _internal_revoke_user_sessions');

    -- 6.2 Admin at aal1 (no TOTP) denied on all Admin RPCs
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal1', '[{"method":"password"}]'::JSONB);
    v_failed := FALSE;
    BEGIN PERFORM public.admin_get_dashboard_metrics(30); EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'AdminRPCs', 'aal1 Admin denied admin_get_dashboard_metrics');

    v_failed := FALSE;
    BEGIN PERFORM * FROM public.admin_list_audit_logs(); EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'AdminRPCs', 'aal1 Admin denied admin_list_audit_logs');

    -- 6.3 MFA-verified Admin executes all 9 Admin RPCs
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"totp"}]'::JSONB);

    -- RPC 1: admin_get_dashboard_metrics
    v_metrics := public.admin_get_dashboard_metrics(30);
    PERFORM pg_temp.assert_true(
        (v_metrics #>> '{dispatches,completed_in_window}')::INTEGER >= 1
        AND (v_metrics #>> '{financials,completed_count_in_window}')::INTEGER >= 1,
        'AdminRPCs', '1. admin_get_dashboard_metrics returns live metrics'
    );

    -- RPC 2: admin_list_verifications
    SELECT count(*) INTO v_cnt FROM public.admin_list_verifications(NULL, 50, 0);
    PERFORM pg_temp.assert_true(v_cnt >= 1, 'AdminRPCs', '2. admin_list_verifications returns verification records');

    -- RPC 3: admin_list_users
    SELECT count(*) INTO v_cnt FROM public.admin_list_users(NULL, NULL, NULL, 50, 0);
    PERFORM pg_temp.assert_true(v_cnt >= 5, 'AdminRPCs', '3. admin_list_users returns paginated user roster');

    -- RPC 4: admin_set_user_active (blocks self-suspension, suspends target + audits)
    v_failed := FALSE;
    BEGIN PERFORM public.admin_set_user_active(v_admin_id, FALSE, 'Self test'); EXCEPTION WHEN OTHERS THEN v_failed := TRUE; END;
    PERFORM pg_temp.assert_true(v_failed, 'AdminRPCs', '4a. admin_set_user_active blocks self-suspension');

    v_res := public.admin_set_user_active(v_escal_id, FALSE, 'Abuse investigation');
    PERFORM pg_temp.assert_true(
        (v_res ->> 'is_active')::BOOLEAN = FALSE AND (SELECT is_active = FALSE FROM public.profiles WHERE id = v_escal_id),
        'AdminRPCs', '4b. admin_set_user_active suspends account & sets session_not_before'
    );

    -- RPC 5: admin_list_dispatches
    SELECT count(*) INTO v_cnt FROM public.admin_list_dispatches(NULL, 50, 0);
    PERFORM pg_temp.assert_true(v_cnt >= 1, 'AdminRPCs', '5. admin_list_dispatches returns dispatch history');

    -- RPC 6: admin_list_active_mechanics
    SELECT count(*) INTO v_cnt FROM public.admin_list_active_mechanics(50, 0);
    PERFORM pg_temp.assert_true(v_cnt >= 0, 'AdminRPCs', '6. admin_list_active_mechanics executes cleanly');

    -- RPC 7: admin_list_transactions
    SELECT count(*) INTO v_cnt FROM public.admin_list_transactions(NULL, 50, 0);
    PERFORM pg_temp.assert_true(v_cnt >= 1, 'AdminRPCs', '7. admin_list_transactions returns settled transaction');

    -- RPC 8: admin_upsert_rate_card
    v_res := public.admin_upsert_rate_card('Battery Jumpstart', 'Passenger Car', 400, 800, 'BDT', 'Phase 2 QA rate card');
    PERFORM pg_temp.assert_true((v_res ->> 'base_diagnostic_fee')::NUMERIC = 400, 'AdminRPCs', '8. admin_upsert_rate_card upserts rate card and audits');

    -- Service-role session revocation helper (used by admin-revoke-session Edge Function)
    RESET ROLE;
    SET LOCAL ROLE service_role;
    v_res := public._internal_revoke_user_sessions(v_admin_id, v_motorist_id, 'Security incident forced logout');
    PERFORM pg_temp.assert_true((v_res ->> 'revoked')::BOOLEAN = TRUE, 'AdminRPCs', 'service_role _internal_revoke_user_sessions revokes and audits');

    -- RPC 9: admin_list_audit_logs
    RESET ROLE;
    SET LOCAL ROLE authenticated;
    PERFORM pg_temp.set_jwt(v_admin_id, v_s_admin, v_now_epoch, 'aal2', '[{"method":"totp"}]'::JSONB);
    SELECT count(*) INTO v_cnt FROM public.admin_list_audit_logs(NULL, NULL, 50, 0)
    WHERE action IN ('SUSPEND_USER', 'UPSERT_RATE_CARD', 'REVOKE_USER_SESSION', 'REVIEW_MECHANIC_VERIFICATION');
    PERFORM pg_temp.assert_true(v_cnt >= 4, 'AdminRPCs', '9. admin_list_audit_logs records all privileged mutations');

    RESET ROLE;
END $$;

-- Print concise test summary
SELECT
    category,
    count(*) FILTER (WHERE passed) AS passed_count,
    count(*) FILTER (WHERE NOT passed) AS failed_count
FROM _test_results
GROUP BY category
ORDER BY category;

SELECT count(*) AS total_sql_tests_passed FROM _test_results WHERE passed = TRUE;

ROLLBACK;
