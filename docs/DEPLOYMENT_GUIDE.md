# ROADIX — Build & Deployment Guide

**Status:** Active Runbook (Phase 10 Release Preparation)  
**Components:** Flutter Mobile (`android/`, `ios/`), Admin Web (`admin-web/`), Supabase (`migrations/`, `functions/`)

---

## 1. Environment Separation (Mandatory)

Follow [.env.example](../.env.example) strictly:

- **Client-safe only** (`EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_ANON_KEY`, `EXPO_PUBLIC_GEOAPIFY_API_KEY`, `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `CLOUDINARY_CLOUD_NAME`).
- **Server-only** (`AAMARPAY_*`, `SSLCOMMERZ_*`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET`, `ADMIN_WEB_ALLOWED_ORIGINS`) — configure **exclusively** via `supabase secrets set` or Supabase Dashboard → Edge Functions → Secrets.

> [!CAUTION]
> Never run a release Flutter build with `--dart-define-from-file=.env` if your developer `.env` contains server-only secrets (`SSLCOMMERZ_STORE_PASSWD`, `CLOUDINARY_API_SECRET`, `AAMARPAY_SIGNATURE_KEY`, etc.). Always build release artifacts from a dedicated **client-only** env file or CI variables.

---

## 2. Supabase Backend Deployment

> [!IMPORTANT]
> Never deploy to remote Supabase without explicit authorization. Always verify additive migrations against an isolated local PostgreSQL instance first.

1. **Apply Additive Migrations (`supabase/migrations/`):**
   - Historical migrations `01`–`14` are immutable.
   - Pending remote deployment: `20261229000015_disable_guest_anonymous_access.sql` (disables anonymous access fail-closed inside `is_active_session()` without dropping columns or deleting data).
   - Run `supabase db push` only after reviewing the target project and backing up schema state.
2. **Set Edge Function Secrets:**
   ```bash
   supabase secrets set \
     AAMARPAY_STORE_ID=<value> \
     AAMARPAY_SIGNATURE_KEY=<value> \
     AAMARPAY_IS_SANDBOX=true \
     CLOUDINARY_CLOUD_NAME=<value> \
     CLOUDINARY_API_KEY=<value> \
     CLOUDINARY_API_SECRET=<value> \
     ADMIN_WEB_ALLOWED_ORIGINS=https://admin.example.com
   ```
   - Retain `SSLCOMMERZ_STORE_ID`, `SSLCOMMERZ_STORE_PASSWD`, and `SSLCOMMERZ_IS_SANDBOX` until aamarPay live sandbox E2E passes and SSLCommerz is retired.
   - Do **not** set `AAMARPAY_IPN_SECRET` for standard sandbox testing unless aamarPay confirms a standalone HMAC header contract.
3. **Deploy Edge Functions:**
   - JWT-verified (`verify_jwt: true`, default): `aamarpay-init`, `aamarpay-verify`, `cloudinary-sign`, `dispatch-orchestrator`, `sslcommerz-init` (legacy), `admin-kyc-signed-url`, `admin-revoke-session`.
   - Public gateway callbacks (`--no-verify-jwt`): `aamarpay-ipn`, `sslcommerz-ipn` (legacy).
4. **Supabase Auth Hardening (Dashboard):**
   - Keep **Anonymous Sign-Ins** disabled (matches Migration 15).
   - Enable **Leaked Password Protection** (`HaveIBeenPwned`).
   - Confirm Google OAuth redirect URLs include `io.supabase.roadix://login-callback`.

---

## 3. Admin Web (`admin-web/`) Deployment

1. Configure build-time environment variables on your static host (Vercel / Netlify / Cloudflare Pages):
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_ANON_KEY`
2. Build command: `npm ci && npm run build` (output directory: `dist/`).
3. **SPA Deep-Route Rewrites:** Ensure `/index.html` fallback (status `200`) is active via `admin-web/vercel.json` (Vercel) or `admin-web/public/_redirects` (Netlify / Cloudflare Pages) so refreshing `/dashboard`, `/kyc`, or `/financials` never returns `404`.
4. Set `ADMIN_WEB_ALLOWED_ORIGINS` in Supabase Edge Function Secrets to the exact deployed Admin Web origin (comma-separated if multiple, no trailing slash, no `*`).

---

## 4. Flutter Mobile Build & Release Checklist

```powershell
# Debug run (client-only env file)
flutter run --dart-define-from-file=.env.client

# Release Android APK / App Bundle (after production keystore is configured)
flutter build apk --release --dart-define-from-file=.env.client
flutter build appbundle --release --dart-define-from-file=.env.client
```

### Android Checklist
- [x] Application ID configured (`com.roadix.roadix_mobile`).
- [x] Deep-link intent filters declared for `io.supabase.roadix://login-callback` and `io.supabase.roadix://payment-callback`.
- [ ] Replace `signingConfigs.getByName("debug")` on the `release` buildType in `android/app/build.gradle.kts` with a production keystore via `key.properties` / CI secrets.
- [ ] Verify permissions (`INTERNET`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`) and R8/ProGuard rules on a release build.

### iOS Checklist
- [ ] Bundle Identifier configured in Xcode (`com.roadix.roadixMobile`).
- [ ] `pod install` verified on macOS runner.
- [ ] `NSLocationWhenInUseUsageDescription` and `NSLocationAlwaysAndWhenInUseUsageDescription` set in `ios/Runner/Info.plist`.
- [ ] Distribution certificate, provisioning profile, and `io.supabase.roadix://` URL scheme verified.

---

## 5. Post-Deploy Verification

- [ ] Anonymous sign-in (`POST /auth/v1/signup {}`) rejected; `is_active_session()` returns `false` for anonymous JWTs.
- [ ] Motorist & Mechanic Email/Password + Google OAuth sign in and route to isolated shells.
- [ ] Admin Web password login routes to `/mfa-challenge`; `aal2` loads all 8 operational modules; CORS accepts only `ADMIN_WEB_ALLOWED_ORIGINS`.
- [ ] Cash settlement RPC works end-to-end; re-run all 10 aamarPay sandbox E2E tests once `sandbox.aamarpay.com` recovers.
