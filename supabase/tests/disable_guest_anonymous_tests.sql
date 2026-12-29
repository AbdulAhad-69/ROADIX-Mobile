-- ============================================================================
-- ROADIX Migration 15 — Disable Anonymous Guest Access SQL Regression Suite
-- Target: Local ephemeral PostgreSQL 18 + PostGIS (`roadix_test`)
-- ============================================================================

\set ON_ERROR_STOP on
BEGIN;

CREATE TEMP TABLE _m15_results (
    seq SERIAL PRIMARY KEY,
    test_name TEXT NOT NULL,
    passed BOOLEAN NOT NULL
);

CREATE OR REPLACE FUNCTION pg_temp.assert_m15(p_cond BOOLEAN, p_name TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    IF NOT COALESCE(p_cond, FALSE) THEN
        RAISE EXCEPTION '[FAIL] %', p_name;
    END IF;
    INSERT INTO _m15_results (test_name, passed) VALUES (p_name, TRUE);
    RAISE NOTICE '[PASS] %', p_name;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.set_jwt(
    p_sub UUID,
    p_session_id UUID,
    p_iat BIGINT,
    p_is_anon BOOLEAN DEFAULT FALSE,
    p_aal TEXT DEFAULT 'aal1',
    p_amr JSONB DEFAULT '[{"method":"password"}]'::JSONB
)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('request.jwt.claim.sub', COALESCE(p_sub::TEXT, ''), TRUE);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', TRUE);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', p_sub::TEXT,
            'role', 'authenticated',
            'aal', p_aal,
            'amr', p_amr,
            'is_anonymous', p_is_anon,
            'session_id', p_session_id::TEXT,
            'iat', p_iat
        )::TEXT,
        TRUE
    );
END;
$$;

-- Fixtures (superuser)
DO $$
DECLARE
    v_anon_mot   UUID := '95111111-1111-4111-8111-111111111111';
    v_anon_claim UUID := '95111111-1111-4111-8111-111111111112';
    v_reg_mot    UUID := '95222222-2222-4222-8222-222222222221';
    v_reg_mech   UUID := '95333333-3333-4333-8333-333333333331';
    v_admin      UUID := '95444444-4444-4444-8444-444444444441';
    v_s_anon     UUID := '95aa1111-1111-4111-8111-111111111111';
    v_s_anon_c   UUID := '95aa1111-1111-4111-8111-111111111112';
    v_s_mot      UUID := '95aa2222-2222-4222-8222-222222222221';
    v_s_mech     UUID := '95aa3333-3333-4333-8333-333333333331';
    v_s_admin    UUID := '95aa4444-4444-4444-8444-444444444441';
    v_factor_id  UUID := '95ff4444-4444-4444-8444-444444444441';
BEGIN
    DELETE FROM auth.users WHERE id IN (v_anon_mot, v_anon_claim, v_reg_mot, v_reg_mech, v_admin);

    INSERT INTO auth.users (id, email, is_anonymous, raw_user_meta_data)
    VALUES
        (v_anon_mot,   NULL,                    TRUE,  '{}'::JSONB),
        (v_anon_claim, 'm15.spoof@roadix.test', FALSE, '{"full_name":"Spoofed Anon","role":"motorist"}'::JSONB),
        (v_reg_mot,    'm15.mot@roadix.test',   FALSE, '{"full_name":"Reg Motorist","role":"motorist"}'::JSONB),
        (v_reg_mech,   'm15.mech@roadix.test',  FALSE, '{"full_name":"Reg Mechanic","role":"mechanic"}'::JSONB),
        (v_admin,      'm15.admin@roadix.test', FALSE, '{"full_name":"M15 Admin","role":"motorist"}'::JSONB);

    -- Remove profile for v_anon_claim? Wait, keep profile so we test JWT claim is_anonymous=true!
    UPDATE public.profiles SET phone = '+8801715000001' WHERE id = v_reg_mot;
    UPDATE public.profiles SET role = 'admin'::public.user_role, is_active = TRUE WHERE id = v_admin;

    INSERT INTO auth.mfa_factors (id, user_id, factor_type, status)
    VALUES (v_factor_id, v_admin, 'totp', 'verified');

    INSERT INTO auth.sessions (id, user_id, factor_id, aal, created_at, updated_at)
    VALUES
        (v_s_anon,   v_anon_mot,   NULL,        'aal1', now(), now()),
        (v_s_anon_c, v_anon_claim, NULL,        'aal1', now(), now()),
        (v_s_mot,    v_reg_mot,    NULL,        'aal1', now(), now()),
        (v_s_mech,   v_reg_mech,   NULL,        'aal1', now(), now()),
        (v_s_admin,  v_admin,      v_factor_id, 'aal2', now(), now());

    -- Confirm non-destructive schema preservation: callback_phone column remains intact
    PERFORM pg_temp.assert_m15(
        EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema = 'public'
              AND table_name = 'service_requests'
              AND column_name = 'callback_phone'
        ),
        'Migration 15 preserves historical service_requests.callback_phone column'
    );
END;
$$;

SET LOCAL ROLE authenticated;

-- 1. Anonymous user (DB flag is_anonymous=true) is blocked everywhere
DO $$
DECLARE
    v_now BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_ctx JSONB;
    v_blocked BOOLEAN := FALSE;
BEGIN
    PERFORM pg_temp.set_jwt('95111111-1111-4111-8111-111111111111', '95aa1111-1111-4111-8111-111111111111', v_now, TRUE);

    PERFORM pg_temp.assert_m15(public.is_anonymous_user() = TRUE, 'Anonymous user detected by is_anonymous_user()');
    PERFORM pg_temp.assert_m15(public.is_active_session() = FALSE, 'is_active_session() returns FALSE for anonymous user');
    PERFORM pg_temp.assert_m15(public.is_admin() = FALSE, 'is_admin() returns FALSE for anonymous user');
    PERFORM pg_temp.assert_m15(public.is_admin_mfa() = FALSE, 'is_admin_mfa() returns FALSE for anonymous user');

    v_ctx := public.get_my_account_context();
    PERFORM pg_temp.assert_m15(
        (v_ctx ->> 'is_anonymous')::BOOLEAN = TRUE
        AND (v_ctx ->> 'session_valid')::BOOLEAN = FALSE,
        'get_my_account_context() reports is_anonymous=true, session_valid=false'
    );

    -- 10-arg create_service_request must fail
    BEGIN
        PERFORM public.create_service_request(
            23.8759, 90.3795, 'Uttara, Dhaka',
            '{"vehicle_type":"Passenger Car","plate":"ANON-10"}'::JSONB,
            'Battery Dead', ARRAY['No crank'], 'Blocked anon', ARRAY[]::TEXT[], FALSE,
            '+8801715000099'
        );
    EXCEPTION WHEN others THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_m15(v_blocked, 'Anonymous 10-arg create_service_request is blocked');

    -- 9-arg create_service_request must fail
    v_blocked := FALSE;
    BEGIN
        PERFORM public.create_service_request(
            23.8759, 90.3795, 'Uttara, Dhaka',
            '{"vehicle_type":"Passenger Car","plate":"ANON-9"}'::JSONB,
            'Battery Dead', ARRAY['No crank'], 'Blocked anon 9', ARRAY[]::TEXT[], FALSE
        );
    EXCEPTION WHEN others THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_m15(v_blocked, 'Anonymous 9-arg create_service_request is blocked');

    -- Direct UPDATE on public.profiles must fail (0 rows updated or exception)
    UPDATE public.profiles SET full_name = 'Hacked Guest' WHERE id = '95111111-1111-4111-8111-111111111111';
    PERFORM pg_temp.assert_m15(
        (SELECT full_name FROM public.profiles WHERE id = '95111111-1111-4111-8111-111111111111') <> 'Hacked Guest',
        'Anonymous UPDATE on public.profiles is blocked by RLS'
    );

    -- Direct INSERT into vehicles must fail RLS
    v_blocked := FALSE;
    BEGIN
        INSERT INTO public.vehicles (profile_id, model, plate, type, fuel)
        VALUES ('95111111-1111-4111-8111-111111111111', 'Test Car', 'ANON-CAR', 'Sedan', 'Petrol');
    EXCEPTION WHEN others THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_m15(v_blocked, 'Anonymous INSERT into public.vehicles is blocked');
END;
$$;

-- 2. JWT is_anonymous=true claim also forces is_active_session() = FALSE even if DB flag is FALSE
DO $$
DECLARE
    v_now BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_blocked BOOLEAN := FALSE;
BEGIN
    PERFORM pg_temp.set_jwt('95111111-1111-4111-8111-111111111112', '95aa1111-1111-4111-8111-111111111112', v_now, TRUE);
    PERFORM pg_temp.assert_m15(public.is_active_session() = FALSE, 'JWT is_anonymous=true fails closed in is_active_session()');

    -- Direct INSERT into profiles blocked by profiles_insert_own
    BEGIN
        INSERT INTO public.profiles (id, user_id, full_name, role, is_active)
        VALUES ('95111111-1111-4111-8111-111111111112', '95111111-1111-4111-8111-111111111112', 'Ghost', 'motorist', TRUE);
    EXCEPTION WHEN others THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_m15(v_blocked, 'Anonymous direct INSERT into public.profiles is blocked');
END;
$$;

-- 3. Registered active Motorist, Mechanic, and Admin MFA remain 100% functional
DO $$
DECLARE
    v_now BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_res JSONB;
    v_ctx JSONB;
BEGIN
    -- Registered Motorist
    PERFORM pg_temp.set_jwt('95222222-2222-4222-8222-222222222221', '95aa2222-2222-4222-8222-222222222221', v_now, FALSE);
    PERFORM pg_temp.assert_m15(public.is_active_session() = TRUE, 'Registered active Motorist retains is_active_session() = TRUE');

    v_res := public.create_service_request(
        23.8759, 90.3795, 'Gulshan, Dhaka',
        '{"vehicle_type":"Passenger Car","plate":"REG-M15"}'::JSONB,
        'Battery Dead', ARRAY['No crank'], 'Registered motorist OK', ARRAY[]::TEXT[], FALSE,
        '+8801715000001'
    );
    PERFORM pg_temp.assert_m15((v_res ->> 'id') IS NOT NULL, 'Registered Motorist can still create_service_request');

    -- Registered Mechanic
    PERFORM pg_temp.set_jwt('95333333-3333-4333-8333-333333333331', '95aa3333-3333-4333-8333-333333333331', v_now, FALSE);
    PERFORM pg_temp.assert_m15(public.is_active_session() = TRUE, 'Registered active Mechanic retains is_active_session() = TRUE');

    -- Admin MFA
    PERFORM pg_temp.set_jwt(
        '95444444-4444-4444-8444-444444444441',
        '95aa4444-4444-4444-8444-444444444441',
        v_now,
        FALSE,
        'aal2',
        '[{"method":"password"},{"method":"totp"}]'::JSONB
    );
    v_ctx := public.get_my_account_context();
    PERFORM pg_temp.assert_m15(
        public.is_admin_mfa() = TRUE AND (v_ctx ->> 'is_admin_mfa')::BOOLEAN = TRUE,
        'Admin MFA (non-anonymous aal2+totp) remains TRUE'
    );
END;
$$;

RESET ROLE;

DO $$
DECLARE
    v_cnt INT;
BEGIN
    SELECT count(*) INTO v_cnt FROM _m15_results WHERE passed = TRUE;
    RAISE NOTICE '=== MIGRATION 15 SQL SUITE SUMMARY: % PASSED ===', v_cnt;
    IF v_cnt < 15 THEN
        RAISE EXCEPTION 'Expected at least 15 Migration 15 SQL assertions, got %', v_cnt;
    END IF;
END;
$$;

ROLLBACK;
