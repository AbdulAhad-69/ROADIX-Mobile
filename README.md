# ROADIX

Location-aware roadside assistance and mechanic dispatch platform for cars, motorcycles, and light commercial vehicles in Bangladesh.

## Architecture Overview

ROADIX uses one shared **Supabase** backend (PostgreSQL, PostGIS, Auth, RLS, Storage, Realtime, Edge Functions) serving three distinct experiences:

1. **ROADIX Motorist (Flutter)** — Dedicated motorist shell for guest SOS, breakdown triage, live dispatch tracking, quotation approval, payments, and rescue history.
2. **ROADIX Mechanic (Flutter)** — Dedicated mechanic shell inside the same Flutter binary for KYC verification (private Supabase Storage), duty toggle, incoming offers, diagnostic quotations, earnings, and job history.
3. **ROADIX Operations & Administration (`admin-web/`)** — Independent React + TypeScript + Vite web portal protected by server-side `is_admin_mfa()` (`aal2` + verified TOTP factor).

## Payment Gateways

ROADIX supports three coexisting settlement options:

- **aamarPay** (**Phase 8 Closed:** implementation and deployment complete; sandbox E2E verification blocked by external provider connectivity — see [docs/AAMARPAY_INTEGRATION.md](docs/AAMARPAY_INTEGRATION.md)): `aamarpay-init` (`v2`, `verify_jwt: true`), `aamarpay-verify` (`v2`, `verify_jwt: true`), and `aamarpay-ipn` (`v2`, `verify_jwt: false`). Latest debug APK was rebuilt and installed on `emulator-5554` in Phase 9; re-run live aamarPay checkout E2E once `sandbox.aamarpay.com` recovers.
- **SSLCommerz** (preserved): `sslcommerz-init` (`v5` active, code unchanged since Phase 7.2 `v4`) and `sslcommerz-ipn` (`v3` active, code unchanged).
- **Cash Settlement** (preserved): `confirm_cash_settlement` PostgreSQL RPC.

All gateway credentials are stored exclusively as **Supabase Edge Function Secrets** (`AAMARPAY_STORE_ID`, `AAMARPAY_SIGNATURE_KEY`, `AAMARPAY_IS_SANDBOX`, optional `AAMARPAY_IPN_SECRET`, `SSLCOMMERZ_STORE_ID`, `SSLCOMMERZ_STORE_PASSWD`, `SSLCOMMERZ_IS_SANDBOX`).

## Local Verification Commands

```powershell
# Edge Function unit & security tests (Node 26)
node --test supabase/tests/sslcommerz_init.test.mjs supabase/tests/aamarpay_functions.test.mjs

# Flutter static analysis & full test suite
flutter analyze
$env:NO_PROXY='127.0.0.1,localhost'; flutter test

# Admin Web portal typecheck, tests & production build
Push-Location admin-web; npm.cmd run typecheck; npm.cmd test; npm.cmd run build; Pop-Location
```

## Key Documentation

- [docs/PRODUCTION_READINESS_REPORT.md](docs/PRODUCTION_READINESS_REPORT.md) — Phase 9 full regression results, security/CORS/env/deployment audit, and prioritized launch blockers.
- [docs/AAMARPAY_INTEGRATION.md](docs/AAMARPAY_INTEGRATION.md) — aamarPay endpoints, secrets, verification flow, and documented IPN uncertainty.
- [docs/SRS_TRACEABILITY_MATRIX.md](docs/SRS_TRACEABILITY_MATRIX.md) — Requirements traceability against `docs/Roadix SRS.pdf`.
- [ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md](ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md) — Security baseline and authorization matrix.
