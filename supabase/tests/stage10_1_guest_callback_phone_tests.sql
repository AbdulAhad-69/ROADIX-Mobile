-- ============================================================================
-- ROADIX Stage 10.1 / Post-Migration-15 — callback_phone & No-Guest SQL Suite
-- Target: Local ephemeral PostgreSQL 18 + PostGIS (`roadix_test`)
-- ============================================================================

\set ON_ERROR_STOP on
BEGIN;

CREATE TEMP TABLE _s10_results (
    seq SERIAL PRIMARY KEY,
    test_name TEXT NOT NULL,
    passed BOOLEAN NOT NULL
);

CREATE OR REPLACE FUNCTION pg_temp.assert_s10(p_cond BOOLEAN, p_name TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
    IF NOT COALESCE(p_cond, FALSE) THEN
        RAISE EXCEPTION '[FAIL] %', p_name;
    END IF;
    INSERT INTO _s10_results (test_name, passed) VALUES (p_name, TRUE);
    RAISE NOTICE '[PASS] %', p_name;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.set_jwt(
    p_sub UUID,
    p_session_id UUID,
    p_iat BIGINT,
    p_is_anon BOOLEAN DEFAULT FALSE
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
            'aal', 'aal1',
            'amr', '[{"method":"password"}]'::JSONB,
            'is_anonymous', p_is_anon,
            'session_id', p_session_id::TEXT,
            'iat', p_iat
        )::TEXT,
        TRUE
    );
END;
$$;

DO $$
DECLARE
    v_reg_mot UUID := '91111111-1111-4111-8111-111111111111';
    v_guest1  UUID := '92222222-2222-4222-8222-222222222221';
    v_s_reg   UUID := '9aaa1111-1111-4111-8111-111111111111';
    v_s_g1    UUID := '9aaa2222-2222-4222-8222-222222222221';
BEGIN
    DELETE FROM auth.users WHERE id IN (v_reg_mot, v_guest1);

    INSERT INTO auth.users (id, email, is_anonymous, raw_user_meta_data)
    VALUES
        (v_reg_mot, 's10.reg@roadix.test', FALSE, '{"full_name":"Registered Motorist","role":"motorist"}'::JSONB),
        (v_guest1,  NULL,                  TRUE,  '{}'::JSONB);

    INSERT INTO auth.sessions (id, user_id, created_at, updated_at)
    VALUES
        (v_s_reg, v_reg_mot, now(), now()),
        (v_s_g1,  v_guest1,  now(), now());

    UPDATE public.profiles SET phone = '+8801711223344', full_name = 'Registered Motorist' WHERE id = v_reg_mot;
END;
$$;

SET LOCAL ROLE authenticated;

-- 1. Anonymous guest sessions are permanently blocked post-Migration-15
DO $$
DECLARE
    v_now BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_blocked BOOLEAN := FALSE;
    v_g_phone TEXT;
BEGIN
    PERFORM pg_temp.set_jwt('92222222-2222-4222-8222-222222222221', '9aaa2222-2222-4222-8222-222222222221', v_now, TRUE);

    PERFORM pg_temp.assert_s10(public.is_active_session() = FALSE, 'Anonymous session is inactive post-Migration-15');

    BEGIN
        PERFORM public.create_service_request(
            23.8759, 90.3795, 'Uttara, Dhaka',
            '{"vehicle_type":"Passenger Car","plate":"G1-TEST"}'::JSONB,
            'Battery Dead', ARRAY['No crank'], 'Blocked guest', ARRAY[]::TEXT[], FALSE,
            '+8801711223344'
        );
    EXCEPTION WHEN raise_exception THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_s10(v_blocked, 'Anonymous create_service_request with callback_phone is rejected');

    v_blocked := FALSE;
    BEGIN
        UPDATE public.profiles SET phone = '+8801799999999' WHERE id = '92222222-2222-4222-8222-222222222221';
    EXCEPTION WHEN others THEN
        v_blocked := TRUE;
    END;
    SELECT phone INTO v_g_phone FROM public.profiles WHERE id = '92222222-2222-4222-8222-222222222221';
    PERFORM pg_temp.assert_s10(v_blocked OR v_g_phone IS NULL, 'Anonymous UPDATE profiles.phone is blocked');
END;
$$;

-- 2. Registered Motorist callback_phone support, immutability, validation, and profiles.phone preserved
DO $$
DECLARE
    v_now BIGINT := floor(extract(epoch FROM now()))::BIGINT;
    v_res JSONB;
    v_req_id UUID;
    v_cb TEXT;
    v_phone TEXT;
    v_blocked BOOLEAN := FALSE;
BEGIN
    PERFORM pg_temp.set_jwt('91111111-1111-4111-8111-111111111111', '9aaa1111-1111-4111-8111-111111111111', v_now, FALSE);

    -- Malformed callback_phone rejected
    BEGIN
        PERFORM public.create_service_request(
            23.8761, 90.3797, 'Gulshan, Dhaka',
            '{"vehicle_type":"Passenger Car","plate":"R1-BAD"}'::JSONB,
            'Battery Dead', ARRAY['Dead'], 'Bad phone', ARRAY[]::TEXT[], FALSE,
            'abc-not-a-phone'
        );
    EXCEPTION WHEN raise_exception THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_s10(v_blocked, 'Malformed callback_phone is rejected server-side');

    -- Valid callback_phone stored on registered motorist request
    v_res := public.create_service_request(
        23.8761, 90.3797, 'Gulshan, Dhaka',
        '{"vehicle_type":"Passenger Car","plate":"R1-OK"}'::JSONB,
        'Battery Dead', ARRAY['Dead'], 'Registered with callback phone', ARRAY[]::TEXT[], FALSE,
        '+8801711223355'
    );
    v_req_id := (v_res ->> 'id')::UUID;
    SELECT callback_phone INTO v_cb FROM public.service_requests WHERE id = v_req_id;
    PERFORM pg_temp.assert_s10(v_cb = '+8801711223355', 'Registered motorist stores optional callback_phone');

    -- Direct mutation of callback_phone rejected
    v_blocked := FALSE;
    BEGIN
        UPDATE public.service_requests SET callback_phone = '+8801700000001' WHERE id = v_req_id;
    EXCEPTION WHEN others THEN
        v_blocked := TRUE;
    END;
    PERFORM pg_temp.assert_s10(v_blocked, 'Direct mutation of service_requests.callback_phone is rejected');

    -- Cancel and verify 9-arg backward-compatible call stores NULL callback_phone
    UPDATE public.service_requests SET status = 'cancelled', cancellation_reason = 'Test' WHERE id = v_req_id;
    v_res := public.create_service_request(
        23.8761, 90.3797, 'Gulshan, Dhaka',
        '{"vehicle_type":"Passenger Car","plate":"R2-OK"}'::JSONB,
        'Battery Dead', ARRAY['Dead'], 'Registered without callback phone', ARRAY[]::TEXT[], FALSE
    );
    SELECT callback_phone INTO v_cb FROM public.service_requests WHERE id = (v_res ->> 'id')::UUID;
    PERFORM pg_temp.assert_s10(v_cb IS NULL, '9-arg create_service_request succeeds with NULL callback_phone');

    -- Existing registered Motorist profiles.phone untouched & updatable
    SELECT phone INTO v_phone FROM public.profiles WHERE id = '91111111-1111-4111-8111-111111111111';
    PERFORM pg_temp.assert_s10(v_phone = '+8801711223344', 'Existing registered Motorist profiles.phone is untouched');

    UPDATE public.profiles SET phone = '+8801711223399' WHERE id = '91111111-1111-4111-8111-111111111111';
    SELECT phone INTO v_phone FROM public.profiles WHERE id = '91111111-1111-4111-8111-111111111111';
    PERFORM pg_temp.assert_s10(v_phone = '+8801711223399', 'Registered Motorist can still update own profiles.phone');
END;
$$;

RESET ROLE;

DO $$
DECLARE
    v_cnt INT;
BEGIN
    SELECT count(*) INTO v_cnt FROM _s10_results WHERE passed = TRUE;
    RAISE NOTICE '=== STAGE 10.1 / POST-M15 SQL SUITE SUMMARY: % PASSED ===', v_cnt;
    IF v_cnt < 9 THEN
        RAISE EXCEPTION 'Expected at least 9 SQL assertions, got %', v_cnt;
    END IF;
END;
$$;

ROLLBACK;
