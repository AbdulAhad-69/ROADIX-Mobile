# ROADIX — Revised Architecture & Implementation Roadmap

**Document Type:** Architecture Replanning & Phase 0.5 Definitive Roadmap (Planning-Only Deliverable)  
**Target Workspace:** `C:\Users\aahad\ROADIX-Mobile`  
**Shared Supabase Project:** `rgzmoqpkugpcqfryrjkj` *(read-only planning; remote live DB not modified or queried during Phase 0.5)*  
**Status:** Awaiting Explicit User Approval Before Implementation  
**Baseline Verified On Disk:** Branch `main` (clean working tree prior to creating this report), `flutter analyze` exit `0` (`No issues found!`), `flutter test` exit `0` (`456 passed, 0 failed, 0 skipped`).

> **Evidence & Epistemic Labeling Convention:** Throughout this report, statements are explicitly distinguished as **[Verified Fact]** (directly inspected in workspace source/SQL/config files), **[Recommendation]** (proposed architectural/engineering decision), **[Assumption]** (operational premise requiring validation), or **[Unverified / Unresolved]** (cannot be confirmed from local disk, including remote Supabase runtime settings and the absent `Roadix SRS.pdf` file).

---

## 1. Executive Summary

### 1.1 Strategic Realignment
This plan supersedes both the legacy unified three-role mobile vision (which placed Admin inside Flutter) and the interim Phase 0 proposal to split Motorist and Mechanic into two separate Flutter projects. Under the clarified product direction, ROADIX consists of **two independent frontend codebases sharing one existing Supabase backend**:

1. **One Flutter Mobile Application (`roadix_mobile`)** delivering **two completely distinct, purpose-built mobile experiences** inside a single binary:
   - **ROADIX Motorist Experience** — dedicated registration/onboarding, emergency-first dashboard, independent navigation shell, Motorist theme, SOS/triage, vehicle garage, dispatch tracking, quotations, settlement, invoices/history, and ratings.
   - **ROADIX Mechanic Experience** — dedicated registration/onboarding, workshop & private KYC verification workflow, dedicated Mechanic dashboard, independent navigation shell, Mechanic theme accent, duty controls, 10s GPS sync, offer alerts/lifecycle, navigation, diagnostic quotations, and earnings/history.
   - **Zero Admin UI or Admin Role Entry** inside Flutter.
2. **One Independent React + TypeScript Admin Website (`admin-web/`)** — standalone Vite + React + TypeScript web application with its own URL, build, deployment, admin-only login, mandatory TOTP MFA (`aal2`), desktop-first responsive layout, protected routes, real Supabase integration (no `service_role` in browser, no public admin registration), and full audit logging.
3. **One Shared Supabase Backend (`supabase/`)** — preserving Supabase Auth, PostgreSQL, PostGIS, RLS, existing Migrations `01`–`12`, RPCs, Edge Functions, Realtime, private Storage (`mechanic-verifications`), and all completed **Milestone 1** (Dispatch Engine Stabilization) and **Milestone 2** (Mechanic KYC, Workshop Editor, GPS, Earnings/History) functionality.

### 1.2 Feasibility of a Single Flutter Mobile Application
**[Verified Fact]** No technical constraint in `C:\Users\aahad\ROADIX-Mobile` prevents shipping Motorist and Mechanic as two deeply isolated experiences inside **one** Flutter binary. In fact, keeping one Flutter application (`com.roadix.roadix_mobile`) eliminates major risks that a two-binary split would have created:
- Eliminates Android/iOS custom URL scheme collisions (`io.supabase.roadix://login-callback` and `io.supabase.roadix://payment-callback` in `app_config.dart:88-89`, `AndroidManifest.xml:31-42`, `Info.plist:35-45`, and `sslcommerz-init/index.ts:112-114`).
- Avoids duplicating Android/iOS native Maps, GPS, and WebView manifest configuration.
- Preserves all 456 passing Flutter tests and shared low-level infrastructure without premature multi-package splitting.

### 1.3 Critical Findings Driving Roadmap Order
1. **Critical Backend Security Gaps Must Precede UI/Admin Rollout:**
   - `public.is_admin()` (`20261118000009:99-128`) short-circuits `RETURN TRUE` on JWT `app_metadata` without checking `profiles.is_active = TRUE` or MFA (`aal2`).
   - `profiles.is_active` is not enforced in core transactional RPCs (`create_service_request`, `accept_dispatch_offer`, `submit_quotation`, `respond_to_quotation`, `confirm_cash_settlement`), `mechanics_update_own`, or Edge Functions (`cloudinary-sign`, `sslcommerz-init`).
   - `protect_profile_privileged_fields()` has **no `CREATE TRIGGER ... ON public.profiles`** in local migrations `01`–`12` (remote attachment is **[Unverified]**).
   - `standard_rate_cards` RLS (`20261118000009:622-626`) defines `rate_cards_admin_write`, yet line `626` only grants `SELECT` to `authenticated`, blocking direct admin writes unless granted or wrapped by an admin RPC.
2. **Current Flutter Role Separation Is Incomplete:**
   - `route_guards.dart:20-29`, `splash_screen.dart:48-60`, and `login_screen.dart:92-104` fall through to Motorist `AppRoutes.home` for any non-`'mechanic'` role (including `'admin'`, `null`, or unknown roles).
   - Mechanics are never blocked from Motorist routes, can exit `MechanicHomeScreen` directly into `EmergencyHomeScreen` (`mechanic_home_screen.dart:711-722`), and can re-enter from `ProfileScreen` (`profile_screen.dart:837-913`).
   - Seventeen `MaterialPageRoute` navigations bypass `GoRouter` guards.
3. **Admin Frontend Is Completely Absent & Admin Backend Is Partial:**
   - Zero React/TypeScript web app exists (`web/` is stock Flutter Web boilerplate).
   - Database primitives exist (`is_admin()`, `admin_audit_logs`, `review_mechanic_verification`, `set_user_role`, `admin_override_service_request`, `mechanic-verifications` Storage policy), but legacy `admin_get_*` queue/dashboard RPCs were dropped in `M09:18-21`, and no `disputes`/`complaints` table exists in migrations `01`–`12`.
4. **Missing Uploaded SRS File:**
   - **[Unverified]** `Roadix SRS.pdf` was not present in `C:\Users\aahad\ROADIX-Mobile` or attached to the session. SRS-only clauses beyond what existing `docs/` and test titles cite (`SRS §R1..§R4`) are explicitly flagged for user confirmation.

---

## 2. Confirmed Target Architecture

```mermaid
flowchart TB
    subgraph Mobile["ONE Flutter Mobile Application (roadix_mobile)"]
        direction TB
        Entry["Entry / Welcome Gate\nSign In · I'm a Motorist · I'm a Mechanic · Emergency SOS"]
        AuthGuard["Fail-Closed Auth & Role Guard\nReads server get_my_account_context()\nBlocks admin / suspended / unknown"]
        subgraph MotoristExp["ROADIX Motorist Experience"]
            MOnboard["Motorist Onboarding\nProfile + Primary Vehicle"]
            MShell["Motorist Navigation Shell\nHome · Activity · Profile\nShowroom Porcelain & Caliper Crimson"]
            MFlows["SOS 999 · 4-Step Triage · Dispatch Radar\nLive ETA · Quotes · SSLCommerz/Cash · Invoices"]
        end
        subgraph MechanicExp["ROADIX Mechanic Experience"]
            MechOnboard["Mechanic Onboarding\nWorkshop Setup + Private KYC"]
            MechShell["Mechanic Navigation Shell\nConsole · Active Job · Earnings · Workshop/Account\nWorkshop Slate & Safety Crimson/Amber Accent"]
            MechFlows["Duty Toggle · 10s GPS Sync · 45s Offers\nJob Lifecycle · Quotes · Cash Confirm · History"]
        end
        SharedMobile["Shared Mobile Core & UI\nSupabaseClient · AuthRepository · AppConfig\nGeocoding · Notifications · Cloudinary · RoadixMapView"]
        Entry --> AuthGuard
        AuthGuard -->|"role='motorist' & active\n(or Guest on Emergency routes)"| MotoristExp
        AuthGuard -->|"role='mechanic' & active"| MechanicExp
        MotoristExp --> SharedMobile
        MechanicExp --> SharedMobile
    end

    subgraph AdminWeb["INDEPENDENT Admin Website (admin-web/ — React + TS + Vite)"]
        direction TB
        AdminLogin["Admin-Only Login + Mandatory TOTP MFA (aal2)\nNo Public Registration · No Service-Role Key"]
        AdminShell["Desktop-First Protected Admin Shell\nSidebar · Role/Session Guard · Audit Context"]
        AdminMods["Overview · Live Radar · KYC Queue · Motorists\nMechanics · Dispatches · Disputes · Financials\nRate Cards · Admins & Audit Logs"]
        AdminLogin --> AdminShell --> AdminMods
    end

    subgraph Supabase["Shared Supabase Backend (rgzmoqpkugpcqfryrjkj)"]
        direction TB
        SBAuth["Supabase Auth\nEmail/Password · Google OAuth · Guest Anon · TOTP MFA"]
        SBDB[("PostgreSQL + PostGIS\nRLS · Triggers · SECURITY DEFINER RPCs\nis_admin() · is_admin_mfa() · is_active")]
        SBStore["Supabase Storage\nPrivate mechanic-verifications · avatars · fault-photos"]
        SBRT["Supabase Realtime\nservice_requests · dispatch_offers · quotations"]
        SBEdge["Edge Functions (Deno)\nShared: dispatch-orchestrator · sslcommerz-init/ipn · cloudinary-sign\nAdmin: admin-revoke-session · admin-kyc-signed-url"]
    end

    SharedMobile -->|"HTTPS / Anon Key + User JWT"| SBAuth
    SharedMobile -->|"PostgREST / RPC / RLS"| SBDB
    SharedMobile -->|"Signed / Owner Storage"| SBStore
    SharedMobile -->|"WebSocket + RLS"| SBRT
    SharedMobile -->|"Bearer JWT"| SBEdge

    AdminWeb -->|"HTTPS / Anon Key + Admin aal2 JWT"| SBAuth
    AdminWeb -->|"Admin RPCs (is_admin_mfa)"| SBDB
    AdminWeb -->|"60s Audited Signed URLs"| SBEdge
    AdminWeb -->|"WebSocket + Admin RLS"| SBRT
```

---

## 3. Current Repository Assessment

**[Verified Facts]** Inspected directly on `C:\Users\aahad\ROADIX-Mobile` (branch `main`, clean working tree):

- **Application Entry & Build Configuration:**
  - `pubspec.yaml` (`name: roadix_mobile`, Dart SDK `^3.13.2`): uses `flutter_riverpod ^2.6.1`, `go_router ^14.8.1`, `supabase_flutter ^2.8.4`, `flutter_secure_storage ^11.2.0`, `maplibre_gl ^0.27.1`, `google_maps_flutter ^2.19.0`, `geolocator ^14.0.3`, `image_picker ^1.1.2`, `webview_flutter ^4.14.1`, `pdf ^3.13.1`, `share_plus ^13.3.1`, `url_launcher ^6.3.3`, `http ^1.2.0`, `crypto ^3.0.8`.
  - `android/app/build.gradle.kts:8,19,21-22`: `namespace` and `applicationId` = `com.roadix.roadix_mobile`, `minSdk = maxOf(flutter.minSdkVersion, 24)`.
  - `android/app/src/main/AndroidManifest.xml:31-42` & `ios/Runner/Info.plist:35-45`: deep link scheme `io.supabase.roadix` (`login-callback`, `payment-callback`).
  - `lib/main.dart:12-35` initializes `AppConfig`, `Supabase.initialize(...)`, and mounts `ProviderScope(child: RoadixApp())`.
  - `web/` contains only stock Flutter Web bootstrap (`favicon.png`, `index.html`, `manifest.json`, `icons/`). **No React, TypeScript, Vite, or `package.json` exists anywhere in the repository.**
- **Navigation & Coupling Hotspots:**
  - `lib/src/app/router/app_routes.dart:2-26`: 14 flat routes sharing Motorist paths + `/mechanic`.
  - `lib/src/app/router/route_guards.dart:7-30`: defaults non-`'mechanic'` users to `AppRoutes.home`, never blocks mechanics from Motorist paths, ignores `profiles.is_active` and `user.isAnonymous`.
  - 17 `MaterialPageRoute` call sites (`route_guards.dart:44`, `activity_screen.dart:541`, `dispatch_settlement_sheet.dart:294`, `fault_details_screen.dart:686`, `location_confirm_screen.dart:608`, `location_permission_screen.dart:79,99,134,410`, `vehicle_select_screen.dart:654`, `mechanic_home_screen.dart:718`, `emergency_home_screen.dart:244,416,430,447,689`, `profile_screen.dart:842`).
  - `lib/src/core/network/supabase_service.dart` (1,205 lines): mixes Auth, Profiles, Motorist CRUD/Dispatch/Payments/Reviews, and Mechanic KYC/Workshop/Offers/Quotes/Earnings, and imports `TriageController` (`supabase_service.dart:11,106`), creating an inverted `core -> feature` dependency.
- **Database Migrations & Edge Functions:**
  - `supabase/migrations/`: 11 numbered migrations (`20261118000001`..`05`, `07`..`09`, `20261204000010`..`12`; **no `06`**, **no `supabase/config.toml`**) plus `ROADIX_Local_PostgreSQL_Auth_Compatibility.sql`.
  - Clean-room drift exists between early `M01`–`M05` (`profiles.role TEXT`, `quotations.inspection_fee`, `transactions.method`) and reconciled `M08`–`M12` (`user_role` enum, `profiles.user_id`/`is_active`, `quotations.diagnostic_fee`/`line_items`, `transactions.payment_method`/`gateway_transaction_id`/`metadata`, `admin_audit_logs.payload`).
  - `supabase/functions/`: 4 Edge Functions (`cloudinary-sign`, `dispatch-orchestrator`, `sslcommerz-init`, `sslcommerz-ipn`).
- **Tests:**
  - 30 Dart test files (`test/unit/`: 15 files, `test/e2e/`: 13 files, plus `test/e2e_showcase_test.dart`, `test/widget_test.dart`).
  - Baseline verified: `flutter analyze` -> `No issues found! (ran in 4.3s)` (exit `0`); `$env:NO_PROXY='127.0.0.1,localhost'; flutter test` -> `00:33 +456: All tests passed!` (exit `0`, 0 failed, 0 skipped).
  - Zero executable PostgreSQL RLS tests, zero Deno Edge Function tests, zero React/Web tests.

---

## 4. Existing Feature Inventory

| Domain | Feature / Module | Status on Disk | Key Verified Files & Backend Hooks | Gaps Relative to Target Architecture |
|---|---|---|---|---|
| **Auth** | Email/Password Sign-In & Sign-Up | **Implemented (Shared)** | `login_screen.dart`, `supabase_service.dart:60-83`, `handle_new_user()` (`M09`) | Single shared form with Motorist/Technician chips; no password reset UI; no distinct Motorist vs Mechanic entry/onboarding journeys. |
| **Auth** | Google OAuth | **Implemented (Shared)** | `login_screen.dart:41-65`, `supabase_service.dart:91-97`, `app_config.dart:88` | Routes non-mechanics straight to `/home`; skips `ProfileSetupScreen` and lacks Mechanic OAuth onboarding/role check. |
| **Auth** | Guest Emergency Access | **Implemented** | `login_screen.dart:152-253` (`signInAnonymously`) | Router treats anonymous users identically to signed-in users (`isSignedIn: user != null`), leaving `/profile` & `/activity` reachable. |
| **Motorist** | Emergency Home & 3-Tab Shell | **Implemented** | `emergency_home_screen.dart`, `search_bottom_sheet.dart`, `notifications_bottom_sheet.dart` | Uses `IndexedStack` + imperative `MaterialPageRoute` pushes instead of guarded Motorist `GoRouter` shell. |
| **Motorist** | Emergency SOS (999 + SMS) | **Implemented** | `sos_screen.dart`, `phone_utils.dart` | Works on authenticated/guest sessions; should also be directly reachable from Welcome screen without login friction. |
| **Motorist** | 4-Step Emergency Triage | **Implemented** | `triage_controller.dart`, `location_permission_screen.dart`, `location_confirm_screen.dart`, `vehicle_select_screen.dart`, `fault_details_screen.dart`, `cloudinary_service.dart` | Static `_draftCache` cleared only inside `SupabaseService.signOut()`, not on passive auth state swap. |
| **Motorist** | Automated Dispatch, Live Tracking & Fallback | **Implemented (M1)** | `dispatch_screen.dart`, `dispatch_radar_view.dart`, `M11` RPCs (`get_active_dispatch_status`, `list_nearby_verified_workshops`), `dispatch-orchestrator` | Fully working; must be preserved without regression. |
| **Motorist** | Quotations, Payments, PDF Invoices & Reviews | **Implemented** | `dispatch_quotation_sheet.dart`, `dispatch_settlement_sheet.dart`, `sslcommerz_checkout_screen.dart`, `sslcommerz_service.dart`, `dispatch_review_dialog.dart`, `activity_screen.dart`, `invoice_pdf_service.dart`, `sslcommerz-init/ipn` | `sslcommerz-init` lacks `profiles.is_active` check. |
| **Motorist** | Garage, Contacts, Wallets & Profile | **Implemented** | `profile_screen.dart`, `edit_profile_sheet.dart`, `vehicle_editor_sheet.dart`, `contact_editor_sheet.dart`, `wallet_editor_sheet.dart` | Contains unwanted Technician Console switcher (`profile_screen.dart:837-913`). |
| **Mechanic** | Private KYC Upload, Signed Preview & Resubmission | **Implemented (M2)** | `mechanic_verification_card.dart`, `supabase_service.dart`, `M12` (`mechanic-verifications` bucket, 5-arg `submit_mechanic_verification`, `review_mechanic_verification`) | Preserved as-is; lacks pre-console onboarding step and admin web review consumer. |
| **Mechanic** | Workshop Profile, Specializations & Duty Toggle | **Implemented (M2)** | `workshop_profile_editor_sheet.dart`, `mechanic_home_screen.dart` | `mechanics_update_own` RLS omits `profiles.is_active = TRUE`. |
| **Mechanic** | GPS Permissions & 10s Live Location Sync | **Implemented (M2)** | `mechanic_home_screen.dart`, `update_mechanic_location` / `sync_mechanic_location` | Preserved; must remain intact inside Mechanic shell. |
| **Mechanic** | Incoming Offers, Job Lifecycle, Quotes & Earnings | **Implemented (M1/M2)** | `mechanic_home_screen.dart` (1,577 lines), `mechanic_quote_sheet.dart`, `mechanic_earnings_history_sheet.dart` | Monolithic single screen with AppBar back button pushing `EmergencyHomeScreen` (`L711-722`); needs proper multi-tab Mechanic shell & Mechanic profile/settings tab. |
| **Admin** | Admin Database Primitives | **Partial (DB Only)** | `M09` (`is_admin()`, `admin_audit_logs`, `set_user_role`, `admin_override_service_request`), `M12` (`review_mechanic_verification`, Storage policy) | `is_admin()` has JWT short-circuit & no `is_active`/`aal2`; `admin_get_*` dropped; `standard_rate_cards` missing write GRANT; no `disputes` table. |
| **Admin** | Independent React + TS Admin Website | **Missing** | *None on disk* | Must be built from scratch in `admin-web/` (or separate repo) in Phases 5–7. |

---

## 5. Completed Milestone Preservation Checklist

All Milestone 1 and Milestone 2 functionality is verified on disk and **must remain working with zero regressions**:

| Milestone | Completed Capability | Exact Files / DB Objects to Preserve | Preservation Strategy During Re-Architecture |
|---|---|---|---|
| **M1** | Sanitized active dispatch polling without exposing mechanic PII | `supabase/migrations/20261204000011_add_dispatch_status_and_workshop_directory_rpcs.sql` (`get_active_dispatch_status`), `supabase_service.dart`, `dispatch_screen.dart` | Keep RPC signature and return JSON unchanged; only add `profiles.is_active = TRUE` enforcement in Phase 2 additive migration. |
| **M1** | Nearby verified workshop discovery (motorist/admin only) | `20261204000011` + `20261204000012` (`list_nearby_verified_workshops`), `search_bottom_sheet.dart` | Keep RPC intact; isolate `SearchBottomSheet` strictly inside Motorist experience. |
| **M1** | Dispatch timeout cancellation, retry countdown fix, location preservation on resume, motorist cancel while assigned | `dispatch_screen.dart`, `emergency_home_screen.dart`, `test/unit/recovery_milestone1_verification_test.dart` | Keep `DispatchScreen` state machine & arguments intact when wiring Motorist `GoRouter` route parameters. |
| **M2** | Private `mechanic-verifications` Storage bucket + unique path `upsert: false` + 1-hour signed previews | `20261204000012` (`storage.buckets`, `storage.objects` policies), `mechanic_verification_card.dart`, `supabase_service.dart` | Preserve exact Storage bucket/path convention `<uid>/...`; upgrade admin read path with `is_admin()` DB check + audited `admin-kyc-signed-url` Edge Function for Admin Web. |
| **M2** | 5-arg `submit_mechanic_verification` + hardened `review_mechanic_verification` + resubmission revocation & ID-change document requirement | `20261204000012`, `mechanic_verification_card.dart`, `test/unit/mechanic_workflow_test.dart` | Keep 5-arg submission contract intact; in Phase 2 upgrade `review_mechanic_verification` caller check to `is_admin_mfa()` (Admin Web uses `aal2`). |
| **M2** | `SECURITY INVOKER` triggers with `current_user = 'postgres'` (no spoofable GUC) | `20261204000012:10-85` (`protect_mechanic_privileged_fields`, `protect_profile_privileged_fields`) | Preserve both functions verbatim and attach missing `trg_protect_profile_privileged_fields` trigger to `public.profiles`. |
| **M2** | Workshop profile editor, specializations, explicit GPS permission states & 10s sync, earnings & service history | `workshop_profile_editor_sheet.dart`, `mechanic_earnings_history_sheet.dart`, `mechanic_home_screen.dart`, `mechanic_quote_sheet.dart` | Move cleanly into dedicated Mechanic navigation tabs (`Console`, `Earnings`, `Workshop & KYC`) without rewriting working RPC/data logic. |
| **M2** | Remote QA & Seeded Data Preservation | Seeded mechanics & QA records (`769c4ff6-...`, `99999999-...`, `f1111111-...`) | Never alter or delete without separate explicit user authorization. |

---

## 6. Proposed Repository Structure

### 6.1 Monorepo vs Separate Repository Evaluation
**[Recommendation]: Single Structured Monorepo (`C:\Users\aahad\ROADIX-Mobile`)** keeping the existing Flutter mobile app at root (or `mobile/` — **recommend keeping Flutter at repo root** to minimize diff churn, preserve Android/iOS build scripts, and avoid breaking 30 existing test files and CI paths), alongside an isolated top-level **`admin-web/`** directory for the React + TypeScript + Vite Admin Website and the existing **`supabase/`** backend directory.

**Why keeping Flutter at root + `admin-web/` in one monorepo beats two alternatives:**
1. *Why NOT split Motorist and Mechanic into two Flutter apps:* Explicitly rejected by updated product direction (one mobile binary), avoids deep-link/OAuth collisions (`io.supabase.roadix://`), and avoids duplicating native Android/iOS configuration.
2. *Why NOT move Flutter into `apps/mobile/` right now:* Moving `android/`, `ios/`, `lib/`, `test/`, and `pubspec.yaml` creates massive git rename churn with zero functional benefit. Keeping Flutter at root preserves every existing command (`flutter analyze`, `flutter test`, `flutter build apk`) while `admin-web/` remains 100% independent (`package.json`, `vite.config.ts`, `tsconfig.json`, own `.env`, own URL/CI/deployment, zero shared build tooling with Flutter).
3. *Optional Separate Repo for `admin-web/`:* Because `admin-web/` shares zero runtime code with Flutter (communicating only over Supabase Auth/RPC/Edge contracts), it can either live at `C:\Users\aahad\ROADIX-Mobile\admin-web\` (recommended so SQL migrations and Admin RPC clients stay in sync in one PR) or in a sibling Git repository (e.g., `C:\Users\aahad\ROADIX-Admin`) if the user prefers separate repository access controls.

### 6.2 Proposed Directory Structure
```text
ROADIX-Mobile/
├── lib/                                  # ONE Flutter Mobile Application (Motorist + Mechanic)
│   ├── main.dart                         # Supabase.initialize + ProviderScope(RoadixApp)
│   └── src/
│       ├── app/
│       │   ├── app.dart                  # RoadixApp (GoRouter + role-aware base/shell themes)
│       │   ├── config/app_config.dart    # Env config (single binary schemes preserved)
│       │   ├── router/
│       │   │   ├── app_router.dart       # Top-level GoRouter combining auth + motorist + mechanic route groups
│       │   │   ├── app_routes.dart       # Explicit AuthRoutes, MotoristRoutes, MechanicRoutes constants
│       │   │   └── route_guards.dart     # Fail-closed guard (role + is_active + guest + block admin)
│       │   └── theme/
│       │       ├── app_colors.dart       # Shared brand tokens
│       │       ├── app_theme.dart        # Base shared theme
│       │       ├── motorist_theme.dart   # Emergency-first Showroom Porcelain & Caliper Crimson theme
│       │       └── mechanic_theme.dart   # Pro Console Slate/Porcelain & Workshop Accent theme
│       ├── core/                         # Shared non-UI mobile infrastructure (ZERO feature imports!)
│       │   ├── errors/error_formatter.dart
│       │   ├── models/{auth_account_context.dart, geo_point.dart}
│       │   ├── network/{supabase_providers.dart, auth_repository.dart, supabase_service.dart*}
│       │   ├── services/{cloudinary_service.dart, geocoding_service.dart, notifications_service.dart}
│       │   └── utils/{geometry_utils.dart, phone_utils.dart}
│       ├── shared/widgets/               # Shared UI primitives (BrandLogo, RoadixAvatar, RoadixMapView, RoadixPressable)
│       └── features/
│           ├── auth/                     # Shared entry + split registration/login + blocked/wrong-role screen
│           │   └── presentation/screens/
│           │       ├── splash_screen.dart
│           │       ├── welcome_role_screen.dart      # "I'm a Motorist" | "I'm a Mechanic" | Sign In | Emergency SOS
│           │       ├── login_screen.dart             # Existing account login (email + Google OAuth)
│           │       ├── motorist_register_screen.dart # Dedicated Motorist registration
│           │       ├── mechanic_register_screen.dart # Dedicated Mechanic registration
│           │       └── access_restricted_screen.dart # Blocked/suspended/admin-on-mobile/unknown-role screen
│           ├── motorist/                 # Strictly Motorist-only shell & modules
│           │   ├── motorist_shell.dart   # Independent StatefulShellRoute (Home · Activity · Profile)
│           │   ├── onboarding/motorist_profile_setup_screen.dart
│           │   ├── home/                 # EmergencyHomeScreen, SosScreen, SearchBottomSheet, NotificationsBottomSheet
│           │   ├── triage/               # TriageController, TriageState, 4 triage screens
│           │   ├── dispatch/             # DispatchScreen, widgets, SslCommerzCheckoutScreen, SslCommerzService
│           │   ├── activity/             # ActivityScreen, InvoicePdfService
│           │   └── profile/              # Clean ProfileScreen (NO Technician Console), 4 editor sheets, VehicleIllustration
│           └── mechanic/                 # Strictly Mechanic-only shell & modules
│               ├── mechanic_shell.dart   # Independent StatefulShellRoute (Console · Earnings · Workshop/KYC · Account)
│               ├── onboarding/mechanic_onboarding_screen.dart
│               ├── console/              # Refactored dispatch offers, duty toggle, GPS sync, active job & navigation
│               ├── quotations/           # MechanicQuoteSheet
│               ├── earnings/             # MechanicEarningsHistorySheet / tab view
│               └── workshop/             # MechanicVerificationCard, WorkshopProfileEditorSheet, MechanicSettingsScreen
├── admin-web/                            # INDEPENDENT React + TypeScript + Vite Admin Website
│   ├── package.json                      # React 18/19, TypeScript, Vite, React Router, @supabase/supabase-js, TanStack Query
│   ├── vite.config.ts
│   ├── tsconfig.json
│   ├── .env.example                      # VITE_SUPABASE_URL & VITE_SUPABASE_ANON_KEY ONLY (NO service_role)
│   ├── README.md                         # Independent setup, env, build & deployment instructions
│   ├── src/
│   │   ├── main.tsx / App.tsx
│   │   ├── lib/supabase.ts               # Browser Supabase client (anon key only)
│   │   ├── auth/                         # AuthProvider, MfaGate (aal2), ProtectedAdminRoute
│   │   ├── services/                     # Typed RPC & Edge Function clients (zero raw mock data)
│   │   ├── layout/                       # Desktop-first AdminShell (Sidebar, Topbar, Session/Audit Banner)
│   │   ├── pages/                        # Login, MfaSetup/Verify, Overview, LiveRadar, KycQueue, Motorists,
│   │   │                                 # Mechanics, Dispatches, Disputes, Financials, RateCards, AuditLogs, Settings
│   │   └── components/                   # DataTable, StatusBadge, KycDocViewerModal, AuditReasonDialog
│   └── tests/                            # Vitest + React Testing Library + Playwright E2E
├── supabase/                             # Shared Backend (Preserved M01–M12 + Additive Phase 2/7 Migrations)
│   ├── migrations/                       # Existing M01–M12 untouched + new additive migrations (M13+)
│   ├── functions/                        # Existing 4 functions + new Admin Edge Functions
│   ├── scripts/                          # Out-of-band server-side Admin provisioning CLI (never bundled in clients)
│   └── tests/                            # Executable SQL RLS & RPC security test suite
├── test/                                 # Existing 30 Flutter test files + new role-isolation & shell tests
└── docs/                                 # Updated architecture, security, DB, API, testing, deployment docs
```
*\*Note on `supabase_service.dart`: Rather than deleting it abruptly and breaking 30 test files, extract `AuthRepository`, `MotoristRepository`, and `MechanicRepository` cleanly (removing the `TriageController` import via an auth-reset callback) and keep thin compatibility adapters only until tests are migrated.*

---

## 7. Flutter Motorist / Mechanic Architecture

### 7.1 Dual Purpose-Built Shells Inside One Binary
- **Explicit Route Namespaces:**
  - **Public / Entry Group (`/splash`, `/welcome`, `/login`, `/register/motorist`, `/register/mechanic`, `/sos`, `/payment-callback`):**
    - `/welcome` prominently presents: **"I'm a Motorist"**, **"I'm a Mechanic"**, **"Sign In to Existing Account"**, and a high-visibility **"Emergency SOS / Breakdown Help (No Account)"** emergency action (preserving SRS frictionless emergency access).
  - **Restricted / Blocked Route (`/restricted`):** Dedicated screen for `role == 'admin'` (instructs admin to use the separate Admin Web URL and offers Sign Out), `is_active == false` (account suspended notice + Sign Out), or `role == null`/unknown (account provisioning error + Retry / Sign Out). **Never falls through to `/motorist/home`.**
  - **Motorist Shell Group (`/motorist/...`):** Wrapped in `Theme(data: MotoristTheme.light, ...)` using a GoRouter `StatefulShellRoute.indexedStack` (3 tabs: Home `/motorist/home`, Activity `/motorist/activity`, Profile `/motorist/profile`) plus Motorist-scoped full-screen routes (`/motorist/onboarding`, `/motorist/triage/location-permission`, `/motorist/triage/location-confirm`, `/motorist/triage/vehicle-select`, `/motorist/triage/fault-details`, `/motorist/dispatch`, `/motorist/checkout`).
  - **Mechanic Shell Group (`/mechanic/...`):** Wrapped in `Theme(data: MechanicTheme.light, ...)` using a GoRouter `StatefulShellRoute.indexedStack` (4 tabs: Console `/mechanic/console`, Earnings `/mechanic/earnings`, Workshop & KYC `/mechanic/workshop`, Account `/mechanic/account`) plus Mechanic-scoped routes (`/mechanic/onboarding`, `/mechanic/active-job`).
- **Eliminating Cross-Role Leaks:**
  - Delete `MechanicHomeScreen` AppBar back button -> `EmergencyHomeScreen` (`mechanic_home_screen.dart:711-722`).
  - Delete `ProfileScreen` "Technician Console" card (`profile_screen.dart:837-913`).
  - Replace the 16 feature-level `Navigator.push(MaterialPageRoute(...))` transitions with declarative `context.go(...)` / `context.push(...)` inside each shell so `GoRouter` guards evaluate every navigation.
- **Migrating Existing Users Seamlessly:**
  - Existing Motorist accounts (`profiles.role = 'motorist'`, `is_active = true`) automatically land in `/motorist/home` after sign-in/splash with zero re-registration.
  - Existing verified & unverified Mechanic accounts (`profiles.role = 'mechanic'`, `is_active = true`) land in `/mechanic/console` (or `/mechanic/onboarding` if `mechanic_profiles` row is missing/incomplete).
  - Existing/future Admin accounts signing into mobile see `/restricted` ("Administrators must sign in via the ROADIX Admin Web Portal") with a Sign Out button.

---

## 8. Independent Admin Website Architecture

- **Technology Stack (`admin-web/`):** React 18/19 + TypeScript (strict mode) + Vite + React Router v6/v7 + `@supabase/supabase-js` + TanStack Query + Tailwind CSS (or clean CSS tokens aligned to ROADIX Slate/Porcelain/Crimson brand palette). Zero Flutter dependency, zero WebView, zero `service_role` key.
- **Desktop-First Responsive Layout:** Collapsible left navigation sidebar (desktop >= 1024px; slide-over drawer on tablet/narrow screens), sticky top status bar (Admin identity, `aal2` MFA verified badge, active Supabase environment indicator, explicit Sign Out), and real loading/empty/error states on every view.
- **Module Readiness Mapping (Existing Backend vs New Phase 2/7 Backend):**

| Admin Website Module | Existing Backend Reusable Today | New Backend Required (Additive Migrations / Edge Functions) |
|---|---|---|
| **Admin Login & TOTP MFA Gate** | Supabase Auth (`signInWithPassword`, `auth.mfa`), `profiles.role = 'admin'` | Hardened `is_admin()` (DB + `is_active`), new `is_admin_mfa()` (`aal2`), `get_my_account_context()`, out-of-band `provision_admin` CLI script. |
| **Operations Overview & Analytics** | Tables `service_requests`, `mechanic_profiles`, `transactions`, `mechanic_verifications` | New `admin_get_dashboard_metrics(p_window_days)` RPC (legacy `admin_get_*` were dropped in `M09:18-21`). |
| **Live Emergency Operations Radar** | `service_requests` Realtime publication (`M08:1148`) + admin SELECT RLS | New `admin_list_live_dispatches()` RPC returning PostGIS lat/lng + active offer TTL; optional `mechanic_profiles` polling/RPC `admin_list_active_mechanics()` for online pins. |
| **Mechanic KYC & Workshop Verification** | `mechanic_verifications` table, private `mechanic-verifications` Storage bucket, `review_mechanic_verification` (`M12`) | New `admin_list_verifications(p_status, ...)` RPC, new `admin-kyc-signed-url` Edge Function (60s signed URL + audit log on view), upgrade `review_mechanic_verification` to `is_admin_mfa()`. |
| **Motorist & Mechanic Management** | `profiles`, `mechanic_profiles`, `set_user_role` (`M09:1417-1449`) | New `admin_list_users(...)`, `admin_set_user_active(p_target, p_active, p_reason)` RPCs, new `admin-revoke-session` Edge Function (Auth Admin `signOut` + audit log), harden `set_user_role` (`is_admin_mfa()` + last-admin guard + duty reset). |
| **Emergency Request & Manual Dispatch Intervention** | `service_requests`, `dispatch_offers`, `admin_override_service_request` (`M09`) | New `admin_list_dispatches(...)` RPC, harden `admin_override_service_request` (`is_admin_mfa()` + status check on `force_complete`), optional `admin_manual_assign_mechanic(p_request_id, p_mechanic_id, p_reason)` RPC. |
| **Complaints & Dispute Resolution** | *No `disputes` / `complaints` table exists in `M01`–`M12`* (`M09:416` only references legacy `rescue_tickets`) | New additive `public.disputes` table (linked to `service_requests`, `profiles`, status lifecycle, resolution notes) + RLS + Motorist/Mechanic submit RPC + Admin resolve RPC with audit logging. |
| **Financial & Transaction Oversight** | `transactions`, `quotations`, `standard_rate_cards` | New `admin_list_transactions(...)` + `admin_get_financial_summary(...)` RPCs; new `admin_upsert_rate_card(...)` RPC (fixes missing write `GRANT` at `M09:626`). |
| **Reports, Platform Config & Audit Logs** | `admin_audit_logs` table + `audit_logs_select_admin` RLS (`M09:628-631`) | New `admin_list_audit_logs(...)` paginated/filterable RPC + CSV export in client + optional `platform_settings` table (dispatch radius, offer TTL, commission %) if dynamic config is approved. |

---

## 9. Authentication and Authorization Design

### 9.1 Single Authoritative Identity & Account-Status Model
To avoid competing role/auth sources, **`public.profiles` (`role`, `is_active`) synchronized with `auth.users.raw_app_meta_data`** is the single server-side source of truth, exposed to clients through one read-only RPC: `public.get_my_account_context()`.

```mermaid
flowchart TD
    Start([User Opens Mobile App]) --> CheckSession{Active Supabase\nSession?}
    CheckSession -->|No| Welcome["Welcome Screen\n• I'm a Motorist\n• I'm a Mechanic\n• Sign In\n• Emergency SOS (No Account)"]
    Welcome -->|Emergency SOS 999| DirectSOS["SOS Dialer Screen (999)\nNo Auth Required"]
    Welcome -->|Guest Breakdown Help| AnonSignIn["signInAnonymously()\nprofiles.role='motorist'\nis_anonymous=true"]
    Welcome -->|I'm a Motorist / Mechanic / Sign In| AuthFlow["Email+Password or Google OAuth"]

    CheckSession -->|Yes| FetchCtx["Call RPC get_my_account_context()\nReturns: role, is_active, is_anonymous, has_mechanic_profile"]
    AnonSignIn --> FetchCtx
    AuthFlow --> FetchCtx

    FetchCtx --> ActiveCheck{"is_active === true?"}
    ActiveCheck -->|No| Blocked["/restricted\nAccount Suspended\n(Sign Out Only)"]
    ActiveCheck -->|Yes| RoleSwitch{"Server role?"}

    RoleSwitch -->|"'admin' or null/unknown"| BlockedAdmin["/restricted\nUse ROADIX Admin Web Portal\nor Contact Support"]
    RoleSwitch -->|"'motorist'"| GuestCheck{"is_anonymous?"}
    GuestCheck -->|Yes| GuestRoutes["Motorist Emergency Triage & Dispatch ONLY\n(/motorist/triage/*, /motorist/dispatch, /sos)\nBlocked from /motorist/profile & /activity"]
    GuestCheck -->|No| MotoristShell["Motorist Shell (/motorist/home)\n(or /motorist/onboarding if profile incomplete)"]
    RoleSwitch -->|"'mechanic'"| MechAnon{"is_anonymous?"}
    MechAnon -->|Yes| BlockedAdmin
    MechAnon -->|No| MechShell["Mechanic Shell (/mechanic/console)\n(or /mechanic/onboarding if workshop setup incomplete)"]
```

### 9.2 Admin Web Authentication, Mandatory MFA (`aal2`), & Session Revocation
```mermaid
sequenceDiagram
    actor Admin as Platform Administrator
    participant SPA as Admin Website (React + Vite)
    participant Auth as Supabase Auth (GoTrue)
    participant Edge as Admin Edge Functions
    participant DB as PostgreSQL (RLS + RPCs)

    Admin->>SPA: Email + Password on /login (No Signup Route)
    SPA->>Auth: signInWithPassword()
    Auth-->>SPA: Session JWT (aal1)
    SPA->>DB: RPC get_my_account_context()
    alt role != 'admin' OR is_active != true
        SPA->>Auth: signOut()
        SPA-->>Admin: Generic "Unauthorized" error
    else role == 'admin' AND is_active == true
        SPA->>Auth: mfa.getAuthenticatorAssuranceLevel()
        alt nextLevel == aal2 & currentLevel != aal2
            Admin->>SPA: Enter TOTP 6-digit code (or enroll first time)
            SPA->>Auth: mfa.challengeAndVerify()
            Auth-->>SPA: Upgraded Session JWT (aal2)
        end
        SPA->>DB: Admin Read/Write RPC (enforces public.is_admin_mfa())
        DB->>DB: Verify auth.uid() active admin in profiles + auth.users + jwt.aal='aal2'
        DB->>DB: Write immutable row to public.admin_audit_logs
        DB-->>SPA: Authorized Data / Result
        Admin->>SPA: Inspect KYC Doc / Suspend User
        SPA->>Edge: POST /admin-kyc-signed-url or /admin-revoke-session (Bearer aal2 JWT)
        Edge->>DB: Verify is_admin_mfa() + write admin_audit_logs
        Edge->>Auth: Issue 60s signed URL or Auth Admin signOut(targetUserId)
        Edge-->>SPA: Short-lived URL / Revocation confirmation
    end
```

### 9.3 Critical Security Controls to Enforce in Backend Hardening
1. **Fix `public.is_admin()`:** Remove the JWT short-circuit (`M09:113-116`). Require `auth.uid() IS NOT NULL`, `profiles.role = 'admin'`, `profiles.is_active = TRUE`, AND `auth.users.raw_app_meta_data` confirmation.
2. **Add `public.is_admin_mfa()`:** Returns `public.is_admin() AND COALESCE(auth.jwt() ->> 'aal', '') = 'aal2'`. Gate every Admin RPC, Admin Edge Function, KYC review, role change, rate-card edit, and dispatch override on `is_admin_mfa()`.
3. **Prevent Role Escalation:**
   - Attach missing `trg_protect_profile_privileged_fields` trigger on `public.profiles` (`BEFORE UPDATE`).
   - Retain `handle_new_user()` clamping public signup strictly to `'motorist'` or `'mechanic'` (never `'admin'`).
   - Restrict `set_user_role()` so it requires `is_admin_mfa()`, prohibits demoting the last active admin, rejects anonymous targets, resets `mechanic_profiles.is_on_duty = FALSE` when leaving `'mechanic'`, and forbids granting `'admin'` casually unless explicitly authorized (or restrict admin creation exclusively to out-of-band server provisioning CLI).
4. **Enforce Account Suspension (`is_active = TRUE`):** Add `is_active = TRUE` checks across `profiles_update_own_or_admin`, `mechanics_update_own`, all dispatch/quotation/settlement/review RPCs, `cloudinary-sign`, and `sslcommerz-init`. Pair `admin_set_user_active(false)` with `admin-revoke-session` (using Auth Admin API via `service_role` inside the Edge Function) so suspended users lose active sessions immediately.
5. **Realtime & Storage Security:**
   - Supabase Realtime Postgres Changes (`service_requests`, `dispatch_offers`, `quotations`) enforces table SELECT RLS automatically; hardening `is_admin()` and adding `is_active = TRUE` checks secures Realtime subscriptions against suspended/demoted accounts.
   - `mechanic-verifications` remains strictly private (`public = false`); remove deprecated `'roadix/verifications'` from `cloudinary-sign/index.ts:50` and scope Cloudinary uploads to `<uid>/` for active accounts.

---

## 10. Shared Backend Integration Design

| Layer | Mobile App (Motorist + Mechanic) | Independent Admin Website | Shared Backend Contract |
|---|---|---|---|
| **Credentials** | `SUPABASE_URL` + `SUPABASE_ANON_KEY` via `--dart-define-from-file=.env` | `VITE_SUPABASE_URL` + `VITE_SUPABASE_ANON_KEY` via host env vars | **Zero `service_role` keys in any frontend bundle.** |
| **Auth Flows** | Email/Password, Google OAuth (`io.supabase.roadix://login-callback`), Guest Anonymous (Motorist emergency only) | Email/Password + Mandatory TOTP MFA (`aal2`) only; zero public signup | Single `auth.users` + `public.profiles` (`get_my_account_context()`). |
| **Data Access** | PostgREST (RLS-scoped) + existing Motorist/Mechanic RPCs (`create_service_request`, `dispatch_next_candidate`, `get_active_dispatch_status`, `list_nearby_verified_workshops`, `accept_dispatch_offer`, `submit_quotation`, `respond_to_quotation`, `confirm_cash_settlement`, `submit_mechanic_verification`, etc.) | Typed Admin RPCs (`is_admin_mfa()`-gated) for paginated lists, metrics, KYC review, user suspension, dispatch override, disputes, rate cards, and audit logs | Additive migrations (`M13+`) never break existing M1/M2 RPC signatures. |
| **Storage** | Private `mechanic-verifications` (Mechanic owner upload + 1h preview), Cloudinary via `cloudinary-sign` (avatars/faults) | Private `mechanic-verifications` viewed only via audited 60s signed URL from `admin-kyc-signed-url` Edge Function | No permanent public URLs for sensitive KYC docs. |
| **Realtime** | `streamServiceRequest`, `streamIncomingOffers`, `streamQuotations` | `service_requests` Realtime subscription for Live Operations Radar + periodic refresh for active mechanic positions | Existing `supabase_realtime` publication preserved (`M08:1148-1156`). |
| **Edge Functions** | `dispatch-orchestrator`, `sslcommerz-init`, `sslcommerz-ipn`, `cloudinary-sign` | `admin-revoke-session`, `admin-kyc-signed-url` | Shared runtime functions hardened with `is_active`; Admin functions enforce `is_admin_mfa()` + write `admin_audit_logs`. |

---

## 11. Documentation Conflicts & Decisions Requiring Confirmation

### 11.1 Verified Documentation & Requirement Conflicts

| # | Conflict Area | SRS / Legacy Docs | Current Code / DB | Updated Product Decision | Recommended Resolution |
|---|---|---|---|---|---|
| **DC-01** | **Admin Panel Hosting** | `ROADIX_MASTER_PLAN.md`, `DECISIONS.md` (ADR-001), `SECURITY_MODEL.md` (& referenced SRS) place Admin inside the Flutter app. | Zero Admin UI exists in Flutter; DB admin primitives exist (`M09`, `M12`). | **Independent React + TypeScript Admin Website**; NO Admin Panel in Flutter. | **Superseded by user decision.** Mark ADR-001 superseded; block `role='admin'` on mobile (`/restricted`); build independent `admin-web/`. |
| **DC-02** | **Mobile App Topology** | Earlier Phase 0 plan proposed splitting Motorist and Mechanic into 2 separate Flutter apps; `ARCHITECTURE.md` describes 1 mixed-route Flutter app. | Single `roadix_mobile` Flutter project with mixed routes and cross-role buttons (`mechanic_home_screen.dart:718`, `profile_screen.dart:842`). | **ONE Flutter mobile binary** containing two independent, purpose-built Motorist & Mechanic experiences. | Keep ONE Flutter project (`com.roadix.roadix_mobile`), isolate into two distinct `StatefulShellRoute` shells, separate onboarding/themes, and strict fail-closed guards. |
| **DC-03** | **Unauthenticated Emergency SOS vs Role Selection Entry** | `ROADIX_MASTER_PLAN.md:17`, `DECISIONS.md` (ADR-009), `SECURITY_MODEL.md:25-29` (& SRS emergency access) require frictionless SOS / breakdown request without upfront registration. | `LoginScreen` offers "Emergency Guest Dispatch" (`signInAnonymously()`) -> triage; `SosScreen` dials `999`. | Registration must clearly ask **"I'm a Motorist"** vs **"I'm a Mechanic"**. | **Preserve emergency access cleanly:** Place a prominent **"Emergency SOS / Breakdown Help (No Account)"** button directly on `WelcomeRoleScreen` (zero-auth `999` SOS dialer + Motorist-only anonymous Guest Dispatch confined strictly to triage/dispatch routes). Never allow anonymous Mechanics. |
| **DC-04** | **Auth Method (Phone OTP vs Email/Password + Google OAuth)** | `ROADIX_MASTER_PLAN.md`, `DECISIONS.md` (ADR-002/010), `SECURITY_MODEL.md` specify Phone OTP + `auth.linkIdentity()`. | Code uses Email/Password + Google OAuth + Guest Anonymous (`login_screen.dart`); no Phone OTP UI. | Preserve existing working Supabase Auth while adding role-specific registration. | Keep Email/Password + Google OAuth + Guest Anonymous as primary auth; update docs to match reality unless paid SMS OTP is explicitly funded later. |
| **DC-05** | **Database Schema & Edge Function Docs** | `DATABASE_DESIGN.md` cites early `M02`/`M03` column names; `API_AND_BACKEND.md` cites phantom `payment-webhook`/`push-notifier` & service-role `dispatch-orchestrator`; `SECURITY_MODEL.md` overstates `is_admin()`/`is_active`. | Reconciled `M08`–`M12` schema (`user_role` enum, `diagnostic_fee`, `payment_method`, `mechanic-verifications` bucket); actual 4 Edge Functions (`cloudinary-sign`, caller-JWT `dispatch-orchestrator`, `sslcommerz-init/ipn`). | Preserve existing Supabase backend. | Update all docs in final handover phase directly from verified `M08`–`M13+` SQL and `supabase/functions/` code. |
| **DC-06** | **Google OAuth Role Assignment for New Users** | Not specified in legacy docs. | `handle_new_user()` defaults OAuth signups without `user_metadata.role` to `'motorist'`. | Distinct Motorist and Mechanic registration journeys. | Support Google OAuth cleanly on **Motorist** registration/sign-in and on **Existing Account Sign-In**. For **Mechanic** registration, require email/password (or explicit post-OAuth mechanic registration flow only before a motorist profile is committed) so a Motorist OAuth user cannot accidentally switch roles. |
| **DC-07** | **Missing `Roadix SRS.pdf`** | Prompt refers to uploaded `Roadix SRS.pdf` as authoritative functional reference. | **Not present in workspace or conversation attachments** (**Unverified**). | Use `Roadix SRS.pdf` where not superseded. | Request user to place `Roadix SRS.pdf` in `docs/` (or upload it) before Phase 1 if strict clause-by-clause SRS traceability beyond `docs/` is required. |

### 11.2 Decisions Requiring User Confirmation Before Implementation
1. **Repository Placement of `admin-web/`:** Confirm placing the independent React + TypeScript + Vite Admin Website at `C:\Users\aahad\ROADIX-Mobile\admin-web\` (monorepo with completely separate build/deploy, recommended) **vs** a separate sibling Git repository (e.g., `C:\Users\aahad\ROADIX-Admin`).
2. **Unauthenticated Emergency Entry UX:** Confirm keeping the single-tap **"Emergency SOS / Breakdown Help (No Account)"** CTA on the Welcome screen (allowing direct `999` SOS and Motorist-only Guest Dispatch via `signInAnonymously()` strictly isolated to triage/dispatch routes).
3. **Google OAuth on Mechanic Registration:** Confirm whether Mechanic registration should use **Email + Password only** (simplest & safest against accidental role conflict; Google OAuth stays available for Motorist registration and Existing Account Sign-In) or also support Google OAuth mechanic signup.
4. **Admin Provisioning & Hosting Origin:** Confirm (a) planned staging/production URL(s) for the Admin Website (needed for Supabase Auth CORS/redirect allowlists), (b) out-of-band CLI provisioning script (`service_role` run locally by operator) for initial Admin creation, and (c) mandatory TOTP MFA (`aal2`) from day one.
5. **Disputes & Dynamic Platform Config Scope:** Confirm whether the **Complaints & Dispute Resolution** (`public.disputes` table) and **Dynamic Platform Config** (`platform_settings` table) should be included in the initial Admin Website implementation phase or deferred until after KYC, Live Radar, Users, Dispatches, Financials, and Audit Logs ship.
6. **Upload/Path for `Roadix SRS.pdf`:** Confirm whether you will attach or add `Roadix SRS.pdf` to `docs/` for clause-by-clause verification, or proceed using this roadmap + existing `docs/` as the working specification.

---

## 12. Phased Implementation Roadmap

> **Dependency-Driven Ordering Note:** Repository evidence (`is_admin()` JWT bypass, missing `is_active` enforcement, unattached `profiles` trigger, missing `get_my_account_context()` RPC, and missing `standard_rate_cards` write grant) proves that **Backend Security & Identity Hardening (Phase 2)** MUST run **before** Flutter fail-closed guard refactoring (Phase 3) and Admin Website authentication (Phase 6), so both clients build against authoritative server contracts from day one.

### Phase 1 — Architecture & Workspace Preparation
- **Objective:** Prepare the monorepo structure, establish clean module boundaries inside `lib/src/`, decouple `SupabaseService` from `TriageController`, and scaffold the empty independent `admin-web/` React + TypeScript + Vite project without changing user-facing behavior.
- **Scope:** Extract `AuthAccountContext` model and `AuthRepository` (replacing direct `TriageController.clearCachedDraft()` import in `supabase_service.dart:11,106` with a sign-out hook); organize Motorist vs Mechanic folder boundaries cleanly; scaffold `admin-web/` (`package.json`, `vite.config.ts`, `tsconfig.json`, `.env.example`, lint/test tooling) with zero fake screens.
- **Exact Deliverables:** Decoupled core auth boundary, `MotoristTheme` & `MechanicTheme` definitions, empty compiling `admin-web/` Vite TypeScript scaffold, zero-regression Flutter build.
- **Existing Files/Modules Affected:** `lib/src/core/network/{supabase_service.dart, supabase_providers.dart}`, `lib/src/app/theme/`, new `admin-web/` directory.
- **Dependencies:** User sign-off on Phase 0.5 report & Part 11.2 decisions.
- **Risks:** Import churn across 30 Flutter test files if `SupabaseService` methods are renamed prematurely.
- **Security Considerations:** Ensure `admin-web/.env.example` contains only `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`; verify `.gitignore` excludes `admin-web/.env` and `admin-web/node_modules/`.
- **Required Tests:** `flutter analyze`, `$env:NO_PROXY='127.0.0.1,localhost'; flutter test` (all 456 tests green), `admin-web` `npm run typecheck && npm run build`.
- **Acceptance Criteria:** Zero Flutter regressions (456/456 pass), `admin-web/` builds cleanly, zero `core -> feature` imports remain.
- **Rollback Considerations:** Purely additive/structural git revert; zero DB or remote state touched.

### Phase 2 — Shared Backend Identity, Authorization & Admin API Hardening
- **Objective:** Close all verified PostgreSQL/RLS/Edge Function security gaps and provide additive server-side RPCs required by both the dual-experience Flutter app and the independent Admin Website.
- **Scope:**
  - Draft **additive Migration 13** (reviewed in full & approved before any remote `apply_migration`):
    1. Attach `trg_protect_profile_privileged_fields` (`BEFORE UPDATE ON public.profiles`).
    2. Rewrite `public.is_admin()` to check live `profiles.role = 'admin' AND profiles.is_active = TRUE` AND `auth.users.raw_app_meta_data` (remove JWT short-circuit).
    3. Add `public.is_admin_mfa()` (`public.is_admin() AND COALESCE(auth.jwt() ->> 'aal', '') = 'aal2'`).
    4. Add `public.get_my_account_context()` returning `{ user_id, role, is_active, is_nid_verified, is_anonymous, has_mechanic_profile, mechanic_verified }`.
    5. Enforce `profiles.is_active = TRUE` in `profiles_update_own_or_admin`, `mechanics_update_own`, and transactional RPCs (`create_service_request`, `dispatch_next_candidate`, `expand_dispatch_radius`, `accept_dispatch_offer`, `decline_dispatch_offer`, `submit_quotation`, `respond_to_quotation`, `confirm_cash_settlement`, `submit_review`, `get_active_dispatch_status`).
    6. Harden `set_user_role` (`is_admin_mfa()`, last-admin guard, duty reset, reject anon), `review_mechanic_verification` (`is_admin_mfa()`), and `admin_override_service_request` (`is_admin_mfa()`, status validation on `force_complete`).
    7. Add `is_admin_mfa()`-gated Admin RPCs: `admin_get_dashboard_metrics`, `admin_list_verifications`, `admin_list_users`, `admin_set_user_active`, `admin_list_dispatches`, `admin_list_active_mechanics`, `admin_list_transactions`, `admin_upsert_rate_card`, `admin_list_audit_logs`, plus additive `public.disputes` table/RPCs (if confirmed).
  - Harden `cloudinary-sign` (require `is_active`, remove `'roadix/verifications'`, scope path prefix to `<uid>`) and `sslcommerz-init` (require active motorist).
  - Create Admin Edge Functions: `admin-revoke-session` and `admin-kyc-signed-url` (both verifying `is_admin_mfa()` and inserting `admin_audit_logs`).
  - Create out-of-band Admin provisioning script (`supabase/scripts/provision_admin.mjs`, operator-only).
- **Exact Deliverables:** Audited Migration 13 SQL, executable SQL RLS/RPC test script, hardened/new Edge Functions, out-of-band admin provisioning script.
- **Existing Files/Modules Affected:** `supabase/migrations/202612...sql`, `supabase/functions/{cloudinary-sign,sslcommerz-init,admin-revoke-session,admin-kyc-signed-url}/`, `supabase/scripts/`, `test/unit/database_migration_test.dart`.
- **Dependencies:** Phase 1 complete + explicit user approval before deploying migration/Edge Functions to `rgzmoqpkugpcqfryrjkj`.
- **Risks:** Blocking anonymous guest motorists if `is_active` check mishandles anonymous profile creation; breaking `M1`/`M2` RPC callers if signatures drift.
- **Security Considerations:** Zero self-granted admin; immediate active-check revocation; mandatory `aal2` on all admin mutations; private `mechanic-verifications` strictly audited.
- **Required Tests:** Rolled-back SQL transaction security tests (role escalation denied, suspended user denied across dispatch/quotes/duty/admin, `aal1` admin denied, demoted admin fails immediately, private KYC denied to motorists/other mechanics, M1/M2 happy paths pass) + `flutter test`.
- **Acceptance Criteria:** 100% SQL security assertions pass; existing M1/M2 mobile workflows continue passing against live schema with zero regression.
- **Rollback Considerations:** Keep Migration 13 strictly additive (`CREATE OR REPLACE` + `ADD COLUMN IF NOT EXISTS` / new tables/RPCs); document exact function-revert SQL before deployment; never drop existing tables or alter QA/seeded records.

### Phase 3 — Flutter Role-Based Restructuring (Dual Experiences Inside One App)
- **Objective:** Refactor `roadix_mobile` into two independent, purpose-built role experiences (**Motorist** & **Mechanic**) behind a dedicated role-selection entry and fail-closed `GoRouter` architecture.
- **Scope:**
  - Build `WelcomeRoleScreen` (`"I'm a Motorist"`, `"I'm a Mechanic"`, `"Sign In"`, `"Emergency SOS / Breakdown Help (No Account)"`), `MotoristRegisterScreen`, `MechanicRegisterScreen`, clean `LoginScreen`, and `AccessRestrictedScreen`.
  - Refactor `app_routes.dart`, `route_guards.dart`, and `app_router.dart` into explicit `MotoristRoutes` (`StatefulShellRoute` + `MotoristTheme`) and `MechanicRoutes` (`StatefulShellRoute` + `MechanicTheme`).
  - Drive guards from `get_my_account_context()`: Motorists -> `/motorist/home`, Mechanics -> `/mechanic/console`, Guests -> Motorist emergency routes only, Admins/Suspended/Unknown -> `/restricted` (zero fallthrough to Motorist).
  - Remove cross-role switches (`mechanic_home_screen.dart:711-722`, `profile_screen.dart:837-913`); replace 16 imperative `MaterialPageRoute` transitions with declarative `GoRouter` calls; clear `TriageController._draftCache` on any auth user change.
- **Exact Deliverables:** Dual-shell `GoRouter` architecture, distinct role registration/onboarding entrypoints, fail-closed guards, zero cross-role navigation.
- **Existing Files/Modules Affected:** `lib/src/app/router/*`, `lib/src/features/auth/*`, `lib/src/features/motorist_home/*`, `lib/src/features/emergency_triage/*`, `lib/src/features/dispatch/*`, `lib/src/features/profile/*`, `lib/src/features/mechanic/*`, `test/e2e/helpers/*`.
- **Dependencies:** Phase 2 (`get_my_account_context()`).
- **Risks:** Breaking existing E2E widget tests that pump screens directly or look for old `LoginScreen` role chips (`signup_role_technician`).
- **Security Considerations:** Client guards mirror server state; admins and suspended accounts cannot access any mobile dashboard; guests cannot access `/motorist/profile`, `/motorist/activity`, or any Mechanic route.
- **Required Tests:** `flutter analyze`, updated full `flutter test` suite + new route-guard unit tests covering every role/status/guest/admin matrix case.
- **Acceptance Criteria:** Zero analyzer warnings, 100% Flutter tests pass, Motorist and Mechanic feel like two independent apps with zero cross-role UI leakage.
- **Rollback Considerations:** Isolated within Flutter feature branch; backend remains backward-compatible.

### Phase 4 — Motorist Experience Verification & Refinement
- **Objective:** Verify and polish the isolated **Motorist Experience** end-to-end inside the new Motorist shell without regressing Milestone 1 capabilities.
- **Scope:** Dedicated `MotoristProfileSetupScreen` (wired cleanly after Motorist registration/first OAuth sign-in), verify SOS 999 countdown + SMS contacts, 4-step triage + GPS recenter + Cloudinary upload, automated dispatch radar + timeout/retry/cancel + nearby verified workshops, live ETA tracking, quotation review/approval, SSLCommerz & Cash settlement, PDF invoices, ratings, and clean Garage/Contacts/Wallets/Settings.
- **Exact Deliverables:** Verified Motorist onboarding & end-to-end flow, Motorist regression test suite, emulator visual verification (if Android device connected).
- **Existing Files/Modules Affected:** `lib/src/features/motorist/**` (or refactored motorist feature dirs), `test/e2e/**`, `test/unit/**`.
- **Dependencies:** Phase 3 complete.
- **Risks:** Subtle GoRouter extra/query param loss during dispatch resumption (`breakdownLat`, `breakdownLng`, `breakdownAddress`) or SSLCommerz deep-link return.
- **Security Considerations:** Verify guest anonymous sessions cannot mutate `vehicles`/`wallets`/`emergency_contacts` or read other motorists' requests.
- **Required Tests:** Full Motorist unit/widget/E2E tests + Android emulator interactive verification (SOS, Guest, Registered Motorist triage -> dispatch -> quote -> settlement -> invoice).
- **Acceptance Criteria:** All M1 dispatch protections and Motorist flows pass automated tests and emulator verification with zero regressions.
- **Rollback Considerations:** Scoped to Motorist shell commits only.

### Phase 5 — Mechanic Experience Verification & Refinement
- **Objective:** Verify and refine the isolated **Mechanic Experience** into a cohesive multi-tab professional console preserving 100% of Milestone 2 functionality.
- **Scope:** Dedicated `MechanicOnboardingScreen` (workshop info + guided KYC start), decompose monolithic 1,577-line `MechanicHomeScreen` cleanly across Mechanic shell tabs (`Dispatch Console`, `Active Job & Navigation`, `Earnings & History`, `Workshop, KYC & Settings`), preserve private `mechanic-verifications` uploads + 1h signed previews + resubmission revocation warning + ID-change guard + 10s GPS sync + 45s offer countdown + itemized `MechanicQuoteSheet` + cash settlement.
- **Exact Deliverables:** Multi-tab Mechanic shell, `MechanicOnboardingScreen`, preserved M2 KYC/GPS/earnings workflows, emulator visual verification.
- **Existing Files/Modules Affected:** `lib/src/features/mechanic/**`, `test/unit/mechanic_workflow_test.dart`, `test/unit/recovery_milestone1_verification_test.dart`.
- **Dependencies:** Phase 3 complete.
- **Risks:** Breaking 10s GPS timer lifecycle or 45s offer countdown state when moving across tabs (mitigate by hosting active-job/GPS controller in a Mechanic shell-scoped Riverpod provider).
- **Security Considerations:** Unverified mechanics remain strictly blocked from on-duty toggle both in UI and DB (`mechanics_update_own`); KYC docs remain private.
- **Required Tests:** Mechanic unit/widget tests + Android emulator interactive verification (KYC upload/preview/resubmit, workshop edit, GPS permission states, offer accept/decline, status progression, quote, earnings).
- **Acceptance Criteria:** Zero M2 regressions; Mechanic UI contains zero Motorist navigation or emergency-client controls.
- **Rollback Considerations:** Scoped to Mechanic shell commits; M12 DB/Storage contracts untouched.

### Phase 6 — Independent Admin Website Foundation & Authentication/MFA
- **Objective:** Build the secure foundation of `admin-web/` (React + TypeScript + Vite) with admin-only login, mandatory TOTP MFA (`aal2`), strict route protection, session lifecycle, and desktop-first responsive shell connected to real Supabase Auth & `get_my_account_context()`.
- **Scope:** Configure browser `supabase-js` client (anon key only), `/login` (zero signup link), `/mfa-enroll` & `/mfa-verify` (`aal2` enforcement), `ProtectedAdminRoute` (checks `session` + `aal2` + `role === 'admin' && is_active === true`, auto-signs out non-admins), responsive sidebar/topbar shell, global error/loading/empty components, explicit logout & session expiry handling.
- **Exact Deliverables:** Functioning, buildable `admin-web/` authenticated shell with MFA enforcement and zero mock/fake data.
- **Existing Files/Modules Affected:** `admin-web/src/**`, `admin-web/tests/**`.
- **Dependencies:** Phase 2 (`is_admin()`, `is_admin_mfa()`, `get_my_account_context()`, out-of-band admin provisioning) + Supabase Auth redirect/CORS origin configured.
- **Risks:** Hydrating `aal1` session momentarily before `aal2` check completes (mitigate with synchronous auth-loading gate before rendering protected outlet).
- **Security Considerations:** Automated build check confirming zero `service_role` strings in `admin-web/dist/`; CSP headers; generic error messages on unauthorized login; no public signup route.
- **Required Tests:** `tsc --noEmit`, ESLint, Vitest + React Testing Library (non-admin rejected, `aal1` redirected to MFA, direct URL `/kyc` blocked when unauthenticated, `aal2` allowed).
- **Acceptance Criteria:** Clean production build, all auth/MFA/route-protection tests pass against real Supabase auth flows.
- **Rollback Considerations:** Completely isolated inside `admin-web/`; zero impact on mobile app or backend.

### Phase 7 — Administrative Feature Implementation (`admin-web/`)
- **Objective:** Implement real-data administrative operational modules inside `admin-web/` backed strictly by Phase 2 Admin RPCs and Admin Edge Functions.
- **Scope (Delivered in Verified Sub-Stages):**
  - *Stage 7A (Core Operations):* Operations Overview (`admin_get_dashboard_metrics`), Mechanic KYC & Workshop Verification Queue (`admin_list_verifications`, audited 60s signed doc modal via `admin-kyc-signed-url`, Approve/Reject with mandatory reason via `review_mechanic_verification`).
  - *Stage 7B (Users & Live Dispatch):* Motorist & Mechanic Management (`admin_list_users`, `admin_set_user_active` + `admin-revoke-session`, hardened `set_user_role`), Live Emergency Operations Radar & Dispatch Intervention (`service_requests` Realtime + `admin_list_dispatches` + `admin_override_service_request` with mandatory audit reason).
  - *Stage 7C (Financials, Disputes & Governance):* Financial & Transaction Oversight (`admin_list_transactions`), Standard Rate Cards (`admin_upsert_rate_card`), Complaints & Dispute Resolution (`public.disputes`, if approved), Immutable Audit Logs (`admin_list_audit_logs` + filter/CSV export), and Admin Access visibility.
- **Exact Deliverables:** Complete operational Admin Website consuming real backend data with audit confirmation dialogs on every privileged mutation.
- **Existing Files/Modules Affected:** `admin-web/src/{pages,services,components}/**`, `admin-web/tests/**`.
- **Dependencies:** Phase 6 complete.
- **Risks:** Signed KYC image URL expiration during long review (handle gracefully with 1-click re-fetch via `admin-kyc-signed-url`, logging access cleanly).
- **Security Considerations:** Every destructive/privileged action requires typed confirmation reason persisted to `admin_audit_logs`; zero browser-side trust checks.
- **Required Tests:** Vitest component/service tests + Playwright E2E tests covering KYC approval/rejection, private doc preview, user suspension + session revocation, dispatch override, rate-card update, and audit log verification.
- **Acceptance Criteria:** Every module renders live DB data (with empty/loading/error states), passes TypeScript/lint/unit/Playwright checks, and logs every admin action in `admin_audit_logs`.
- **Rollback Considerations:** Isolated to `admin-web/`; independent web rollback without redeploying mobile binary.

### Phase 8 — Cross-Platform Integration & End-to-End Testing
- **Objective:** Execute full cross-system verification spanning Mobile Motorist, Mobile Mechanic, Independent Admin Website, Edge Functions, Realtime, Storage, and PostgreSQL RLS.
- **Scope:** End-to-end multi-actor flows: (1) New Mechanic registers in Flutter -> uploads private KYC -> Admin logs into `admin-web/` with MFA -> inspects 60s signed KYC docs -> approves -> Mechanic goes on duty + syncs GPS; (2) Motorist (registered & Guest) requests rescue -> Mechanic receives 45s offer -> accepts -> progresses job -> submits quote -> Motorist approves & settles -> Admin monitors live radar & verifies transaction/audit log; (3) Admin suspends active user -> `admin-revoke-session` immediately invalidates session -> mobile app redirects to `/restricted` and backend rejects further calls.
- **Exact Deliverables:** Cross-platform E2E test evidence report (Flutter tests, Android emulator screenshots, Playwright Admin E2E report, live rolled-back SQL security test output).
- **Existing Files/Modules Affected:** `test/**`, `admin-web/tests/**`, `supabase/tests/**`.
- **Dependencies:** Phases 4, 5, and 7 complete.
- **Risks:** Realtime/timer race flakiness; remote QA test data pollution (use dedicated test accounts or rolled-back SQL transactions; never alter seeded accounts).
- **Security Considerations:** Penetration checks on role escalation, direct PostgREST tampering, private Storage URL access, `aal1` admin bypass attempts, and anonymous guest boundaries.
- **Required Tests:** Complete Section 14 test matrix executed verbatim.
- **Acceptance Criteria:** Zero critical/high defects; 100% pass rate on all automated and interactive verification suites.
- **Rollback Considerations:** Bug fixes applied minimally under `AGENTS.md` 3-attempt controlled iteration rule.

### Phase 9 — Final Hardening, Documentation & Release Preparation
- **Objective:** Synchronize all repository documentation, perform final security/bundle/CI audits, and prepare independent release pipelines for Mobile (Android/iOS) and Admin Web.
- **Scope:** Rewrite `docs/{ROADIX_MASTER_PLAN,ARCHITECTURE,DECISIONS,SECURITY_MODEL,API_AND_BACKEND,DATABASE_DESIGN,TESTING_STRATEGY,DEPLOYMENT_GUIDE}.md`, root `README.md`, and `admin-web/README.md`; explicitly record supersession of unified-3-role Flutter Admin; bundle scan (`admin-web/dist/` and Flutter release APK) confirming zero leaked secrets; establish independent CI workflows (Flutter mobile CI vs `admin-web` CI vs SQL checks); deliver final Architecture Handover & Release Checklist.
- **Exact Deliverables:** Code-accurate docs, release checklists, final security & build verification report.
- **Existing Files/Modules Affected:** `docs/*.md`, `README.md`, `admin-web/README.md`, CI config (if approved).
- **Dependencies:** Phase 8 sign-off.
- **Risks:** Documentation drift or accidental inclusion of debug credentials in release configs.
- **Security Considerations:** Verify `SSLCOMMERZ_IS_SANDBOX` release flag awareness, Supabase Auth redirect allowlists, CSP/HTTPS headers for `admin-web`, and zero secrets in git history.
- **Required Tests:** Final `flutter analyze`, `flutter test`, `flutter build apk --release` (or debug), `admin-web` `npm run build && npm test`, link/path verification across `docs/*.md`.
- **Acceptance Criteria:** Zero contradictions between docs and code; all builds and tests green; user signs off for release.
- **Rollback Considerations:** Docs/release-config only; prior verified tags remain deployable.

---

## 13. Risks and Mitigation Strategies

| Risk ID | Area | Failure / Exploit Scenario | Severity | Mitigation Strategy |
|---|---|---|---|---|
| **RK-01** | `public.is_admin()` (`M09:113-116`) | Demoted or suspended admin keeps full admin privileges until JWT expires (up to 1h). | **Critical** | Fix in Phase 2 before any Admin Web work: remove JWT short-circuit, require live DB `profiles.role='admin' AND is_active=TRUE`, enforce `is_admin_mfa()` (`aal2`) on mutations. |
| **RK-02** | Missing `is_active` enforcement | Suspended motorist/mechanic keeps creating requests, accepting offers, toggling duty, or initiating SSLCommerz payments. | **Critical** | Enforce `profiles.is_active = TRUE` across all transactional RPCs, update RLS policies, `cloudinary-sign`, and `sslcommerz-init` in Phase 2 + immediate `admin-revoke-session`. |
| **RK-03** | Unattached `profiles` trigger locally | Clean-room DB lacks `trg_protect_profile_privileged_fields` row trigger on `public.profiles`. | **High** | Attach trigger idempotently (`DROP TRIGGER IF EXISTS ...; CREATE TRIGGER ...`) in Phase 2 Migration 13. |
| **RK-04** | Cross-role Flutter leaks & `MaterialPageRoute` bypasses | Mechanics enter Motorist UI; Admins/unknown roles fall through into Motorist Home (`route_guards.dart:20-29`). | **Critical** | Dual `StatefulShellRoute` shells + fail-closed `computeAuthRedirect` -> `/restricted` + replace 16 imperative feature `MaterialPageRoute` pushes in Phase 3. |
| **RK-05** | Anonymous guest scope creep | Anonymous emergency user navigates to `/motorist/profile`, `/activity`, or mechanic routes. | **High** | Restrict `is_anonymous == true` strictly to `/sos` and Motorist triage/dispatch routes both in `GoRouter` guard and backend table checks. |
| **RK-06** | Clean-room SQL drift (`M01–M05` vs `M08–M12`) | Fresh local Postgres container fails replaying early migrations prior to `M08`. | **High** | Never edit deployed `M01–M12`; verify replay against `ROADIX_Local_PostgreSQL_Auth_Compatibility.sql` in Phase 2 and keep all new migrations strictly additive/idempotent. |
| **RK-07** | `standard_rate_cards` missing write GRANT (`M09:626`) | Admin Website cannot edit rate cards via PostgREST despite `rate_cards_admin_write` RLS policy. | **Medium** | Expose `admin_upsert_rate_card` (`SECURITY DEFINER`, `is_admin_mfa()`, audit-logged) in Phase 2 instead of opening broad table grants. |
| **RK-08** | Missing `disputes` table | Admin "Complaints & dispute resolution" module has no backend storage schema. | **Medium** | Add dedicated `public.disputes` table + RLS + RPCs in Phase 2 (subject to user scope approval). |
| **RK-09** | Refactoring 1,577-line `MechanicHomeScreen` | Breaking 10s GPS sync timer, 45s offer countdown, or private KYC resubmission state across shell tabs. | **High** | Hoist live dispatch/GPS state into a Mechanic shell-scoped Riverpod controller and gate Phase 5 on existing + expanded M2 unit & emulator tests. |
| **RK-10** | Absent `Roadix SRS.pdf` | Unverified SRS edge requirements could diverge from implemented flows. | **Medium** | Flagged explicitly in Section 11; reconcile once user attaches/places `Roadix SRS.pdf`. |

---

## 14. Testing and Acceptance Strategy

| Test Layer | Tooling & Execution Command | Scope & Required Assertions |
|---|---|---|
| **Flutter Static Analysis** | `flutter analyze` | Zero errors, zero warnings across `lib/` and `test/`. |
| **Flutter Unit & Widget Tests** | `$env:NO_PROXY='127.0.0.1,localhost'; flutter test` | Preserve all 456 existing tests + add tests for: Welcome role selection, Motorist/Mechanic registration separation, fail-closed `route_guards` (admin/suspended/unknown -> `/restricted`, mechanic blocked from `/motorist/*`, motorist blocked from `/mechanic/*`, guest blocked from `/motorist/profile` & `/activity`), `TriageController` cross-session reset, M1 dispatch, M2 KYC/GPS/earnings. |
| **Android Emulator / Device Verification** | `flutter build apk --debug`, `adb install -r`, visual screenshot checks (`AGENTS.md` §8) | Interactive end-to-end verification of Welcome -> Emergency SOS -> Guest Dispatch, Motorist flow, Mechanic flow, and Admin/Suspended account blocking inside the single APK. |
| **PostgreSQL SQL Security & RLS Suite** | Rolled-back SQL transaction tests (`supabase/tests/`) | Verify: `is_admin()` rejects demoted/suspended admins immediately; `is_admin_mfa()` rejects `aal1`; `profiles.is_active = FALSE` blocks dispatch/offers/quotes/duty/settlement; `trg_protect_profile_privileged_fields` blocks role/status tampering; private `mechanic-verifications` Storage denies motorists & other mechanics; `set_user_role` blocks last-admin demotion; M1/M2 happy paths pass. |
| **Edge Function Tests** | Deno / HTTP auth tests | Verify `cloudinary-sign` rejects suspended users and `'roadix/verifications'`; `sslcommerz-init` rejects suspended motorists; `admin-revoke-session` and `admin-kyc-signed-url` reject non-admin / `aal1` callers and write `admin_audit_logs`. |
| **Admin Website Unit & Component Tests** | `npm run typecheck`, ESLint, Vitest + React Testing Library (`admin-web/`) | Verify zero `service_role` in bundle, no signup route, non-admin login auto-signout, `aal1` forced to MFA gate, direct URL access protection, loading/empty/error states, audit reason modal validation. |
| **Admin Website E2E Tests** | Playwright (`admin-web/tests/`) | End-to-end Admin MFA login -> KYC queue -> 60s private doc modal -> Approve/Reject -> User suspend + session revocation -> Live Radar -> Dispatch override -> Rate card edit -> Audit log row verification. |

---

## 15. Explicit List of Operations Prohibited Without User Approval

Per ROADIX governance (`AGENTS.md` §6) and strict security boundaries, **none of the following may be executed without explicit, separate user authorization**:

1. **Remote Supabase Mutations:** Running `apply_migration`, `supabase db push`, `supabase db reset`, `supabase migration repair`, `supabase functions deploy`, or executing `INSERT`/`UPDATE`/`DELETE`/`ALTER`/`DROP` on live project `rgzmoqpkugpcqfryrjkj`.
2. **Data & Account Cleanup:** Deleting or modifying seeded mechanic accounts, production records, or untouched Milestone 2 QA data (`769c4ff6-...`, `99999999-...`, `f1111111-...`).
3. **Auth & Security Policy Changes:** Disabling email confirmation, weakening RLS policies, modifying Supabase Auth Redirect URLs / MFA settings / CORS on remote Supabase, or provisioning real Administrator accounts.
4. **Secrets & Credentials:** Printing, logging, committing, or embedding `SUPABASE_SERVICE_ROLE_KEY`, `CLOUDINARY_API_SECRET`, `SSLCOMMERZ_STORE_PASSWD`, or `.env` values in client bundles or chat.
5. **VCS & Releases:** Running `git commit`, `git push`, tagging releases, or deploying mobile binaries or the Admin Website to production/staging hosts.
6. **Implementation Work:** Modifying any Dart, TypeScript, SQL, native manifest, or documentation file before Phase 1 approval is granted.

---

## 16. Recommended Immediate Next Implementation Phase

**Recommended Next Phase: `Phase 1 — Architecture & Workspace Preparation`** (followed immediately by **`Phase 2 — Shared Backend Identity, Authorization & Admin API Hardening`** before touching Flutter routing or Admin Web auth).

**Why Phase 1 First (Low Risk, Zero Backend Disruption):**
1. Safely decouples `SupabaseService` from `TriageController` (`supabase_service.dart:11,106`), defines `AuthAccountContext`, `MotoristTheme`, and `MechanicTheme`, and establishes the clean `admin-web/` React + TypeScript + Vite scaffold — all locally verifiable with `flutter analyze`, `flutter test` (keeping all 456 tests green), and `npm run build` without touching Supabase.
2. Immediately afterward, **Phase 2** delivers and verifies the audited Migration 13 SQL (`is_admin()`, `is_admin_mfa()`, `is_active`, `trg_protect_profile_privileged_fields`, `get_my_account_context()`, Admin RPCs & Edge Functions) so **Phase 3** (Flutter dual-experience separation) and **Phase 6** (Admin Web Auth/MFA) build directly against hardened, authoritative server contracts with zero throwaway code.

---
*End of Phase 0.5 Planning Report. Awaiting explicit user approval and confirmation of Section 11.2 decisions before starting Phase 1.*
