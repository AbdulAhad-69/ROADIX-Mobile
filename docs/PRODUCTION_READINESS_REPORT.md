# ROADIX Production Readiness & Full Application Regression Report

**Date:** 2026-12-30 *(live deployment & regression update over Phase 9 baseline)*  
**Supabase Project:** `rgzmoqpkugpcqfryrjkj`  
**Android Emulator:** `emulator-5554` (Pixel 7 Pro)

## Milestone Status Summary

- **Phase 8 — aamarPay Integration:** **Deployed (`aamarpay-init` v3, `aamarpay-verify` v3, `aamarpay-ipn` v2) and promoted as primary online checkout option; sandbox E2E verification remains blocked by external provider connectivity.** (`sandbox.aamarpay.com/jsonpost.php` timed out at `5.01s` TCP connect on 2026-12-30.) SSLCommerz remains retained as legacy fallback. See [AAMARPAY_INTEGRATION.md](AAMARPAY_INTEGRATION.md).
- **Phase 9 — Production Readiness & Full Application Regression:** **Completed** (2026-12-23 baseline).
- **Phase 10 — Hardening, Guest/OTP Removal & Live Deploy:** **Migrations 14–15 and 6 updated Edge Functions deployed live on `rgzmoqpkugpcqfryrjkj`; Guest accounts and SMS/Phone OTP are permanently removed from product scope and codebase.** Android release signing loader (`key.properties`) is wired to fail fast on release builds without falling back to debug keys. See [DEVELOPMENT_PROGRESS_REPORT.md](DEVELOPMENT_PROGRESS_REPORT.md).

---

## 1. Automated Local Regression Results (2026-12-30)

| Suite | Result | Details |
|---|---|---|
| `flutter analyze` | **PASS** | `No issues found! (ran in 52.9s)`, exit `0` |
| `flutter test` | **PASS** | **`495 / 495` tests passed** (`42s`), exit `0` |
| Edge Function unit/security tests (`node --test supabase/tests/*.test.mjs`) | **PASS** | **`34 / 34` tests passed** (`aamarpay_functions`, `admin_cors`, `sslcommerz_init`, `795.5 ms`), exit `0` |
| Admin Web typecheck (`tsc --noEmit`) | **PASS** | exit `0` |
| Admin Web unit/auth/module tests (`node --test`) | **PASS** | **`12 / 12` tests passed** (`152.2 ms`), exit `0` |
| Admin Web production build (`vite build`) | **PASS** | `✓ built in 1.58s`, max chunk `vendor-supabase` `232.04 kB` (`<500 kB`), `0` warnings |
| Ephemeral PG18.7 replay (Migrations `08`–`15`) + 3 SQL suites | **PASS** | **`93 / 93` assertions passed** (`disable_guest_anonymous_tests.sql`: `16`, `phase2_migration13_security_tests.sql`: `68`, `stage10_1_guest_callback_phone_tests.sql`: `9`) |
| Flutter debug APK build & install (`emulator-5554`) | **PASS** | `flutter build apk --debug` (`114.4s`, exit `0`), `adb install -r` `Success`, `FATAL_EXCEPTIONS=0` |

---

## 2. Live Backend, RLS, Rescue Lifecycle & Admin MFA Regression

All live writes used isolated ephemeral `phase9.*` fixtures in `rgzmoqpkugpcqfryrjkj`, with full cleanup verified back to baseline (`profiles: 14`, `mechanic_profiles: 5`, `mechanic_verifications: 3`, `service_requests: 18`, `quotations: 3`, `transactions: 2`, `admin_audit_logs: 3`, `auth_users: 7`, `mfa_factors: 0`, `storage_objects: 8`).

| Check | Result | Evidence |
|---|---|---|
| `get_my_account_context()` — Motorist | **PASS** | `200`, `role: "motorist"`, `is_active: true`, `session_valid: true` |
| `get_my_account_context()` — Mechanic | **PASS** | `200`, `role: "mechanic"`, `mechanic_verified: true`, `has_mechanic_profile: true`, `is_nid_verified: true` |
| `get_my_account_context()` — Suspended | **PASS** | `200`, `is_active: false`, `session_valid: false` |
| `get_my_account_context()` — Admin `aal1` | **PASS** | `200`, `role: "admin"`, `aal: "aal1"`, `is_admin_mfa: false`, `has_verified_totp_factor: true` |
| Motorist blocked from `admin_get_dashboard_metrics` | **PASS** | `400 P0001`: `MFA-verified administrator access required.` |
| Mechanic blocked from `list_nearby_verified_workshops` | **PASS** | `400 P0001`: `Only active motorist and MFA-verified administrator accounts may search nearby workshops.` |
| Motorist `list_nearby_verified_workshops` | **PASS** | `200`, `count=1` |
| Suspended user blocked from directory & `create_service_request` | **PASS** | `400 P0001`: `Active authentication session required.` |
| **Anonymous Guest Sign-In (`POST /auth/v1/signup {}`)** | **FAIL (Blocker)** | **`422`**: `Anonymous sign-ins are disabled` on remote Supabase Auth |
| Full rescue lifecycle (`create_service_request` → `dispatch_next_candidate` → `get_active_dispatch_status` → `accept_dispatch_offer` → `en_route` → `arrived` → `diagnosing` → `submit_quotation` → `respond_to_quotation` → `confirm_cash_settlement`) | **PASS** | `RDX-20261222-3267B5` dispatched (score `87.67`), quoted `350` BDT, accepted, cash settled `completed` |
| `cloudinary-sign` Edge Function | **PASS** | `200`, returned signed upload payload scoped to user folder |
| `admin-kyc-signed-url` & `admin-revoke-session` block `aal1` | **PASS** | Both returned `403` on `aal1` |
| Live TOTP MFA enroll + verify (`aal2`) | **PASS** | Elevated ephemeral admin session to `aal2` |
| All 7 read-only Admin RPCs on `aal2` | **PASS** | `200` on `admin_get_dashboard_metrics`, `admin_list_users`, `admin_list_verifications`, `admin_list_dispatches`, `admin_list_transactions`, `admin_list_audit_logs`, `admin_list_active_mechanics` |
| `admin-revoke-session` on `aal2` + instant revocation + audit log | **PASS** | `200`, deleted `1` session + `1` refresh token, wrote `REVOKE_USER_SESSION` audit log, motorist `session_valid` immediately became `false` |

---

## 3. Interactive UI Regression

### Live Post-Deploy Verification (2026-12-30, `rgzmoqpkugpcqfryrjkj`)
- **Migrations Applied:** `20261229205929` `guest_callback_phone_rpc` (Migration 14), `20261229210033` `disable_guest_anonymous_access` (Migration 15).
- **Edge Functions (`9/9 ACTIVE`):** Updated `cloudinary-sign` **v5**, `admin-kyc-signed-url` **v3**, `admin-revoke-session` **v3**, `aamarpay-init` **v3**, `aamarpay-verify` **v3**, `sslcommerz-init` **v6** (`verify_jwt: true`). Untouched: `dispatch-orchestrator` v3 (`verify_jwt: true`), `aamarpay-ipn` v2 (`verify_jwt: false`), `sslcommerz-ipn` v3 (`verify_jwt: false`).
- **Live Anonymous Session Block:** Transaction-local SQL assertion confirmed `public.is_active_session()` returns `FALSE` for JWT claim `is_anonymous: true`.
- **`standard_rate_cards` Policies:** Split into `rate_cards_select_all` (`SELECT`), `rate_cards_admin_insert` (`INSERT`), `rate_cards_admin_update` (`UPDATE`), `rate_cards_admin_delete` (`DELETE`); Supabase Performance Advisor `multiple_permissive_policies` warnings = **`0`** (6 `INFO` `unused_index` lints remain).
- **Live CORS Preflight (`admin-kyc-signed-url` & `admin-revoke-session`):**
  - `Origin: http://127.0.0.1:5173` → **`200 OK`**, `Access-Control-Allow-Origin: http://127.0.0.1:5173`, `Vary: Accept-Encoding, Origin`
  - `Origin: https://evil.example.com` → **`403 Forbidden`**, no `Access-Control-Allow-Origin`, `Vary: Accept-Encoding, Origin`
- **Baseline Row Counts Preserved (10/10 exact match):** `profiles: 15`, `mechanic_profiles: 5`, `mechanic_verifications: 3`, `service_requests: 20`, `quotations: 4`, `transactions: 3`, `admin_audit_logs: 3`, `auth_users: 8`, `mfa_factors: 0`, `storage_objects: 8`.

### Android Emulator (`emulator-5554`, rebuilt APK 2026-12-30)
- **Launch & Auth Screen:** **PASS** — clean `Sign In with Email` + `Continue with Google`, zero Guest Login / SMS OTP controls, `FATAL_EXCEPTIONS=0` (`next_01_login_no_guest.png`).
- **Sign Up Role Separation:** **PASS** — toggles strictly between `Motorist` and `Technician` (`one role per account`); zero public Admin signup, zero Guest / SMS OTP controls, `FATAL_EXCEPTIONS=0` (`next_02_signup_roles.png`).
- *(Prior Phase 9 baseline checks retained: Motorist Home/Activity `p9_04_motorist_home.png`, `p9_04b_motorist_activity.png`; Mechanic Home `p9_05b_mechanic_home.png`.)*

### Admin Web (`http://127.0.0.1:5173`, verified via `browser` subagent & `BROWSER_HOST_FACTS`)
- **Unauthenticated `/dashboard`:** **PASS** — redirected to `/login` with zero dashboard content exposed.
- **Login Page:** **PASS** — ROADIX Admin branding, zero public signup links, zero console errors, `27/27` load requests `200 OK`.
- **Password-only (`aal1`) Sign In:** **PASS** — blocked `/dashboard` and routed to `/mfa-challenge` (`Verify Authenticator Code`, `AAL2 CHALLENGE`), zero console errors.

---

## 4. Security, CORS, Environment & Deployment Readiness Audit

| Area | Status | Finding |
|---|---|---|
| Live Edge Functions (`9` deployed) | **PASS** | All `ACTIVE` with correct `verify_jwt` (`false` only on `aamarpay-ipn` and `sslcommerz-ipn`). All `13` inspected core `SECURITY DEFINER` RPCs have pinned `search_path`. |
| **Supabase Auth — Anonymous Sign-Ins** | **PASS (Deployed)** | Anonymous Guest Login permanently removed. UI/auth/routing removed, Edge Functions reject `is_anonymous` (`403`), **Migration 15** deployed live (`is_active_session()` returns `FALSE`). Keep Anonymous Sign-Ins disabled in Supabase Dashboard. |
| **Supabase Auth — Leaked Password Protection** | **WARN** | `auth_leaked_password_protection` disabled (`HaveIBeenPwned` check off). |
| **Supabase Security Advisor — PostGIS lints** | **INFO/NOISE** | `spatial_ref_sys` RLS disabled (system table), `postgis` in `public`, 3 `st_estimatedextent` PostGIS overloads executable by `anon`/`authenticated`. `31` ROADIX `SECURITY DEFINER` RPCs are flagged by default lint but enforce internal auth/role/MFA checks. |
| **Supabase Performance Advisor** | **PASS (INFO only)** | `multiple_permissive_policies` on `public.standard_rate_cards` **resolved (`0` warnings)** via Migration 15 split policies; `6` `unused_index` INFO items remain (expected at low QA volume). |
| **Edge Function CORS** | **PASS (Deployed)** | `admin-kyc-signed-url` v3 and `admin-revoke-session` v3 enforce `ADMIN_WEB_ALLOWED_ORIGINS` allowlist (verified live: `127.0.0.1:5173` `200`, `evil.example.com` `403`). Set production origin(s) in `ADMIN_WEB_ALLOWED_ORIGINS` secret before hosting cutover. |
| **Root `.env` Secret Hygiene** | **PASS** | Server-only keys (`SSLCOMMERZ_STORE_ID`, `SSLCOMMERZ_STORE_PASSWD`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET`, `CLOUDINARY_URL`) moved out of `.env` into gitignored `.env.server.local`. Client-only `.env` verified via `flutter build apk --debug --dart-define-from-file=.env` (`37.5s`, exit `0`). |
| **Local `admin-web/.env` Configuration** | **PASS** | Created gitignored `admin-web/.env` with public `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` only (`rgzmoqpkugpcqfryrjkj`); `admin-web` build verified (`ADMIN_DIST_SECRET_SCAN=0`) and local dev server running at `http://127.0.0.1:5173`. |
| **Android Release Signing** | **READY (Keystore Pending)** | `android/app/build.gradle.kts` loads `android/key.properties` and fails fast with `GradleException` on `*Release*` tasks if missing (never falls back to debug keys). Template provided at `android/key.properties.example`; no real keystore generated/committed. |
| **Android Deep Links** | **PASS** | `AndroidManifest.xml` declares intent filters for `io.supabase.roadix://login-callback` and `io.supabase.roadix://payment-callback`. |
| **Admin Web Deployment Config** | **READY (Hosting Pending)** | `admin-web/vercel.json` and `admin-web/public/_redirects` included for SPA deep-route fallbacks. Configure `VITE_SUPABASE_URL` & `VITE_SUPABASE_ANON_KEY` in hosting CI/CD before deploy. |
| **Admin Web Bundle Size** | **PASS** | Route lazy-loading (`React.lazy` + `Suspense`) and `manualChunks` (`vendor-react`, `vendor-supabase`) keep max JS chunk at `232.04 kB` (`<500 kB`, 0 warnings). |

---

## 5. Prioritized Remaining Actions (Manual / External)

1. **P0 — External Payment Gateways:**
   - **aamarPay:** Re-run the 10 remaining live sandbox E2E tests once `sandbox.aamarpay.com` recovers (still timed out at TCP connect on 2026-12-30).
   - **SSLCommerz:** Retained as legacy fallback; `sandbox.sslcommerz.com` is TCP-reachable (HTTP `405` on bare GET), resolve sandbox credential `502` response in Supabase Secrets / SSLCommerz portal if relying on SSLCommerz before aamarPay recovers.
2. **P0 — Android Production Upload Keystore:** Generate a production `.jks` keystore outside Git, copy `android/key.properties.example` → `android/key.properties` (gitignored), and configure CI secrets before Play Store release.
3. **P1 — Admin Account, TOTP Enrollment & Public Hosting:** Currently **`0` `admin` rows** exist in `public.profiles` (`auth.mfa_factors: 0`). Promote a chosen/created admin email, enroll TOTP at `http://127.0.0.1:5173`, then optionally deploy `admin-web/` to Vercel/Netlify/Cloudflare Pages and set `ADMIN_WEB_ALLOWED_ORIGINS` in Supabase Edge Function Secrets to the production origin.
4. **P1 — Supabase Auth Setting:** Enable **Leaked Password Protection** in Supabase Auth Dashboard (`HaveIBeenPwned`).
5. **P2 — Phase 12 Polish:** Schedule `MechanicHomeScreen` dark-card migration (`NFR-09`).

## 6. Not Tested in This Run
- Live aamarPay E2E checkout/callback/verify/idempotency/cancel (blocked by external provider outage).
- Live SSLCommerz checkout (Phase 7.2 sandbox credentials returned `502`; untouched per instruction).
- Interactive in-app `DispatchSettlementSheet` tap flow on `emulator-5554` (cash settlement verified via live RPC & Activity UI; widget tests pass).
- Interactive KYC upload/resubmission UI on `emulator-5554` (previously passed in Milestone 2).
- Interactive browser walkthrough of all 8 `aal2` Admin Web dashboard modules (gated cleanly at `/mfa-challenge` in browser; all 7 read-only Admin RPCs passed live with `aal2`).
