<p align="center">
  <img src="assets/images/logo.png" width="120" alt="ROADIX logo">
</p>

<h1 align="center">ROADIX</h1>

<p align="center">
  <em>Breakdowns don't wait for morning. Neither should your mechanic.</em>
</p>

<p align="center">
  <a href="https://github.com/AbdulAhad-69/ROADIX-Mobile/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/AbdulAhad-69/ROADIX-Mobile/ci.yml?branch=main&style=flat-square&color=111111&label=CI" alt="CI Status"></a>
  <img src="https://img.shields.io/badge/Flutter-Dart_%5E3.13.2-111111?style=flat-square" alt="Flutter & Dart">
  <img src="https://img.shields.io/badge/Admin_Web-React_19_%C2%B7_TS_%C2%B7_Vite-111111?style=flat-square" alt="React 19, TypeScript, Vite">
  <img src="https://img.shields.io/badge/Backend-Supabase_%C2%B7_PostGIS_%C2%B7_Deno-111111?style=flat-square" alt="Supabase, PostGIS, Deno">
  <a href="https://roadix-admin.vercel.app"><img src="https://img.shields.io/badge/Admin_Portal-Live_on_Vercel-111111?style=flat-square" alt="Live Admin Portal"></a>
  <a href="https://github.com/AbdulAhad-69/ROADIX-Mobile/releases/tag/v0.9.0-alpha"><img src="https://img.shields.io/badge/Release-v0.9.0--alpha-111111?style=flat-square" alt="Release v0.9.0-alpha"></a>
</p>

<p align="center">
  <sub>
    <a href="#the-problem">Story</a> &middot;
    <a href="#screenshots">Screenshots</a> &middot;
    <a href="#what-roadix-ships-today">Features</a> &middot;
    <a href="#architecture">Architecture</a> &middot;
    <a href="#download-android-apk">Download APK</a> &middot;
    <a href="#quick-start">Quick Start</a> &middot;
    <a href="#security-model">Security</a> &middot;
    <a href="#roadmap">Roadmap</a> &middot;
    <a href="#faq">FAQ</a>
  </sub>
</p>

---

## The Problem

You stall on a Dhaka highway at 2 AM with a dead battery or a shredded tire. You don't know which nearby workshop is actually open, whether the person answering a random phone number is trustworthy, or what a fair repair bill looks like until the hood is already open.

## The Solution

**ROADIX** connects stranded motorists in Bangladesh — cars, motorcycles, and light commercial vehicles — with verified nearby mechanics through a single PostGIS-backed dispatch platform. Every rescue follows an auditable path from emergency triage to itemized quotation approval, live tracking, and server-verified settlement.

Instead of bolting every persona onto one cluttered screen, ROADIX enforces strict role separation across one shared **Supabase** backend:

- **One Flutter mobile app, two isolated role shells** — Motorists and Mechanics choose their role at sign-up, authenticate against the server's canonical profile record, and land in completely distinct navigation shells and workflows.
- **One standalone Admin Operations Portal** — a separate React 19 + TypeScript + Vite web app hosted at **[roadix-admin.vercel.app](https://roadix-admin.vercel.app)**, locked behind mandatory TOTP MFA (`aal2`).

---

## Screenshots

<table align="center">
  <tr>
    <td align="center" width="33%">
      <img src="docs/screenshots/login.png" width="210" alt="ROADIX Sign-In screen"><br>
      <sub><strong>Sign In</strong> — Email/Password &amp; Google OAuth</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/screenshots/role-selection.png" width="210" alt="ROADIX Role-Based Registration screen"><br>
      <sub><strong>Role Selection</strong> — Motorist or Technician</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/screenshots/motorist-home.png" width="210" alt="ROADIX Motorist SOS Home screen"><br>
      <sub><strong>Motorist SOS Home</strong> — One-tap emergency triage</sub>
    </td>
  </tr>
</table>

<p align="center">
  <sub><em>The live Admin Operations Portal (<a href="https://roadix-admin.vercel.app">roadix-admin.vercel.app</a>) is gated behind TOTP MFA (<code>aal2</code>); screenshots of the Mechanic dashboard (without test labels) and authenticated Admin workspace are pending capture.</em></sub>
</p>

---

## What ROADIX Ships Today

### Motorist Experience (Flutter)

- **Emergency triage wizard** with fault categories (`Battery`, `Flat Tire`, `Engine`, `Out of Fuel`, `Towing`, `Other Issue`), vehicle snapshot, and signed fault-photo uploads via `cloudinary-sign`.
- **Scored proximity dispatch** powered by PostGIS `find_eligible_mechanics`:
  - **Radial expansion:** starts at `5.0 km`, expands by `2.5 km` increments up to `15.0 km`, then escalates with the emergency hotline (`999`).
  - **Composite ranking:** `40%` Proximity · `25%` Specialization Match · `15%` Trust & Rating · `20%` Availability & Historical Performance.
  - **Strict 1:1 sequential offers:** `45s` server-authoritative offer TTL (`expires_at`) and `180s` global search timeout with cancellation and fresh retry search.
- **Live tracking & ETA** using MapLibre GL (Geoapify style when keyed, OpenFreeMap Liberty fallback), Nominatim geocoding, and OSRM routing.
- **Verified workshop directory** restricted to `motorist` and `admin` roles so competing workshops cannot enumerate one another.
- **Transparent quotations & settlement:** review itemized diagnostic, labor, and parts fees before work proceeds (`diagnosing → servicing` requires an accepted quotation), pay via **Cash Settlement** or **aamarPay** checkout, export **PDF invoices**, and rate completed rescues.

### Mechanic Experience (Flutter)

- **Dedicated `MechanicShell`** with isolated routing and professional onboarding (one account, one role).
- **Private KYC verification:** upload NID front, NID back, and Trade License to the private `mechanic-verifications` Supabase Storage bucket (`upsert: false`, unique paths). Resubmitting documents or changing ID numbers immediately revokes verified and on-duty status until fresh admin approval.
- **Workshop profile & GPS sync:** edit workshop name, address, and specializations; explicit GPS permission states and retry/settings feedback wired to PostGIS location updates.
- **Duty toggle & job lifecycle:** go on-duty only after KYC approval, receive real-time `45s` dispatch offer alerts, and advance jobs strictly through `accepted → en_route → arrived → diagnosing → servicing → completed`.
- **Diagnostic quotations & earnings:** submit itemized quotes backed by `standard_rate_cards`, confirm cash settlements, and inspect settled earnings and rescue history.

### Admin Operations Portal (`admin-web/`)

Hosted independently at **[roadix-admin.vercel.app](https://roadix-admin.vercel.app)** with an editorial stone/obsidian interface (`Geist` + `Geist Mono`), lazy-loaded routes, and zero mock data. Every operational page connects directly to `aal2`-gated PostgreSQL RPCs and CORS-restricted Edge Functions:

| Module | What It Does |
| --- | --- |
| **Overview** | Live operational metrics across active dispatches, KYC queue, and platform activity. |
| **Live Radar** | Active emergency requests and mechanic availability visibility. |
| **Dispatches** | Search, filter, inspect, and audit service request lifecycles. |
| **KYC Queue** | Review mechanic NID & Trade License submissions via short-lived (60s) signed URLs from `admin-kyc-signed-url`; approve or reject with required reasons. |
| **Users** | Inspect accounts, suspend/reactivate users, and revoke active sessions via `admin-revoke-session`. |
| **Financials** | Browse completed, pending, and failed transactions (`aamarPay-Online`, `Cash`, historical rows) with formula-safe CSV export. |
| **Rate Cards** | Manage baseline diagnostic and labor rates in `standard_rate_cards`. |
| **Audit Logs** | Immutable trail of every administrative action with formula-safe CSV export. |

---

## Architecture

### System Overview

```mermaid
flowchart TB
    subgraph Clients["Client Applications"]
        Motorist["ROADIX Motorist\n(Flutter Mobile Shell)"]
        Mechanic["ROADIX Mechanic\n(Flutter Mobile Shell)"]
        AdminWeb["ROADIX Admin Web\n(React 19 · TS · Vite on Vercel)"]
    end

    subgraph Supabase["Supabase Backend (Shared)"]
        Auth["Supabase Auth\nEmail/Password · Google OAuth · TOTP MFA (aal2)"]
        Postgres[("PostgreSQL + PostGIS\nMigrations 01–15 · RLS · Triggers · RPCs")]
        Realtime["Supabase Realtime\nOffers · Request Status · Quotations"]
        Storage["Private Storage\nmechanic-verifications KYC Bucket"]
        Edge["Edge Functions (Deno)\naamarpay-init · aamarpay-verify · aamarpay-ipn\ncloudinary-sign · dispatch-orchestrator\nadmin-kyc-signed-url · admin-revoke-session"]
    end

    subgraph External["External Services"]
        AamarPay["aamarPay Gateway\n(Server-Verified Online Checkout)"]
        Cloudinary["Cloudinary CDN\nAvatars & Fault Photos"]
        Maps["MapLibre GL · Geoapify\nOpenFreeMap · Nominatim · OSRM"]
    end

    Motorist -->|PostgREST / RPC / Auth / WSS| Supabase
    Mechanic -->|PostgREST / RPC / Auth / WSS| Supabase
    AdminWeb -->|aal2 RPC / CORS-Restricted HTTPS| Supabase

    Motorist -->|Tiles / Geocoding| Maps
    Mechanic -->|Tiles / Routing| Maps
    Motorist -->|Signed Upload| Cloudinary
    Edge --> AamarPay
    Edge --> Cloudinary
    Edge --> Storage
    Edge --> Postgres
```

### Dispatch & Settlement Flow

```mermaid
sequenceDiagram
    actor M as Motorist (Flutter)
    participant S as Supabase RPC / DB
    participant T as Mechanic (Flutter)
    participant E as Edge Functions
    participant G as aamarPay Gateway

    M->>S: create_service_request() + dispatch_next_candidate()
    S->>T: Realtime dispatch_offer (45s TTL, 40/25/15/20 score)
    T->>S: accept_dispatch_offer() (SELECT FOR UPDATE)
    Note over T,S: accepted → en_route → arrived → diagnosing
    T->>S: submit_quotation(diagnostic, labor, parts)
    M->>S: respond_to_quotation(accept)
    Note over T,S: diagnosing → servicing (requires accepted quote)

    alt Online Settlement (aamarPay)
        M->>E: POST aamarpay-init (JWT, request_id)
        E->>G: POST /jsonpost.php (15s timeout)
        G-->>E: Hosted payment_url
        E-->>M: 200 payment_url (tx pending)
        M->>G: Checkout in WebView
        G->>E: IPN / callback (aamarpay-ipn)
        E->>G: GET /api/v1/trxcheck/request.php
        M->>E: POST aamarpay-verify (never trusts redirect)
        E->>G: GET /api/v1/trxcheck/request.php
        E->>S: Mark tx & request completed (idempotent)
    else Cash Settlement
        T->>S: confirm_cash_settlement()
        S-->>M: Mark tx & request completed
    end
```

### Core Data Model

```mermaid
erDiagram
    profiles ||--o| mechanic_profiles : "has workshop profile"
    profiles ||--o| mechanic_verifications : "submits KYC"
    profiles ||--o{ service_requests : "creates as motorist"
    profiles ||--o{ service_requests : "assigned as mechanic"
    profiles ||--o{ admin_audit_logs : "records as admin"
    service_requests ||--o{ dispatch_offers : "dispatches offers"
    profiles ||--o{ dispatch_offers : "receives offer"
    service_requests ||--o{ quotations : "receives quote"
    profiles ||--o{ quotations : "authors quote"
    service_requests ||--o{ transactions : "settles via"
    quotations ||--o{ transactions : "billed by"
    service_requests ||--o| reviews : "rated once"
    profiles ||--o{ reviews : "writes/receives"

    profiles {
        uuid id PK
        text role "motorist | mechanic | admin"
        text full_name
        text phone
        boolean is_active
        timestamptz session_not_before
    }
    mechanic_profiles {
        uuid profile_id PK, FK
        text workshop_name
        geography current_location
        boolean is_on_duty
        boolean is_verified
        numeric rating
        int total_rescues
    }
    mechanic_verifications {
        uuid profile_id PK, FK
        text trade_license_number
        text nid_number
        text nid_front_url
        text nid_back_url
        uuid verified_by FK
        timestamptz verified_at
    }
    service_requests {
        uuid id PK
        text request_code UK
        uuid motorist_id FK
        uuid mechanic_id FK
        enum status
        geography breakdown_location
        jsonb vehicle_snapshot
        text fault_type
        numeric search_radius_km
    }
    dispatch_offers {
        uuid id PK
        uuid request_id FK
        uuid mechanic_id FK
        enum status
        numeric score
        numeric offer_radius_km
        timestamptz expires_at
    }
    quotations {
        uuid id PK
        uuid request_id FK
        uuid mechanic_id FK
        numeric diagnostic_fee
        numeric labor_fee
        numeric parts_fee
        numeric total_amount
        enum status
    }
    transactions {
        uuid id PK
        uuid request_id FK
        uuid quotation_id FK
        numeric amount
        text payment_method
        enum status
        text gateway_transaction_id
        jsonb metadata
    }
    reviews {
        uuid id PK
        uuid request_id UK, FK
        uuid motorist_id FK
        uuid mechanic_id FK
        int rating
        text comment
    }
    admin_audit_logs {
        uuid id PK
        uuid admin_id FK
        text action
        text target_entity
        uuid target_id
        jsonb payload
    }
```

---

## Tech Stack

| Layer | Technology & Verified Version |
| --- | --- |
| **Mobile App (`lib/`)** | Flutter (`roadix_mobile` `0.9.0-alpha+3`), Dart SDK `^3.13.2`, `flutter_riverpod ^2.6.1`, `go_router ^14.8.1`, `supabase_flutter ^2.8.4`, `flutter_secure_storage ^11.2.0` |
| **Maps & Media** | `maplibre_gl ^0.27.1`, `google_maps_flutter ^2.19.0`, `geolocator ^14.0.3`, `image_picker ^1.1.2`, `webview_flutter ^4.14.1`, `pdf ^3.13.1`, `share_plus ^13.3.1` |
| **Admin Web (`admin-web/`)** | React `^19.1.0`, React Router `^7.5.3`, TypeScript `^5.8.3`, Vite `^6.3.5`, `@supabase/supabase-js ^2.49.4` (hosted on Vercel) |
| **Backend (`supabase/`)** | Supabase Auth, PostgreSQL + PostGIS (14 additive migrations `01`–`05`, `07`–`15`), Row Level Security, Realtime, Private Storage, 7 Deno Edge Functions |
| **Payments & CDN** | aamarPay (`jsonpost.php` + server-side `api/v1/trxcheck/request.php`), Cash Settlement RPC, Cloudinary signed uploads |
| **CI & Checks** | GitHub Actions (`.github/workflows/ci.yml`): secret hygiene scan, `flutter analyze` & `flutter test`, Node.js 22 Edge Function & Admin Web tests/build |

---

## Repository Structure

```text
ROADIX-Mobile/
├── .github/
│   ├── workflows/ci.yml              # Secret scan, Flutter, Edge Function & Admin Web CI
│   └── pull_request_template.md      # PR verification & security checklist
├── admin-web/                        # Standalone React 19 + TS + Vite Admin Portal
│   ├── public/                       # roadix-icon.png, roadix-logo.png, _redirects
│   ├── src/
│   │   ├── auth/                     # AdminAuthContext.tsx
│   │   ├── components/               # AdminLayout, AdminUi, AuthShowcaseShell, Icons
│   │   ├── lib/                      # supabase.ts
│   │   ├── pages/                    # 12 route pages (8 operational + 4 auth/gate)
│   │   ├── routes/                   # ProtectedAdminRoute.tsx (aal2 guard)
│   │   ├── services/                 # adminApi.ts
│   │   ├── styles/                   # theme.css
│   │   ├── types/                    # admin.ts, auth.ts
│   │   └── utils/                    # csv.ts (RFC-4180 + formula-injection guard)
│   ├── tests/                        # 3 Node test suites (auth, modules, readiness)
│   ├── .env.example
│   └── vercel.json                   # SPA rewrite configuration
├── assets/images/                    # App logo, vehicle icons & payment provider logos
├── docs/
│   ├── screenshots/                  # Verified emulator screenshots used in this README
│   ├── archive/                      # Archived audit & planning snapshots
│   ├── phases/                       # Phase 00–07 logs
│   └── *.md, Roadix SRS.pdf          # Active specs, security model, guides & SRS
├── lib/
│   └── src/
│       ├── app/                      # config/, router/, shells/, theme/
│       ├── core/                     # errors/, models/, network/, services/, utils/
│       ├── features/                 # activity, auth, dispatch, emergency_triage,
│       │                             # mechanic, motorist_home, profile
│       └── shared/widgets/           # Reusable UI widgets
├── supabase/
│   ├── functions/                    # aamarpay-init, aamarpay-ipn, aamarpay-verify,
│   │                                 # admin-kyc-signed-url, admin-revoke-session,
│   │                                 # cloudinary-sign, dispatch-orchestrator
│   ├── migrations/                   # 14 dated SQL migrations (01–05, 07–15) + local shim
│   └── tests/                        # 5 Edge Function (.test.mjs) & PostgreSQL (.sql) suites
├── test/                             # 33 Flutter unit & widget test files
├── .env.example                      # Root environment template (no real secrets)
├── CONTRIBUTING.md                   # Branching, Conventional Commits & secret rules
└── pubspec.yaml                      # Flutter manifest (0.9.0-alpha+3)
```

---

## Download Android APK

| Field | Details |
| --- | --- |
| **Version** | `v0.9.0-alpha` (`versionCode 3`, Android `7.0+` / API `24+`) |
| **Artifact** | `ROADIX-0.9.0-alpha.apk` (`90.6 MB`, signed release build) |
| **SHA-256** | `addba40f302167e1835590bd0a4cf69daa8f2425720b52e01bc5c942ebecfcc4` |
| **Download** | [GitHub Release (`v0.9.0-alpha`)](https://github.com/AbdulAhad-69/ROADIX-Mobile/releases/tag/v0.9.0-alpha) &middot; [Direct APK](https://github.com/AbdulAhad-69/ROADIX-Mobile/releases/download/v0.9.0-alpha/ROADIX-0.9.0-alpha.apk) |

> **Local build status:** `releases/ROADIX-0.9.0-alpha.apk` is built locally and gitignored (to keep the repository lightweight) with its checksum tracked at [releases/ROADIX-0.9.0-alpha.apk.sha256](releases/ROADIX-0.9.0-alpha.apk.sha256). Attach the APK when publishing the `v0.9.0-alpha` GitHub Release.

Install and verify locally:

```powershell
# Verify integrity
Get-FileHash releases\ROADIX-0.9.0-alpha.apk -Algorithm SHA256

# Install on a connected Android device or emulator
adb install releases\ROADIX-0.9.0-alpha.apk
```

---

## Quick Start

### Prerequisites

- **Flutter 3** with **Dart SDK `^3.13.2`** and an Android emulator/device (or Xcode on macOS)
- **Node.js 22+** and `npm` (for `admin-web/` and Edge Function tests)
- **Supabase CLI** (optional, for deploying migrations/functions) and **PostgreSQL 18** (optional, for local SQL replay)

### 1. Clone & configure environment variables

Copy the example templates — **never commit `.env` files**:

```bash
cp .env.example .env
cp admin-web/.env.example admin-web/.env
```

Keep client-safe values strictly separated from server-only secrets:

| Where | Variables |
| --- | --- |
| **Flutter (`.env`)** | `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_ANON_KEY`, optional `EXPO_PUBLIC_GEOAPIFY_API_KEY`, `EXPO_PUBLIC_GOOGLE_WEB_CLIENT_ID`, `EXPO_PUBLIC_GOOGLE_ANDROID_CLIENT_ID`, `AAMARPAY_IS_SANDBOX`, `ENVIRONMENT` |
| **Admin Web (`admin-web/.env`)** | `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` |
| **Supabase Edge Function Secrets** | `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET`, `AAMARPAY_STORE_ID`, `AAMARPAY_SIGNATURE_KEY`, `AAMARPAY_IS_SANDBOX`, optional `AAMARPAY_IPN_SECRET`, `ADMIN_WEB_ALLOWED_ORIGINS` |

> Never run release Flutter builds with `--dart-define-from-file=.env` if your local `.env` contains any server-only credentials.

### 2. Run or build the Flutter mobile app

```bash
flutter pub get
flutter run --dart-define-from-file=.env
```

For signed **release** builds, copy `android/key.properties.example` to gitignored `android/key.properties` pointing at your upload keystore, then build with **client-safe** `--dart-define` values only:

```bash
flutter build apk --release --dart-define-from-file=client-only.env
```

### 3. Run the Admin Operations Portal

```bash
cd admin-web
npm ci
npm run dev
```

### 4. Backend setup (Supabase)

Apply the additive migrations in `supabase/migrations/` in chronological order (`20261118000001` through `20261229000015`). For clean local PostgreSQL replays, load `supabase/migrations/ROADIX_Local_PostgreSQL_Auth_Compatibility.sql` first. Deploy the 7 functions in `supabase/functions/` following [docs/DEPLOYMENT_GUIDE.md](docs/DEPLOYMENT_GUIDE.md):

- `verify_jwt: true` — `aamarpay-init`, `aamarpay-verify`, `admin-kyc-signed-url`, `admin-revoke-session`, `cloudinary-sign`, `dispatch-orchestrator`
- `verify_jwt: false` — `aamarpay-ipn` (validates server-to-server via `trxcheck/request.php` and optional HMAC-SHA256)

### 5. Run checks & tests

These match the gates in [.github/workflows/ci.yml](.github/workflows/ci.yml):

```powershell
# Flutter static analysis & unit/widget tests (33 test files)
flutter analyze
$env:NO_PROXY='127.0.0.1,localhost'; flutter test

# Supabase Edge Function unit & security tests
node --test supabase/tests/*.test.mjs

# Admin Web typecheck, tests & production build
Push-Location admin-web; npm.cmd run typecheck; npm.cmd test; npm.cmd run build; Pop-Location
```

---

## Security Model

ROADIX treats every client binary and browser session as untrusted. Authorization lives in PostgreSQL, Storage policies, and Deno Edge Functions — never in client UI flags.

- **Canonical identity (`public.profiles`):** `role`, `is_active`, and `session_not_before` are the single source of truth via `get_my_account_context()`. Column grants and `trg_protect_profile_privileged_fields` stop clients from escalating privileges.
- **Registered accounts only:** Anonymous access was permanently removed (Migration 15). `is_active_session()` fails closed on anonymous users, missing/malformed JWT `iat` or `session_id`, expired or deleted `auth.sessions`, inactive accounts, and tokens issued before `session_not_before`.
- **Mandatory Admin MFA (`is_admin_mfa()`):** Admin RPCs require an active `admin` profile, live session, JWT `aal = 'aal2'`, `totp` in `amr`, and a verified `totp` factor in `auth.mfa_factors`. Every admin action writes to `public.admin_audit_logs`.
- **Private KYC Storage:** NID and Trade License files live in the private `mechanic-verifications` bucket, accessed only through short-lived (60s) signed URLs from `admin-kyc-signed-url`.
- **CORS & CSV hardening:** Admin Edge Functions enforce `ADMIN_WEB_ALLOWED_ORIGINS`. Admin CSV exports quote RFC-4180 fields and neutralize formula prefixes (`=`, `+`, `-`, `@`).
- **Server-verified payments:** `aamarpay-verify` and `aamarpay-ipn` never trust redirect params or raw webhook bodies; both confirm `status_code === "2"`, `pay_status === "Successful"`, `mer_txnid`, `store_id`, `currency === "BDT"`, and amount tolerance `<= 0.5 BDT` against `api/v1/trxcheck/request.php` (15s timeout), with optional constant-time HMAC-SHA256 checking via `AAMARPAY_IPN_SECRET`.
- **CI secret hygiene:** `.github/workflows/ci.yml` blocks tracked `.env` files and scans `lib/` and `admin-web/src/` for server secret names or private keys.

Read the full policy in [docs/SECURITY_MODEL.md](docs/SECURITY_MODEL.md).

---

## Roadmap

| Area | Status | Notes |
| --- | --- | --- |
| **Motorist & Mechanic dual-shell app** | Implemented | Separate sign-up roles, shells, onboarding, triage, dispatch, quotations, PDF invoices, KYC, GPS sync, and earnings history. |
| **Registered-only authentication** | Implemented | Email/Password + Google OAuth; anonymous access blocked in app, Edge Functions, and Migration 15. |
| **Admin Operations Portal (`admin-web/`)** | Live on Vercel | Deployed at [roadix-admin.vercel.app](https://roadix-admin.vercel.app) with mandatory TOTP MFA and 8 live RPC modules. |
| **Cash Settlement** | Active & verified | `confirm_cash_settlement` RPC operational end-to-end. |
| **aamarPay online checkout** | Deployed · Externally blocked | `aamarpay-init`, `aamarpay-verify`, and `aamarpay-ipn` deployed and fail closed on timeout; live sandbox E2E checkout awaits `sandbox.aamarpay.com` TCP reachability recovery. |
| **Release & Auth hardening** | In progress | Signed `v0.9.0-alpha` Android upload keystore configured locally; Supabase Leaked Password Protection (`HaveIBeenPwned`) and publishing the GitHub Release remain pending. |
| **Mobile polish & reliability** | Planned | `MechanicTheme.dark` card migration (`NFR-09`), FCM/APNs wake-up alerts, foreground location tracking, offline sync queue, flatbed towing escalation, and disputes. |

---

## FAQ

**Why put Motorist and Mechanic inside one Flutter binary?**
They share networking, Supabase Auth, maps, models, and design primitives — keeping one binary avoids duplicating mobile infrastructure while `GoRouter` guards and `AuthAccountContext` keep the two shells strictly isolated after server-side role verification.

**Why is the Admin Portal a separate React app instead of a Flutter screen?**
Desktop operations teams need dense tables, multi-column KYC document review, keyboard navigation, and strict origin-isolated MFA (`aal2`) deployment on its own domain (`roadix-admin.vercel.app`). Keeping Admin out of the mobile binary also shrinks mobile attack surface.

**Why was anonymous access removed?**
Every emergency dispatch involves location sharing, mechanic safety, quotations, and financial settlement. Requiring a registered Motorist or Mechanic account simplifies authorization, improves auditability, and removes a class of abuse vectors.

**How can I test payment settlement while `sandbox.aamarpay.com` is unreachable?**
Use **Cash Settlement** (`confirm_cash_settlement`), which runs entirely inside PostgreSQL. When `sandbox.aamarpay.com` is unreachable, `aamarpay-init` fails closed (`504`) and marks the transaction `failed` rather than leaving orphaned `pending` rows.

**How do I create an Admin account?**
Public Admin signup does not exist anywhere in the app or web portal. Provision an account in Supabase Auth, set `public.profiles.role = 'admin'` through a privileged SQL operation, then sign in at [roadix-admin.vercel.app](https://roadix-admin.vercel.app) to enroll and verify a TOTP MFA factor.

---

## Documentation Index

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — System boundaries and directory overview.
- [docs/SECURITY_MODEL.md](docs/SECURITY_MODEL.md) — Zero-trust auth, `is_active_session()`, `is_admin_mfa()`, and RLS policy baseline.
- [docs/DISPATCH_ENGINE.md](docs/DISPATCH_ENGINE.md) — PostGIS radial expansion, 4-factor scoring formula, and locking semantics.
- [docs/DATABASE_DESIGN.md](docs/DATABASE_DESIGN.md) — Schema design and relational constraints.
- [docs/API_AND_BACKEND.md](docs/API_AND_BACKEND.md) — RPCs and Edge Function contracts.
- [docs/REALTIME_AND_NOTIFICATIONS.md](docs/REALTIME_AND_NOTIFICATIONS.md) — Realtime channels and notification plan.
- [docs/DEPLOYMENT_GUIDE.md](docs/DEPLOYMENT_GUIDE.md) — Mobile, Admin Web, and Supabase deployment runbook.
- [docs/AAMARPAY_INTEGRATION.md](docs/AAMARPAY_INTEGRATION.md) — aamarPay endpoints, secrets, verification flow, and remaining live E2E checks.
- [docs/PRODUCTION_READINESS_REPORT.md](docs/PRODUCTION_READINESS_REPORT.md) — Regression results and launch blockers.
- [docs/DEVELOPMENT_PROGRESS_REPORT.md](docs/DEVELOPMENT_PROGRESS_REPORT.md) — Implementation status across milestones.
- [docs/SRS_TRACEABILITY_MATRIX.md](docs/SRS_TRACEABILITY_MATRIX.md) — Traceability matrix against [docs/Roadix SRS.pdf](docs/Roadix%20SRS.pdf).
- [docs/TESTING_STRATEGY.md](docs/TESTING_STRATEGY.md) — Test layers and verification conventions.
- [docs/DECISIONS.md](docs/DECISIONS.md) — Architecture decision records.
- [docs/phases/](docs/phases/) — Phase 00–07 logs.
- [docs/archive/](docs/archive/) — Historical audit and planning snapshots.

---

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for branching (`feat/`, `fix/`, `docs/`, `refactor/`), Conventional Commits, additive migration rules, secret hygiene, and PR checks. Use [.github/pull_request_template.md](.github/pull_request_template.md) when opening a pull request.

## License

No `LICENSE` file is currently included in this repository. All rights remain reserved by the repository owner until an explicit open-source or commercial license file is added.
