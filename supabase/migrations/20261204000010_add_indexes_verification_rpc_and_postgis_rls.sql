-- ============================================================================
-- ROADIX Migration 10: FK Indexes, Policy Consolidation, KYC Submission RPC
-- ============================================================================

-- 1. Covering B-tree indexes for all foreign keys (resolves unindexed_foreign_keys)
CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_admin_id
    ON public.admin_audit_logs (admin_id);
CREATE INDEX IF NOT EXISTS idx_emergency_contacts_profile_id
    ON public.emergency_contacts (profile_id);
CREATE INDEX IF NOT EXISTS idx_mechanic_verifications_verified_by
    ON public.mechanic_verifications (verified_by);
CREATE INDEX IF NOT EXISTS idx_profiles_user_id
    ON public.profiles (user_id);
CREATE INDEX IF NOT EXISTS idx_rescue_tickets_profile_id
    ON public.rescue_tickets (profile_id);
CREATE INDEX IF NOT EXISTS idx_reviews_motorist_id
    ON public.reviews (motorist_id);
CREATE INDEX IF NOT EXISTS idx_transactions_quotation_id
    ON public.transactions (quotation_id);
CREATE INDEX IF NOT EXISTS idx_vehicles_profile_id
    ON public.vehicles (profile_id);
CREATE INDEX IF NOT EXISTS idx_wallets_profile_id
    ON public.wallets (profile_id);

-- 2. Consolidate multiple permissive UPDATE policies on service_requests
DROP POLICY IF EXISTS service_requests_update_motorist ON public.service_requests;
DROP POLICY IF EXISTS service_requests_update_mechanic ON public.service_requests;
DROP POLICY IF EXISTS service_requests_update_authorized ON public.service_requests;

CREATE POLICY service_requests_update_authorized
ON public.service_requests FOR UPDATE TO authenticated
USING (
    (
        motorist_id = (SELECT auth.uid())
        AND status IN ('created', 'searching', 'assigned')
    )
    OR (
        mechanic_id = (SELECT auth.uid())
        AND status IN ('assigned', 'en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing')
    )
)
WITH CHECK (
    (
        motorist_id = (SELECT auth.uid())
        AND status IN ('searching', 'cancelled')
    )
    OR (
        mechanic_id = (SELECT auth.uid())
        AND status IN ('en_route', 'arrived', 'diagnosing', 'quote_pending', 'servicing', 'completed')
    )
);

-- 3. Enforce accepted quotation before transitioning from diagnosing -> servicing
CREATE OR REPLACE FUNCTION public.check_service_request_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user UUID := auth.uid();
    v_admin_token TEXT := current_setting('roadix.internal_admin_caller', TRUE);
    v_dispatch_token TEXT := current_setting('roadix.internal_dispatch_caller', TRUE);
    v_quote_token TEXT := current_setting('roadix.internal_quotation_caller', TRUE);
    v_settlement_token TEXT := current_setting('roadix.internal_settlement_caller', TRUE);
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
        IF v_dispatch_token IS DISTINCT FROM 'expand_dispatch_radius'
           OR NEW.search_radius_km NOT IN (5.00, 7.50, 10.00, 12.50, 15.00)
           OR NEW.search_radius_km <= OLD.search_radius_km
           OR NEW.search_radius_km - OLD.search_radius_km > 2.50 THEN
            RAISE EXCEPTION 'Search radius may only expand by one approved 2.5 km step through expansion RPC.';
        END IF;
    END IF;

    IF NEW.mechanic_id IS DISTINCT FROM OLD.mechanic_id THEN
        IF v_dispatch_token IS DISTINCT FROM 'accept_dispatch_offer'
           AND v_admin_token IS DISTINCT FROM 'admin_override_service_request' THEN
            RAISE EXCEPTION 'Mechanic assignment may only change through dispatch acceptance or admin override.';
        END IF;
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF v_admin_token = 'admin_override_service_request' THEN
            IF NEW.status NOT IN ('cancelled', 'completed', 'searching') THEN
                RAISE EXCEPTION 'Invalid administrative target status.';
            END IF;

        ELSIF v_dispatch_token = 'accept_dispatch_offer'
              AND OLD.status = 'searching' AND NEW.status = 'assigned' THEN
            NEW.assigned_at := COALESCE(NEW.assigned_at, now());

        ELSIF v_quote_token = 'submit_quotation'
              AND OLD.status = 'diagnosing' AND NEW.status = 'quote_pending' THEN
            NULL;

        ELSIF v_quote_token = 'respond_to_quotation'
              AND OLD.status = 'quote_pending'
              AND NEW.status IN ('servicing', 'diagnosing') THEN
            NULL;

        ELSIF v_settlement_token = 'confirm_settlement'
              AND OLD.status = 'servicing' AND NEW.status = 'completed' THEN
            NEW.completed_at := COALESCE(NEW.completed_at, now());

        ELSIF auth.role() = 'service_role'
              AND OLD.status = 'servicing' AND NEW.status = 'completed' THEN
            NEW.completed_at := COALESCE(NEW.completed_at, now());

        ELSIF v_user = OLD.motorist_id THEN
            IF NEW.status = 'cancelled' AND OLD.status IN ('created', 'searching', 'assigned') THEN
                NEW.cancelled_at := COALESCE(NEW.cancelled_at, now());
            ELSE
                RAISE EXCEPTION 'Motorist cannot perform this service-request status transition (% -> %).', OLD.status, NEW.status;
            END IF;

        ELSIF v_user = OLD.mechanic_id THEN
            IF (OLD.status = 'assigned' AND NEW.status = 'en_route')
               OR (OLD.status = 'en_route' AND NEW.status = 'arrived')
               OR (OLD.status = 'arrived' AND NEW.status = 'diagnosing')
               OR (OLD.status = 'diagnosing' AND NEW.status = 'quote_pending')
               OR (OLD.status = 'servicing' AND NEW.status = 'completed') THEN
                IF NEW.status = 'arrived' THEN
                    NEW.arrived_at := COALESCE(OLD.arrived_at, now());
                ELSIF NEW.status = 'completed' THEN
                    NEW.completed_at := COALESCE(NEW.completed_at, now());
                END IF;
            ELSIF OLD.status = 'diagnosing' AND NEW.status = 'servicing' THEN
                IF NOT EXISTS (
                    SELECT 1 FROM public.quotations q
                    WHERE q.request_id = NEW.id AND q.status = 'accepted'
                ) THEN
                    RAISE EXCEPTION 'QUOTE_APPROVAL_REQUIRED: Motorist must approve quotation before servicing.';
                END IF;
            ELSE
                RAISE EXCEPTION 'Mechanic cannot perform this service-request status transition (% -> %).', OLD.status, NEW.status;
            END IF;
        ELSE
            RAISE EXCEPTION 'Unauthorized service-request status transition.';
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

-- 4. Mechanic KYC / Verification document submission RPC (authenticated mechanic only)
CREATE OR REPLACE FUNCTION public.submit_mechanic_verification(
    p_nid_number TEXT,
    p_trade_license_number TEXT,
    p_nid_front_url TEXT DEFAULT NULL,
    p_nid_back_url TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_nid TEXT := btrim(COALESCE(p_nid_number, ''));
    v_trade TEXT := btrim(COALESCE(p_trade_license_number, ''));
    v_id UUID;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required.';
    END IF;
    IF length(v_nid) < 10 THEN
        RAISE EXCEPTION 'Valid 10+ digit National ID number is required.';
    END IF;
    IF length(v_trade) < 4 THEN
        RAISE EXCEPTION 'Valid workshop trade license number is required.';
    END IF;

    INSERT INTO public.mechanic_verifications (
        profile_id, nid_number, trade_license_number, nid_front_url, nid_back_url
    )
    VALUES (
        v_uid, v_nid, v_trade, NULLIF(btrim(COALESCE(p_nid_front_url, '')), ''), NULLIF(btrim(COALESCE(p_nid_back_url, '')), '')
    )
    ON CONFLICT (profile_id) DO UPDATE SET
        nid_number = EXCLUDED.nid_number,
        trade_license_number = EXCLUDED.trade_license_number,
        nid_front_url = COALESCE(EXCLUDED.nid_front_url, public.mechanic_verifications.nid_front_url),
        nid_back_url = COALESCE(EXCLUDED.nid_back_url, public.mechanic_verifications.nid_back_url),
        verified_at = NULL,
        verified_by = NULL,
        updated_at = now()
    RETURNING profile_id INTO v_id;

    RETURN jsonb_build_object(
        'verification_id', v_id,
        'status', 'pending_review'
    );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_mechanic_verification(TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_mechanic_verification(TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;

-- 5. Enable read-only RLS on PostGIS spatial_ref_sys when privileges permit
DO $$
BEGIN
    IF to_regclass('public.spatial_ref_sys') IS NOT NULL THEN
        ALTER TABLE public.spatial_ref_sys ENABLE ROW LEVEL SECURITY;
        DROP POLICY IF EXISTS spatial_ref_sys_select_all ON public.spatial_ref_sys;
        CREATE POLICY spatial_ref_sys_select_all
            ON public.spatial_ref_sys FOR SELECT TO anon, authenticated USING (TRUE);
    END IF;
EXCEPTION
    WHEN insufficient_privilege THEN
        RAISE NOTICE 'Skipping spatial_ref_sys RLS toggle: superuser/supabase_admin required.';
END $$;
