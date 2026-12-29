# ROADIX Production Readiness & Full Application Regression Report

**Date:** 2026-12-29 *(updated from Phase 9 baseline 2026-12-23)*  
**Supabase Project:** `rgzmoqpkugpcqfryrjkj`  
**Android Emulator:** `emulator-5554` (Pixel 7 Pro)

## Milestone Status Summary

- **Phase 8 — aamarPay Integration:** **Deployed (`v2`) and promoted as primary online checkout option locally; sandbox E2E verification remains blocked by external provider connectivity.** (`sandbox.aamarpay.com` / `103.42.4.23` and `secure.aamarpay.com` timed out at TCP connect during Phase 8.1.) See [AAMARPAY_INTEGRATION.md](AAMARPAY_INTEGRATION.md).
- **Phase 9 — Production Readiness & Full Application Regression:** **Completed** (`489/489` Flutter tests, `19/19` Edge tests, `8/8` Admin Web tests, live RLS/Admin MFA checks passed on 2026-12-23 baseline).
- **Phase 10 — Current Remediation Sprint (Local Branches, Pending Merge & Remote Deploy):** Guest Login removal + Migration 15, Admin Web SPA rewrites/code-splitting/CSV export/CORS allowlisting, `SplashScreen` startup latency fix (`NFR-01`), aamarPay promotion with SSLCommerz retained as legacy, GitHub CI + docs overhaul. See [DEVELOPMENT_PROGRESS_REPORT.md](DEVELOPMENT_PROGRESS_REPORT.md) for current branch status and coordinator-verified test counts.

---

## 1. Automated Local Regression Results

| Suite | Result | Details |
|---|---|---|
| `flutter analyze` | **PASS** | `No issues found! (ran in 4.2s)`, exit `0` |
| `flutter test` | **PASS** | **`489 / 489` tests passed** (`31s`), exit `0` |
| Edge Function unit/security tests (`node --test`) | **PASS** | **`19 / 19` tests passed** (`sslcommerz_init.test.mjs`, `aamarpay_functions.test.mjs`, `260.8 ms`), exit `0` |
| Admin Web typecheck (`tsc --noEmit`) | **PASS** | exit `0` |
| Admin Web unit/auth/module tests (`node --test`) | **PASS** | **`8 / 8` tests passed** (`76.2 ms`), exit `0` |
| Admin Web production build (`vite build`) | **PASS** | `✓ built in 1.41s`, exit `0` *(warning: single JS chunk `570.24 kB` > `500 kB`)* |
| Secret hygiene scan (`lib/`, `admin-web/src/`, `admin-web/dist/`) | **PASS** | `SECRET_SCAN_MATCHES=0` |
| Flutter debug APK build & install (`emulator-5554`) | **PASS** | `flutter build apk --debug` (`30.7s`, exit `0`), `adb install -r` `Success`, `TOTAL_CRASH_LINES=0` |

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

### Android Emulator (`emulator-5554`, rebuilt APK)
- **Launch & Auth Screen:** **PASS** — clean rendering, zero crashes (`p9_01_launch.png`).
- **Sign Up Role Separation:** **PASS** — toggles strictly between `Motorist` and `Technician` (`one role per account`); zero public Admin signup (`p9_02_signup_roles.png`).
- **Guest SOS Entry:** **PASS (error UX) / BLOCKED (backend config)** — bottom sheet opens cleanly (`p9_03_guest_sos.png`); tapping `CONTINUE AS GUEST` displays clear graceful error: *"Guest emergency sessions are disabled on this server. Sign in with Email or Google, or dial 999 directly."* (`p9_03b_guest_result.png`).
- **Motorist Home & Activity:** **PASS** — dedicated `Home` / `Activity` / `Profile` shell (`p9_04_motorist_home.png`); Activity displays completed `Battery Dead • ৳ 350` rescue (`p9_04b_motorist_activity.png`).
- **Mechanic Home:** **PASS** — dedicated mechanic shell showing `Phase9 Isolated Garage`, `Workshop KYC Verified`, `ON DUTY`, `1 Rescues Completed`, `৳350 settled • 1 completed`, GPS permission retry banner, zero Motorist/Admin leakage (`p9_05b_mechanic_home.png`).

### Admin Web (`http://127.0.0.1:5173`, verified via `browser` subagent & `BROWSER_HOST_FACTS`)
- **Unauthenticated `/dashboard`:** **PASS** — redirected to `/login` with zero dashboard content exposed.
- **Login Page:** **PASS** — ROADIX Admin branding, zero public signup links, zero console errors, `27/27` load requests `200 OK`.
- **Password-only (`aal1`) Sign In:** **PASS** — blocked `/dashboard` and routed to `/mfa-challenge` (`Verify Authenticator Code`, `AAL2 CHALLENGE`), zero console errors.

---

## 4. Security, CORS, Environment & Deployment Readiness Audit

| Area | Status | Finding |
|---|---|---|
| Live Edge Functions (`9` deployed) | **PASS** | All `ACTIVE` with correct `verify_jwt` (`false` only on `aamarpay-ipn` and `sslcommerz-ipn`). All `13` inspected core `SECURITY DEFINER` RPCs have pinned `search_path`. |
| **Supabase Auth — Anonymous Sign-Ins** | **RESOLVED (Policy Change)** | Anonymous Guest Login removed from product scope. Local branch removes Guest UI/auth/routing, rejects `is_anonymous` (`403`) in Edge Functions, and adds **Migration 15** (`is_active_session()` fails closed). Keep Anonymous Sign-Ins disabled in Supabase Dashboard; deploy Migration 15 + Edge Functions remotely. |
| **Supabase Auth — Leaked Password Protection** | **WARN** | `auth_leaked_password_protection` disabled (`HaveIBeenPwned` check off). |
| **Supabase Security Advisor — PostGIS lints** | **INFO/NOISE** | `spatial_ref_sys` RLS disabled (system table), `postgis` in `public`, 3 `st_estimatedextent` PostGIS overloads executable by `anon`/`authenticated`. `31` ROADIX `SECURITY DEFINER` RPCs are flagged by default lint but enforce internal auth/role/MFA checks. |
| **Supabase Performance Advisor** | **WARN/INFO** | `multiple_permissive_policies` on `public.standard_rate_cards` (`rate_cards_admin_write`, `rate_cards_select_all`); `6` `unused_index` INFO items (expected at low QA volume). |
| **Edge Function CORS** | **FIXED LOCALLY / PENDING DEPLOY** | `admin-kyc-signed-url` and `admin-revoke-session` updated on the `admin-web` branch to enforce `ADMIN_WEB_ALLOWED_ORIGINS` allowlist instead of `*`. Deploy remotely and set secret before production launch. |
| **Root `.env` Secret Hygiene** | **WARN** | Gitignored root `.env` co-locates server-only secrets (`SSLCOMMERZ_STORE_PASSWD`, `CLOUDINARY_API_SECRET`, `CLOUDINARY_URL`) with client keys. **Never** run release builds with `--dart-define-from-file=.env`. Separate server secrets into Supabase Secrets / CI only. |
| **Android Release Signing** | **BLOCKER** | `android/app/build.gradle.kts` `release` buildType still uses `signingConfigs.getByName("debug")`. Configure a production upload keystore before Play Store release. |
| **Android Deep Links** | **PASS** | `AndroidManifest.xml` declares intent filters for `io.supabase.roadix://login-callback` and `io.supabase.roadix://payment-callback`. |
| **Admin Web Deployment Config** | **FIXED LOCALLY / PENDING HOSTING** | `admin-web/vercel.json` and `admin-web/public/_redirects` added on `admin-web` branch for SPA deep-route fallbacks. Configure `VITE_SUPABASE_URL` & `VITE_SUPABASE_ANON_KEY` in hosting CI/CD before deploy. |
| **Admin Web Bundle Size** | **FIXED LOCALLY** | Route lazy-loading (`React.lazy` + `Suspense`) and `manualChunks` (`vendor-react`, `vendor-supabase`) added on `admin-web` branch to eliminate the `>500 kB` single-chunk warning. |

---

## 5. Prioritized Remaining Blockers

1. **P0 — External Payment Gateways:**
   - **aamarPay:** Re-run the 10 remaining live sandbox E2E tests once `sandbox.aamarpay.com` recovers (including Android WebView checkout with the rebuilt APK). Keep disabled/unpromoted for production until verified.
   - **SSLCommerz:** Resolve the separate Phase 7.2 sandbox credential `502` response in Supabase Secrets / SSLCommerz portal before relying on SSLCommerz in production.
2. **P0 — Remote Deployment of Hardening Changes:** Apply Migration 15 (`disable_guest_anonymous_access`) and redeploy hardened Edge Functions (`aamarpay-init`, `aamarpay-verify`, `cloudinary-sign`, `sslcommerz-init`, `admin-kyc-signed-url`, `admin-revoke-session`), and set `ADMIN_WEB_ALLOWED_ORIGINS`. *(Guest Login is intentionally removed — keep Anonymous Sign-Ins disabled in Dashboard.)*
3. **P0 — Android Release Signing:** Replace debug signing in `android/app/build.gradle.kts` with a production keystore via `key.properties` / CI secrets.
4. **P1 — Admin Web Hosting Env:** Configure `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` on Vercel/Netlify/Cloudflare Pages (SPA rewrites now included in repo).
5. **P1 — Auth & Secret Hygiene:** Enable **Leaked Password Protection** in Supabase Auth and separate server-only secrets out of any developer `.env` used for Flutter builds (follow `.env.example`).
6. **P2 — Database Policy & Phase 12:** Tighten `standard_rate_cards` `SELECT` policy to remove the duplicate permissive policy warning; schedule `MechanicHomeScreen` dark-card migration (`NFR-09`).

## 6. Not Tested in This Run
- Live aamarPay E2E checkout/callback/verify/idempotency/cancel (blocked by external provider outage).
- Live SSLCommerz checkout (Phase 7.2 sandbox credentials returned `502`; untouched per instruction).
- Interactive in-app `DispatchSettlementSheet` tap flow on `emulator-5554` (cash settlement verified via live RPC & Activity UI; widget tests pass).
- Interactive KYC upload/resubmission UI on `emulator-5554` (previously passed in Milestone 2).
- Interactive browser walkthrough of all 8 `aal2` Admin Web dashboard modules (gated cleanly at `/mfa-challenge` in browser; all 7 read-only Admin RPCs passed live with `aal2`).
