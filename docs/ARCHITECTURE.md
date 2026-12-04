# ROADIX — System Architecture Specification

**Status:** Overhauled & Verified Architecture (Feature-First Flutter Client + Supabase)  
**Architecture Style:** Feature-First + App + Core + Shared  
**Target Platforms:** Android, iOS, and Flutter Web (Chrome)

---

## 1. System Context & Architecture Overview

ROADIX is a cross-platform roadside emergency assistance application backed by Supabase (PostgreSQL + PostGIS, Auth, RLS, Realtime, Edge Functions), Geoapify + MapLibre GL + OpenStreetMap Nominatim/OSRM for maps and routing, Cloudinary CDN for media, and SSLCommerz + Cash settlement.

```mermaid
graph TB
    subgraph Client["ROADIX Flutter Client (lib/src/)"]
        direction TB
        AppLayer["app/\nAppConfig, Theme (AppColors/AppTheme), GoRouter (AppRoutes, RouteGuards)"]
        CoreLayer["core/\nSupabaseService, Riverpod Providers, ErrorFormatter, CloudinaryService, GeocodingService, InvoicePdfService, NotificationsService, SSLCommerzService, Geometry/Phone Utils"]
        SharedLayer["shared/widgets/\nBrandLogo, RoadixAvatar, RoadixMapView, RoadixPressable, VehicleIllustration"]
        FeaturesLayer["features/\nauth · motorist_home · emergency_triage · dispatch · activity · profile · mechanic"]

        AppLayer --> CoreLayer
        FeaturesLayer --> CoreLayer
        FeaturesLayer --> SharedLayer
        FeaturesLayer --> AppLayer
    end

    subgraph Backend["Supabase & External Infrastructure"]
        Auth["Supabase Auth\n(Email/Password, Google OAuth, Anonymous Guest)"]
        Postgres[("PostgreSQL + PostGIS\nRLS, Triggers, Security-Definer RPCs")]
        Realtime["Supabase Realtime\n(Offers & Active Dispatch Status)"]
        Edge["Supabase Edge Functions (Deno)\ndispatch-orchestrator · sslcommerz-init · sslcommerz-ipn · cloudinary-sign"]
        Maps["Maps & Routing\nMapLibre GL + Geoapify + Nominatim + OSRM"]
        Media["Cloudinary CDN\nAvatars & Fault Evidence"]
        Pay["SSLCommerz Gateway\n(In-App WebView / Web Handoff + IPN)"]
    end

    Client -->|PostgREST & RPC| Postgres
    Client -->|GoTrue| Auth
    Client -->|WebSocket| Realtime
    Client -->|HTTPS| Edge
    Client -->|Tiles / Geocoding / Routes| Maps
    Client -->|Multipart HTTPS| Media
    Client -->|Checkout Session| Pay
```

---

## 2. Actual Directory Structure (`lib/`)

```text
lib/
├── main.dart
└── src/
    ├── app/
    │   ├── app.dart
    │   ├── config/app_config.dart
    │   ├── router/
    │   │   ├── app_router.dart
    │   │   ├── app_routes.dart
    │   │   └── route_guards.dart
    │   └── theme/
    │       ├── app_colors.dart
    │       └── app_theme.dart
    ├── core/
    │   ├── errors/error_formatter.dart
    │   ├── models/geo_point.dart
    │   ├── network/
    │   │   ├── supabase_providers.dart
    │   │   └── supabase_service.dart
    │   ├── services/
    │   │   ├── cloudinary_service.dart
    │   │   ├── geocoding_service.dart
    │   │   ├── invoice_pdf_service.dart
    │   │   ├── notifications_service.dart
    │   │   └── sslcommerz_service.dart
    │   └── utils/
    │       ├── geometry_utils.dart
    │       └── phone_utils.dart
    ├── shared/widgets/
    │   ├── brand_logo.dart
    │   ├── roadix_avatar.dart
    │   ├── roadix_map_view.dart
    │   ├── roadix_pressable.dart
    │   └── vehicle_illustration.dart
    └── features/
        ├── activity/presentation/screens/activity_screen.dart
        ├── auth/presentation/screens/
        │   ├── login_screen.dart
        │   ├── profile_setup_screen.dart
        │   └── splash_screen.dart
        ├── dispatch/presentation/
        │   ├── screens/
        │   │   ├── dispatch_screen.dart
        │   │   └── sslcommerz_checkout_screen.dart
        │   └── widgets/
        │       ├── dispatch_quotation_sheet.dart
        │       ├── dispatch_radar_view.dart
        │       ├── dispatch_review_dialog.dart
        │       └── dispatch_settlement_sheet.dart
        ├── emergency_triage/
        │   ├── application/triage_controller.dart
        │   ├── domain/models/triage_state.dart
        │   └── presentation/screens/
        │       ├── fault_details_screen.dart
        │       ├── location_confirm_screen.dart
        │       ├── location_permission_screen.dart
        │       └── vehicle_select_screen.dart
        ├── mechanic/presentation/
        │   ├── screens/mechanic_home_screen.dart
        │   └── widgets/
        │       ├── mechanic_quote_sheet.dart
        │       └── mechanic_verification_card.dart
        ├── motorist_home/presentation/
        │   ├── screens/
        │   │   ├── emergency_home_screen.dart
        │   │   └── sos_screen.dart
        │   └── widgets/
        │       ├── notifications_bottom_sheet.dart
        │       └── search_bottom_sheet.dart
        └── profile/presentation/
            ├── screens/profile_screen.dart
            └── widgets/
                ├── contact_editor_sheet.dart
                ├── edit_profile_sheet.dart
                ├── vehicle_editor_sheet.dart
                └── wallet_editor_sheet.dart
```

---

## 3. Authentication, Authorization & Security Model

- **Genuine Auth Only:** Email/Password, Google OAuth (`supabase.auth.signInWithOAuth`), and optional Supabase Anonymous Auth (`signInAnonymously()`) for Guest Dispatch. No local demo bypass or impersonation code exists.
- **Server-Backed Role Guards:** `AppRouter` (`app_router.dart`) and `SupabaseService.getUserRole()` read roles exclusively from server-protected `profiles.role` (protected by `protect_profile_privileged_columns` trigger) and server-signed `app_metadata`. Client-editable `user_metadata` is never trusted for routing or permissions.
- **Protected Routes:** `AppRoutes.publicPaths` allows only `/`, `/splash`, `/login`, and `/payment-callback`. `/sos`, `/home`, `/mechanic`, and all triage/profile/activity routes require an active Supabase session.
- **Defense-in-Depth Persistence:** All client user-owned queries filter by `auth.uid()` alongside PostgreSQL RLS policies. Mechanics must complete real KYC submission (`submit_mechanic_verification`) and receive admin approval (`is_verified = true`) before toggling On-Duty.
- **Web Compatibility:** `CloudinaryService` and `GeocodingService` use `package:http/http.dart` with explicit UTF-8 `bodyBytes` decoding (`jsonDecode(utf8.decode(...))`). `InvoicePdfService` and `SslcommerzCheckoutScreen` guard `dart:io` and WebView calls cleanly with `kIsWeb`.
