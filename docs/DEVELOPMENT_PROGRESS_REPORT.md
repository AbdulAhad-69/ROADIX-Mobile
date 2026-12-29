# ROADIX — Development Progress Report

**Date:** 2026-12-29  
**Scope:** 5-Objective Production Hardening Sprint (parallel swarm worktrees; local commits, **not yet pushed or deployed remotely**)  
**Remote Baseline Project:** `rgzmoqpkugpcqfryrjkj` (untouched in this sprint)

> [!NOTE]
> This report distinguishes honestly between **completed locally** (implemented on worktree branches, pending coordinator merge + verifier sign-off), **pending remote deploy** (requiring explicit authorization for Supabase/hosting), and **blocked externally** (outside repository control).

---

## Executive Summary (5 Objectives)

| # | Objective | Owner Branch | Repo Status | Remote / External Status |
|---|---|---|---|---|
| 1 | **Complete Guest Login Removal** (UI, auth, routing, Edge Functions, additive Migration 15) | `auth-guest` (`e8649ec`) | **Complete & merged** (`cb87780`, PG18 `16 PASSED`) | **Pending remote deploy** (Migration 15 + 4 Edge Functions; keep Anonymous Sign-Ins disabled in Supabase Dashboard) |
| 2 | **Admin Web Production Readiness & CORS Hardening** (SPA rewrites, lazy routes `<500 kB`, safe CSV export, `ADMIN_WEB_ALLOWED_ORIGINS`) | `admin-web` (`c61d950`) | **Complete & merged** (`cb87780`, `12/12` web, `14/14` CORS, max chunk `232.04 kB`) | **Pending hosting deploy & secret setup** (`VITE_SUPABASE_*`, `ADMIN_WEB_ALLOWED_ORIGINS`) |
| 3 | **Mobile Latency, Theme Clarity & Error-State Polish** (`SplashScreen` 1.6s delay removed, dead guest fallback removed, `MechanicShell` theme reconciled) | `mobile-pay-perf` (`b8a0af5`) | **Complete & merged** (`cb87780`, `flutter analyze` 0 issues) | **Pending device rebuild & cold-start timing check** |
| 4 | **Payment Gateway Modernization** (aamarPay promoted as primary online option; SSLCommerz retained as legacy/fallback with retirement gate) | `mobile-pay-perf` (`b8a0af5`) | **Complete & merged** (`cb87780`) | **Blocked externally** — `sandbox.aamarpay.com/jsonpost.php` timed out on 2026-12-29 probe (`aamarpay.com/` HTTP 200) |
| 5 | **GitHub CI/CD, Secret Hygiene, Repo Cleanup & Documentation Overhaul** (`.github/workflows/ci.yml`, PR template, `CONTRIBUTING.md`, `.env.example`, archived legacy reports, Mermaid README, refreshed docs) | `repo-docs` (`4950dac`) | **Complete & merged** (`cb87780`; `.env.example` test assertion synced) | Ready for push to trigger GitHub Actions CI |

> **Integrated Verification Snapshot (`main` at `cb87780`, verifier #15):**
> - `flutter analyze`: PASS (`No issues found! (ran in 4.2s)`)
> - `flutter test`: `+494 -1` solely due to `cloudinary_and_brand_assets_test.dart:141` asserting old `CLOUDINARY_CLOUD_NAME=kefzjqi3` in `.env.example` (fixed in this follow-up commit; re-verification pending)
> - `node --test supabase/tests/*.test.mjs`: PASS (`tests 34 | pass 34 | fail 0`)
> - `admin-web`: `typecheck` PASS, `npm test` PASS (`12/12`), `npm run build` PASS (max JS chunk `vendor-supabase` `232.04 kB` < `500 kB`, 0 warnings, `dist/_redirects` present)
> - Ephemeral PG18.7 replay (port `55432`, cleaned up): Migrations `08`–`15` OK, `disable_guest_anonymous_tests.sql` PASS (`16 PASSED`); pre-Migration-15 anonymous-guest assertions fail as expected with `ERROR: Active authentication session required.`
> - Secret hygiene scan: `0` hits in `lib/`, `admin-web/src/`, `admin-web/dist/`, `.env.example`, docs, and `.github/`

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

## Remaining Blockers Requiring User Action / External Recovery

1. **Authorization to push & deploy remotely** (Migration 15, hardened Edge Functions, `ADMIN_WEB_ALLOWED_ORIGINS`, Admin Web hosting env).
2. **Android release signing keystore** (`android/app/build.gradle.kts` currently uses debug signing for `release`).
3. **Supabase Auth Dashboard setting:** Enable **Leaked Password Protection** (`HaveIBeenPwned`).
4. **External payment gateway uptime:** Re-run 10 aamarPay sandbox E2E tests once `sandbox.aamarpay.com` recovers; only then execute SSLCommerz retirement.
5. **Phase 12 backlog:** `MechanicHomeScreen` dark-card migration (`NFR-09`), FCM/APNs push alerts (`FR-T03`), native foreground location service (`FR-T05`), offline sync queue (`NFR-06`), and flatbed towing escalation (`FR-T08`).
