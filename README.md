# ROADIX

Location-aware roadside assistance and mechanic dispatch platform for cars, motorcycles, and light commercial vehicles in Bangladesh.

## Current Status

| Area | Status | Notes |
|---|---|---|
| **Guest Login Removal** | Implemented locally / **pending remote deploy** | Anonymous guest SOS login removed from Flutter auth/routing, Edge Functions (`403` on `is_anonymous`), and additive **Migration 15** (`is_active_session()` fails closed on anonymous users). Motorist & Mechanic Email/Password and Google OAuth remain active. |
| **aamarPay (Primary Online Gateway)** | Deployed (`v2`) / **sandbox E2E blocked externally** | Promoted as primary online checkout option in `DispatchSettlementSheet` while retaining server-to-server `trxcheck` verification. Live sandbox E2E awaits `sandbox.aamarpay.com` recovery — see [docs/AAMARPAY_INTEGRATION.md](docs/AAMARPAY_INTEGRATION.md). |
| **SSLCommerz (Legacy / Fallback)** | **Retained until aamarPay E2E passes** | `sslcommerz-init` and `sslcommerz-ipn` remain active as legacy fallback. Will be retired only after live aamarPay sandbox E2E passes. |
| **Cash Settlement** | Active & verified | `confirm_cash_settlement` PostgreSQL RPC untouched. |
| **Admin Web (`admin-web/`)** | Production configs ready | Independent React + TypeScript + Vite portal with `is_admin_mfa()` (`aal2` + TOTP), SPA deep-route rewrites, route lazy-loading, safe CSV export, and CORS allowlisting via `ADMIN_WEB_ALLOWED_ORIGINS`. |
| **Mobile Latency & Polish** | Phase 9/10 hardening | Artificial 1.6s `SplashScreen` delay removed (`NFR-01`); `MechanicShell` theme contrast documented cleanly ahead of Phase 12 dark-card migration. |

> See [docs/DEVELOPMENT_PROGRESS_REPORT.md](docs/DEVELOPMENT_PROGRESS_REPORT.md) for the full 5-objective progress snapshot and [docs/PRODUCTION_READINESS_REPORT.md](docs/PRODUCTION_READINESS_REPORT.md) for regression results and launch blockers.

## System Architecture

ROADIX runs a single shared **Supabase** backend serving two mobile role shells inside one Flutter binary and one independent React Admin Web portal.

```mermaid
flowchart TB
    subgraph Clients["Client Applications"]
        Motorist["ROADIX Motorist\n(Flutter Mobile Shell)"]
        Mechanic["ROADIX Mechanic\n(Flutter Mobile Shell)"]
        AdminWeb["ROADIX Admin Web\n(React + TypeScript + Vite)"]
    end

    subgraph Supabase["Supabase Backend (Shared)"]
        Auth["Supabase Auth\nEmail/Password · Google OAuth · TOTP MFA (aal2)"]
        Postgres[("PostgreSQL + PostGIS\nRLS · Triggers · Security-Definer RPCs")]
        Realtime["Supabase Realtime\nOffers · Dispatch Status · Quotes"]
        Storage["Private Storage\nmechanic-verifications KYC Bucket"]
        Edge["Edge Functions (Deno)\naamarpay-init · aamarpay-verify · aamarpay-ipn\nsslcommerz-init (legacy) · sslcommerz-ipn (legacy)\ncloudinary-sign · dispatch-orchestrator\nadmin-kyc-signed-url · admin-revoke-session"]
    end

    subgraph External["External Services"]
        AamarPay["aamarPay Gateway\n(Primary Online Payment)"]
        SSLCommerz["SSLCommerz Gateway\n(Legacy Fallback)"]
        Cloudinary["Cloudinary CDN\nAvatars & Fault Photos"]
        Maps["MapLibre GL · Geoapify\nOpenFreeMap · Nominatim · OSRM"]
    end

    Motorist -->|PostgREST / RPC / Auth / WSS| Supabase
    Mechanic -->|PostgREST / RPC / Auth / WSS| Supabase
    AdminWeb -->|MFA aal2 RPC / HTTPS| Supabase

    Motorist -->|Tiles / Geocoding| Maps
    Mechanic -->|Tiles / Routing| Maps
    Motorist -->|Signed Upload| Cloudinary
    Edge --> AamarPay
    Edge --> SSLCommerz
    Edge --> Cloudinary
    Edge --> Storage
    Edge --> Postgres
```

## Dispatch & Settlement Sequence

```mermaid
sequenceDiagram
    actor M as Motorist (Flutter)
    participant S as Supabase RPC / DB
    participant T as Mechanic (Flutter)
    participant E as Edge Functions
    participant G as aamarPay Gateway

    M->>S: create_service_request() + dispatch_next_candidate()
    S->>T: Realtime dispatch_offer (45s TTL, top 40/25/15/20 score)
    T->>S: accept_dispatch_offer()
    Note over T,S: Job states: accepted -> en_route -> arrived -> diagnosing
    T->>S: submit_quotation(diagnostic, labor, parts)
    M->>S: respond_to_quotation(accept)
    Note over T,S: diagnosing -> servicing (requires accepted quotation)

    alt Online Settlement (aamarPay Primary)
        M->>E: POST aamarpay-init (JWT, request_id)
        E->>G: POST /jsonpost.php (15s timeout)
        G-->>E: Hosted payment_url
        E-->>M: 200 payment_url (tx pending)
        M->>G: Complete checkout in WebView
        G->>E: IPN / browser callback (aamarpay-ipn)
        E->>G: GET /api/v1/trxcheck/request.php (server-to-server)
        M->>E: POST aamarpay-verify (never trusts redirect)
        E->>G: GET /api/v1/trxcheck/request.php
        E->>S: Mark tx completed & request completed (idempotent)
    else Cash Settlement
        T->>S: confirm_cash_settlement()
        S-->>M: tx completed & request completed
    end
```

## Core PostgreSQL Entity-Relationship Diagram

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

## Payment Gateways & Secrets

All gateway, media-signing, and CORS allowlist credentials live **exclusively** in **Supabase Edge Function Secrets** — never in Flutter, React, or Git. See [.env.example](.env.example) for the strict client-safe vs. server-only variable split.

- **aamarPay (Primary):** `aamarpay-init` (`verify_jwt: true`), `aamarpay-verify` (`verify_jwt: true`), `aamarpay-ipn` (`verify_jwt: false`).
- **SSLCommerz (Legacy / Fallback):** `sslcommerz-init`, `sslcommerz-ipn`. Retained until live aamarPay sandbox E2E passes.
- **Cash Settlement:** `confirm_cash_settlement` PostgreSQL RPC.

## Local Verification Commands

```powershell
# Flutter static analysis & test suite
flutter analyze
$env:NO_PROXY='127.0.0.1,localhost'; flutter test

# Edge Function unit & security tests
node --test supabase/tests/*.test.mjs

# Admin Web typecheck, tests & production build
Push-Location admin-web; npm.cmd ci; npm.cmd run typecheck; npm.cmd test; npm.cmd run build; Pop-Location
```

CI runs all of these plus a client-source secret hygiene scan in [.github/workflows/ci.yml](.github/workflows/ci.yml). See [CONTRIBUTING.md](CONTRIBUTING.md) for branching, Conventional Commits, and PR rules.

## Roadmap (Phases 10–12)

- **Phase 10 — Remote Deployment & Release Signing:** Deploy Migration 15 and hardened Edge Functions (`aamarpay-*`, `cloudinary-sign`, `sslcommerz-init`, `admin-*`); set `ADMIN_WEB_ALLOWED_ORIGINS`; configure Android release keystore; enable Supabase Auth Leaked Password Protection.
- **Phase 11 — Live Payment E2E & Legacy Retirement:** Complete the 10 remaining live aamarPay sandbox E2E tests (including WebView flow) once `sandbox.aamarpay.com` recovers; then execute the SSLCommerz retirement checklist.
- **Phase 12 — Mobile Dark Theme, Push & Reliability:** Migrate `MechanicHomeScreen` cards to `MechanicTheme.dark` (`NFR-09`), add FCM/APNs wake-up alerts (`FR-T03`, `SRS-COMM-01`), foreground location service (`FR-T05`), offline sync queue (`NFR-06`), and flatbed towing escalation (`FR-T08`).

## Documentation Index

- [docs/DEVELOPMENT_PROGRESS_REPORT.md](docs/DEVELOPMENT_PROGRESS_REPORT.md) — Current 5-objective progress snapshot (local vs. pending remote deploy).
- [docs/PRODUCTION_READINESS_REPORT.md](docs/PRODUCTION_READINESS_REPORT.md) — Regression results, security/CORS/env audit, and prioritized launch blockers.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — System architecture, directory layout, and client/backend boundaries.
- [docs/SECURITY_MODEL.md](docs/SECURITY_MODEL.md) — Zero-trust auth, `is_active_session()`, `is_admin_mfa()`, anonymous denial (Migration 15), and RLS.
- [docs/DEPLOYMENT_GUIDE.md](docs/DEPLOYMENT_GUIDE.md) — Mobile, Admin Web, and Supabase Edge Function deployment runbook.
- [docs/AAMARPAY_INTEGRATION.md](docs/AAMARPAY_INTEGRATION.md) — aamarPay endpoints, secrets, verification flow, and SSLCommerz retention gate.
- [docs/SRS_TRACEABILITY_MATRIX.md](docs/SRS_TRACEABILITY_MATRIX.md) — Traceability against `docs/Roadix SRS.pdf`.
- [docs/archive/](docs/archive/) — Archived historical root audit and phase reports (preserved with full Git history).
