# ROADIX — Development Progress Report

**Date:** 2026-12-30  
**Scope:** Live Supabase deployment (Migrations 14–15 + 6 Edge Functions), Android release signing setup, permanent Guest/OTP removal cleanup, full verification & emulator update  
**Remote Project:** `rgzmoqpkugpcqfryrjkj` *(Migrations 14–15 and 6 Edge Functions deployed live; uncommitted local edits left in working tree)*

> [!NOTE]
> All 5 objectives from commit `1c312e6` plus follow-up hardening are verified locally and deployed to remote Supabase (`rgzmoqpkugpcqfryrjkj`). Only external provider recovery (`sandbox.aamarpay.com`) and manual Dashboard/keystore/hosting tasks remain.

---

## Executive Summary (5 Objectives)

| # | Objective | Owner Branch | Repo Status | Remote / External Status |
|---|---|---|---|---|
| 1 | **Complete Guest Login & SMS OTP Removal** (UI, auth, routing, Edge Functions, additive Migration 15, docs/SQL suites) | `main` (`1c312e6` + working tree) | **Complete** (`flutter test` `495/495`, PG18 `93/93` SQL assertions) | **Deployed live** (Migration 14 `20261229205929`, Migration 15 `20261229210033`, `cloudinary-sign` v5, `aamarpay-init` v3, `aamarpay-verify` v3, `sslcommerz-init` v6) |
| 2 | **Admin Web Production Readiness & CORS Hardening** (SPA rewrites, lazy routes `<500 kB`, safe CSV export, `ADMIN_WEB_ALLOWED_ORIGINS`) | `main` (`1c312e6`) | **Complete** (`12/12` web, `14/14` CORS, max chunk `232.04 kB`) | **Edge Functions deployed live** (`admin-kyc-signed-url` v3, `admin-revoke-session` v3; CORS verified `200`/`403`). Hosting deploy, `VITE_SUPABASE_*`, `ADMIN_WEB_ALLOWED_ORIGINS` & TOTP enrollment pending |
| 3 | **Mobile Latency, Theme Clarity & Error-State Polish** (`SplashScreen` 1.6s delay removed, dead guest fallback removed, `error_formatter.dart` cleaned, `MechanicShell` theme reconciled) | `main` (`1c312e6` + working tree) | **Complete** (`flutter analyze` 0 issues) | **Installed & visually verified on `emulator-5554`** (`FATAL_EXCEPTIONS=0`, `next_01_login_no_guest.png`, `next_02_signup_roles.png`) |
| 4 | **Payment Gateway Modernization** (aamarPay promoted as primary online option; SSLCommerz retained as legacy/fallback) | `main` (`1c312e6`) | **Complete** | **Blocked externally** — `sandbox.aamarpay.com/jsonpost.php` timed out at `5.01s` on 2026-12-30 |
| 5 | **Android Release Signing, CI/CD, Secret Hygiene & Docs** (`build.gradle.kts` fail-fast `key.properties` loader, `key.properties.example`, `.github/workflows/ci.yml`, `SRS_TRACEABILITY_MATRIX.md`, archived reports) | `main` (`1c312e6` + working tree) | **Complete** (debug APK builds cleanly in `114.4s`) | Production upload keystore pending outside Git |

> **Verified Snapshot (2026-12-30):**
> - `flutter analyze`: **PASS** (`No issues found! (ran in 52.9s)`)
> - `flutter test`: **PASS** (`495 / 495` tests passed)
> - `node --test supabase/tests/*.test.mjs`: **PASS** (`34 / 34` passed)
> - `admin-web`: `typecheck` **PASS**, `npm test` **PASS** (`12 / 12`), `vite build` **PASS** (`1.58s`, max chunk `vendor-supabase` `232.04 kB` `<500 kB`, 0 warnings)
> - Ephemeral PG18.7 replay (Migrations `08`–`15`, port `55432`, cleaned up): **PASS** (`disable_guest_anonymous_tests.sql`: `16`, `phase2_migration13_security_tests.sql`: `68`, `stage10_1_guest_callback_phone_tests.sql`: `9` → **`93 / 93` assertions passed**)
> - Live Supabase (`rgzmoqpkugpcqfryrjkj`): Migrations 14 & 15 active, `9/9` Edge Functions `ACTIVE`, `multiple_permissive_policies` warnings **`0`**, anonymous `is_active_session()` = `FALSE`, CORS `200`/`403` verified, `10/10` baseline row counts intact
> - Emulator (`emulator-5554`): `flutter build apk --debug` (`114.4s`) + `adb install -r` `Success`, `FATAL_EXCEPTIONS=0`, login & signup screenshots visually inspected

---

## Objective 1 — Complete Guest Login Removal (`auth-guest`)

- **Scope:** Remove "Continue as Guest" UI from `LoginScreen`, remove anonymous auth helpers from `SupabaseService`, fail closed for anonymous sessions in `AuthAccountContext` / `route_guards.dart` / `app_routes.dart`, return `HTTP 403` for `ctx.is_anonymous === true` in `cloudinary-sign`, `aamarpay-init`, `aamarpay-verify`, and `sslcommerz-init`, and add additive **Migration 15** (`20261229000015_disable_guest_anonymous_access.sql`) so `is_active_session()` returns `FALSE` for anonymous users without dropping columns or deleting existing data.
- **Preserved:** Motorist & Mechanic Email/Password login/signup, Google OAuth, `AccountStatusScreen` handling for suspended/revoked/anonymous/admin accounts, and historical migrations `01`–`14`.
- **Verification Target:** `flutter analyze`, affected auth/guest tests, `node --test supabase/tests/sslcommerz_init.test.mjs supabase/tests/aamarpay_functions.test.mjs`, and isolated PG18 replay of Migrations `08`–`15` + `disable_guest_anonymous_tests.sql`.
- **Remote Action Required:** Apply Migration 15 and redeploy the 4 updated Edge Functions after explicit authorization.

## Objective 2 — Admin Web Production Readiness & CORS Hardening (`admin-web`)

- **Scope:** Add SPA deep-route fallbacks (`admin-web/vercel.json`, `admin-web/public/_redirects`), lazy-load route pages with `manualChunks` (`vendor-react`, `vendor-supabase`) to eliminate the `>500 kB` chunk warning, add RFC-4180 + formula-injection-safe CSV export for `FinancialsPage` and `AuditLogsPage` using live RPC rows only, tighten CORS on `admin-kyc-signed-url` and `admin-revoke-session` via `ADMIN_WEB_ALLOWED_ORIGINS` (with unit tests in `supabase/tests/admin_cors.test.mjs`), and polish loading/empty/error UX states.
- **Preserved:** Zero mock data, zero `service_role` keys, zero public signup, mandatory `aal2` TOTP MFA gate.
- **Verification Target:** `npm run typecheck`, `npm test`, `npm run build` (all JS chunks `<500 kB`), and `node --test supabase/tests/admin_cors.test.mjs`.
- **Remote Action Required:** Configure `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY` on static host, set `ADMIN_WEB_ALLOWED_ORIGINS` in Supabase Secrets, and redeploy both Admin Edge Functions.

## Objective 3 — Mobile Latency, Theme Clarity & Polish (`mobile-pay-perf`)

- **Scope:** Remove the hardcoded `1600 ms` `Timer` delay in `SplashScreen` (`NFR-01`), clean up dead `isAnonymous` / `guestCallbackPhone` fallbacks in `dispatch_screen.dart` (coordinating with `auth-guest`), reconcile `MechanicShell` theme documentation (`MechanicTheme.industrialLight` retained until Phase 12 dark-card migration to preserve contrast), and perform minimal high-impact fixes for redundant queries / mounted checks / error states.
- **Verification Target:** `flutter analyze` and relevant `flutter test` suites.

## Objective 4 — Payment Gateway Modernization (`mobile-pay-perf`)

- **Scope:** Promote `aamarPay-Online` as the primary/default online checkout option in `DispatchSettlementSheet`, clearly label SSLCommerz as **legacy / fallback**, and keep **Cash Settlement** unchanged.
- **External Blocker:** SSLCommerz code, Edge Functions, and secrets are intentionally **retained** until all 10 live aamarPay sandbox E2E tests pass (see [AAMARPAY_INTEGRATION.md](AAMARPAY_INTEGRATION.md)).
- **Live Reachability Fact (2026-12-29, HEAD 6s timeout, `#9`):** `https://sandbox.aamarpay.com/jsonpost.php` **TIMED OUT**; `https://aamarpay.com/` returned **HTTP 200**. E2E checkout remains unverified.

## Objective 5 — GitHub CI/CD, Secret Hygiene & Documentation (`repo-docs`)

- **Added:**
  - [.github/workflows/ci.yml](../.github/workflows/ci.yml) — 3 CI jobs: `secret-hygiene` (blocks forbidden secrets in `lib/` & `admin-web/src/` and tracked `.env` files), `flutter` (`flutter analyze` + `flutter test`), and `edge-and-admin-web` (`node --test supabase/tests/*.test.mjs`, `admin-web` `npm ci && npm run typecheck && npm test && npm run build`).
  - [.github/pull_request_template.md](../.github/pull_request_template.md) — Verification checklist, security/secret safety checks, and deploy notes.
  - [CONTRIBUTING.md](../CONTRIBUTING.md) — Branching strategy, Conventional Commits, PR checks, and secret-safety rules.
  - This report (`docs/DEVELOPMENT_PROGRESS_REPORT.md`).
- **Updated:**
  - [.env.example](../.env.example) — Strict separation of client-safe defines vs. server-only Supabase Edge Function Secrets (zero real secrets or project cloud names).
  - [README.md](../README.md) — Current accurate status table plus 3 Mermaid diagrams (system architecture flowchart, dispatch/settlement sequence diagram, and 9-table PostgreSQL ER diagram) and Phase 10–12 roadmap.
  - [ARCHITECTURE.md](ARCHITECTURE.md), [DEPLOYMENT_GUIDE.md](DEPLOYMENT_GUIDE.md), [SECURITY_MODEL.md](SECURITY_MODEL.md), [SRS_TRACEABILITY_MATRIX.md](SRS_TRACEABILITY_MATRIX.md), [PRODUCTION_READINESS_REPORT.md](PRODUCTION_READINESS_REPORT.md), [AAMARPAY_INTEGRATION.md](AAMARPAY_INTEGRATION.md), and [phases/PHASE_01.md](phases/PHASE_01.md).
- **Archived via `git mv` (full Git history preserved):**
  - `docs/archive/IMPLEMENTATION_BLOCKERS.md`
  - `docs/archive/PHASE_04.md`
  - `docs/archive/ROADIX_AUDIT_REPORT.md`
  - `docs/archive/ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md`
  - `docs/archive/ROADIX_REVISED_ARCHITECTURE_AND_IMPLEMENTATION_ROADMAP.md`

---

## Remaining Manual Actions & External Dependencies

1. **Admin account & TOTP setup:** Currently **`0` `admin` rows** exist in `public.profiles` (`auth.mfa_factors: 0`). Create/pick an admin email, promote it, then sign in at `http://127.0.0.1:5173` (local `admin-web/.env` is already configured and running) to enroll Google Authenticator.
2. **Production Android upload keystore:** Generate `.jks` outside Git and create gitignored `android/key.properties` from `android/key.properties.example`.
3. **Admin Web public hosting (optional):** Deploy `admin-web/` to Vercel/Netlify/Cloudflare Pages with `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY`, then set `ADMIN_WEB_ALLOWED_ORIGINS` in Supabase Edge Function Secrets.
4. **Supabase Auth Dashboard setting:** Enable **Leaked Password Protection** (`HaveIBeenPwned`).
5. **External payment gateway uptime:** Re-run the 10 aamarPay sandbox E2E tests once `sandbox.aamarpay.com` recovers; keep SSLCommerz (`sandbox.sslcommerz.com` reachable, HTTP `405` on bare GET) as legacy fallback until then.
6. **Phase 12 backlog:** `MechanicHomeScreen` dark-card migration (`NFR-09`), FCM/APNs push alerts (`FR-T03`), native foreground location service (`FR-T05`), offline sync queue (`NFR-06`), and flatbed towing escalation (`FR-T08`).

*(Completed on 2026-12-30: Root `.env` secret separation into `.env.server.local`, `admin-web/.env` creation + `ADMIN_DIST_SECRET_SCAN=0` build, and `flutter build apk --debug --dart-define-from-file=.env` installed on `emulator-5554`.)*
