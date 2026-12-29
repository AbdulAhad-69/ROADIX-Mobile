# ROADIX — System Architecture Specification

**Status:** Current Architecture (Flutter Dual-Shell Mobile + Independent React Admin Web + Supabase)  
**Architecture Style:** Feature-First Flutter (`lib/src/`) + Standalone Admin SPA (`admin-web/`) + Supabase-First Backend  
**Target Platforms:** Android, iOS (Flutter); Desktop/Tablet Web (`admin-web/`)

---

## 1. System Context & Architecture Overview

ROADIX serves three role-isolated experiences from one shared **Supabase** backend (PostgreSQL + PostGIS, Auth, RLS, Storage, Realtime, Edge Functions):

1. **Motorist Shell (Flutter)** — Emergency triage, live dispatch tracking, quotation approval, online/cash settlement, and rescue history.
2. **Mechanic Shell (Flutter)** — Same mobile binary with isolated routing/shell for KYC submission (private `mechanic-verifications` bucket), duty toggle, incoming offers, diagnostic quotes, earnings, and job history.
3. **Admin Operations Portal (`admin-web/`)** — Independent React 19 + TypeScript + Vite SPA gated by server-side `is_admin_mfa()` (`aal2` + verified TOTP factor).

External integrations: **MapLibre GL + Geoapify + OpenFreeMap + Nominatim + OSRM** (maps/geocoding/routing), **Cloudinary CDN** (avatars & fault photos via `cloudinary-sign`), **aamarPay** (primary online payment gateway, sandbox E2E pending provider recovery), and **SSLCommerz** (legacy/fallback retained until aamarPay E2E passes).

```mermaid
flowchart TB
    subgraph Mobile["ROADIX Flutter Client (lib/src/)"]
        direction TB
        AppLayer["app/\nAppConfig, Themes (Motorist/Mechanic), GoRouter & RouteGuards"]
        CoreLayer["core/\nSupabaseService, AuthAccountContext, Riverpod Providers,\nAamarPayService, SslcommerzService (legacy), CloudinaryService,\nGeocodingService, InvoicePdfService, NotificationsService"]
        SharedLayer["shared/widgets/\nBrandLogo, RoadixAvatar, RoadixMapView, RoadixPressable"]
        FeaturesLayer["features/\nauth · motorist_home · emergency_triage · dispatch · activity · profile · mechanic"]

        AppLayer --> CoreLayer
        FeaturesLayer --> CoreLayer
        FeaturesLayer --> SharedLayer
        FeaturesLayer --> AppLayer
    end

    subgraph Admin["ROADIX Admin Web (admin-web/src/)"]
        AdminPages["Lazy-Loaded Pages (12)\nOverview · LiveRadar · Dispatches · KycQueue\nUsers · Financials · RateCards · AuditLogs\nLogin · MfaEnroll · MfaChallenge · Unauthorized"]
        AdminApi["adminApi.ts + AdminAuthContext\n(aal2 TOTP gate, CSV export)"]
        AdminPages --> AdminApi
    end

    subgraph Backend["Supabase & External Infrastructure"]
        Auth["Supabase Auth\n(Email/Password, Google OAuth, TOTP MFA;\nAnonymous guest login disabled)"]
        Postgres[("PostgreSQL + PostGIS\nMigrations 01–15, RLS, Triggers,\nSecurity-Definer RPCs")]
        Realtime["Supabase Realtime\n(Offers, Requests, Quotations)"]
        Storage["Private Storage\n(mechanic-verifications)"]
        Edge["Edge Functions (Deno)\ndispatch-orchestrator · cloudinary-sign\naamarpay-init/verify/ipn\nsslcommerz-init/ipn (legacy)\nadmin-kyc-signed-url · admin-revoke-session"]
        Maps["Maps & Routing\nMapLibre GL + Geoapify + OpenFreeMap + Nominatim"]
        Media["Cloudinary CDN\nAvatars & Fault Evidence"]
        Pay["aamarPay (Primary) · SSLCommerz (Legacy)"]
    end

    Mobile -->|PostgREST / RPC| Postgres
    Mobile -->|GoTrue| Auth
    Mobile -->|WebSocket| Realtime
    Mobile -->|HTTPS| Edge
    Mobile -->|Tiles / Geocoding| Maps
    Mobile -->|Signed Upload| Media

    Admin -->|aal2 RPC| Postgres
    Admin -->|GoTrue MFA| Auth
    Admin -->|CORS-restricted HTTPS| Edge

    Edge --> Pay
    Edge --> Media
    Edge --> Storage
    Edge --> Postgres
```

---

## 2. Repository Directory Structure

```text
.
├── .github/
│   ├── workflows/ci.yml              # Secret scan, Flutter analyze/test, Edge & Admin Web CI
│   └── pull_request_template.md      # Standard PR verification & security checklist
├── admin-web/                        # Independent React + TS + Vite Admin Operations Portal
│   ├── src/
│   │   ├── auth/                     # AdminAuthContext
│   │   ├── components/               # AdminLayout, AdminUi
│   │   ├── pages/                    # 12 route pages (lazy-loaded)
│   │   ├── routes/                   # ProtectedAdminRoute (aal2 guard)
│   │   ├── services/                 # adminApi.ts (RPC + Edge calls)
│   │   └── types/                    # admin.ts, auth.ts
│   └── tests/                        # Node unit tests for auth state & modules
├── lib/
│   ├── main.dart
│   └── src/
│       ├── app/                      # app.dart, config/, router/, shells/, theme/
│       ├── core/                     # errors/, models/, network/, services/, utils/
│       ├── shared/widgets/           # BrandLogo, RoadixAvatar, RoadixMapView, etc.
│       └── features/                 # auth, motorist_home, emergency_triage, dispatch,
│                                     # activity, profile, mechanic
├── supabase/
│   ├── functions/                    # 9 Deno Edge Functions
│   ├── migrations/                   # Additive migrations 01–15
│   └── tests/                        # Node (.test.mjs) & PostgreSQL (.sql) tests
├── docs/                             # Architecture, security, deployment, SRS & reports
│   └── archive/                      # Historical root audit & phase reports (git mv)
├── .env.example                      # Client-safe vs. server-only secret separation template
├── CONTRIBUTING.md                   # Branching, Conventional Commits & secret rules
└── README.md                         # Overview, Mermaid diagrams & status
```

---

## 3. Authentication, Authorization & Security Boundaries

- **Registered Accounts Only (Guest Login Removed):** Motorists and Mechanics authenticate with Email/Password or Google OAuth. Anonymous guest login has been removed from Flutter UI/auth/routing, rejected (`403`) in payment/media Edge Functions, and blocked fail-closed in PostgreSQL `is_active_session()` via additive **Migration 15** (`20261229000015_disable_guest_anonymous_access.sql`, pending remote deploy).
- **Authoritative Server Role & Session State:** `public.profiles` (`role`, `is_active`, `session_not_before`) is the single source of truth via `get_my_account_context()`. Client-editable `user_metadata` is never trusted for routing or permissions.
- **Admin Privilege Isolation:** Admin users cannot sign up publicly and must use `admin-web/` with verified TOTP MFA (`aal2`) enforced by `public.is_admin_mfa()`. Privileged admin Edge Functions (`admin-kyc-signed-url`, `admin-revoke-session`) restrict CORS origins via `ADMIN_WEB_ALLOWED_ORIGINS`.
- **Payment Integrity:** Online checkout (`aamarPay` primary, `SSLCommerz` legacy) never trusts client redirects or raw IPN payloads. Server-to-server verification confirms payment state before marking `transactions` and `service_requests` `completed`.
- **Theme Architecture:** `MotoristTheme` serves Motorist flows. `MechanicShell` currently retains `MechanicTheme.industrialLight` for readability on existing light-coded cards; migrating `MechanicHomeScreen` cards to `MechanicTheme.dark` (`NFR-09`) is scheduled for Phase 12.
- **Historical Context:** Earlier pre-split architecture notes are preserved in [docs/archive/ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md](archive/ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md) and [docs/archive/ROADIX_REVISED_ARCHITECTURE_AND_IMPLEMENTATION_ROADMAP.md](archive/ROADIX_REVISED_ARCHITECTURE_AND_IMPLEMENTATION_ROADMAP.md).
