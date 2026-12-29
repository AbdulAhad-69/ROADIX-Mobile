# ROADIX — Security Model & Authorization Policy

**Status:** Active Security Baseline (Post-Migration 13 + Additive Migration 15)  
**Standard:** Zero-Trust Client, Fail-Closed Server Authorization, Strict PostgreSQL RLS, Server-Verified Payments

---

## 1. Authentication & Identity Architecture

ROADIX no longer allows anonymous guest sign-in. Every mobile user authenticates with a registered **Motorist** or **Mechanic** account, and every administrator authenticates in the independent `admin-web/` portal with mandatory TOTP MFA (`aal2`).

```mermaid
flowchart TD
    User([User]) --> App{Surface}

    App -->|Mobile App| AuthMethod{Email/Password or Google OAuth}
    AuthMethod --> Role{profiles.role}
    Role -->|motorist| MotoristShell[Motorist Shell\nis_active = true, non-anonymous]
    Role -->|mechanic| MechGate{KYC Verified?}
    MechGate -->|No| MechOnboard[Mechanic Shell\nKYC Submission Only]
    MechGate -->|Yes| MechDuty[Mechanic Shell\nEligible for On-Duty Dispatch]
    Role -->|suspended / anonymous / admin| Blocked[Fail-Closed: /account-status\nNo Mobile Access]

    App -->|Admin Web| AdminAuth[Email/Password -> aal1]
    AdminAuth --> TOTP[Verified TOTP Factor -> aal2]
    TOTP --> AdminGate{"is_admin_mfa()"}
    AdminGate -->|True| AdminConsole[Operations Portal\n8 Live RPC Modules]
    AdminGate -->|False| Denied[403 / Redirect to Login or MFA]
```

### 1.1 Single Source of Truth (`public.profiles`)
- `public.profiles` (`role`, `is_active`, `session_not_before`) is the **sole authoritative source** of account role and active status (Migration 13).
- Client-editable `user_metadata` and JWT `app_metadata` short-circuits are never trusted for privilege checks.
- Column-level grants + `trg_protect_profile_privileged_fields` block authenticated clients from modifying `role`, `is_active`, or `session_not_before`.

### 1.2 Live Session & Revocation (`public.is_active_session()`)
- Fails closed on missing/malformed JWT `iat`, missing/malformed `session_id`, deleted or expired `auth.sessions` rows, `profiles.is_active = FALSE`, or sessions issued before `profiles.session_not_before`.
- **Guest / Anonymous Removal (Migration 15, pending remote deploy):** `20261229000015_disable_guest_anonymous_access.sql` adds an explicit `public.is_anonymous_user()` denial so anonymous sessions always return `FALSE` from `is_active_session()`, blocking all anonymous RPCs and RLS mutations without dropping historical columns or deleting data.
- `AuthAccountContext` and `route_guards.dart` also fail closed on anonymous sessions (`canAccessMobileExperience == false -> /account-status`), and `cloudinary-sign`, `aamarpay-init`, `aamarpay-verify`, and `sslcommerz-init` return `HTTP 403` when `ctx.is_anonymous === true`.

### 1.3 Administrator MFA Enforcement (`public.is_admin_mfa()`)
- Requires ALL of: active non-anonymous `profiles.role = 'admin'`, live non-revoked session (`is_active_session()`), JWT `aal = 'aal2'`, JWT `amr` containing `totp`, and a live verified `totp` factor in `auth.mfa_factors`.
- No public Admin signup exists anywhere in Flutter or `admin-web/`.
- All Admin RPCs enforce `is_admin_mfa()` and write immutable entries to `public.admin_audit_logs`.

### 1.4 Field Mechanic Vetting Gate
- Mechanics start with `is_verified = FALSE` and cannot toggle on-duty or receive dispatch offers until an MFA-verified Admin approves their KYC (`review_mechanic_verification`).
- KYC files (`NID`, trade license) are stored in the private `mechanic-verifications` Supabase Storage bucket and accessed exclusively via short-lived signed URLs issued by `admin-kyc-signed-url`.

---

## 2. Database, Storage & Edge Function Hardening

- **RLS on All Public Tables:** Every table under `public` enforces Row Level Security with participant- or owner-scoped policies.
- **State Machine Integrity:** `check_service_request_mutation()` (`SECURITY INVOKER`) prevents skipping quotation approval (`diagnosing -> servicing` requires an `accepted` quotation) and validates allowed transitions.
- **Pinned `search_path`:** Core `SECURITY DEFINER` RPCs pin `search_path` to prevent object-shadowing attacks.
- **CORS Allowlisting on Admin Edge Functions:** `admin-kyc-signed-url` and `admin-revoke-session` enforce `ADMIN_WEB_ALLOWED_ORIGINS` (comma-separated origin allowlist; never emit `*` when configured).
- **CSV Formula-Injection Defense:** `admin-web/` CSV exports (`FinancialsPage`, `AuditLogsPage`) use RFC-4180 quoting and prefix leading `=`, `+`, `-`, `@` with `'`.
- **Payment Verification (Fail Closed):**
  - Neither `aamarpay-ipn` nor `aamarpay-verify` trusts browser redirect query params or raw IPN fields.
  - Both confirm transaction status server-to-server against aamarPay `api/v1/trxcheck/request.php` (15s timeout), checking `status_code === "2"`, `pay_status === "Successful"`, `mer_txnid`, `store_id`, `currency === "BDT"`, and amount tolerance `<= 0.5 BDT`.
  - Optional `AAMARPAY_IPN_SECRET` verifies `x-aamarpay-signature` via constant-time HMAC-SHA256 hex comparison.
  - Legacy `sslcommerz-init` / `sslcommerz-ipn` remain active and reject anonymous sessions until retired post-aamarPay E2E.

---

## 3. Secret Hygiene & CI Enforcement

- Zero real secrets committed to Git; [.env.example](../.env.example) strictly separates client-safe keys from server-only Supabase Edge Function Secrets.
- `.github/workflows/ci.yml` fails PRs if any tracked `.env` file exists or if `lib/` or `admin-web/src/` references `service_role`, `SUPABASE_SERVICE_ROLE_KEY`, `SSLCOMMERZ_STORE_PASSWD`, `CLOUDINARY_API_SECRET`, `AAMARPAY_SIGNATURE_KEY`, or private keys.
- Historical pre-Migration 13/15 review snapshots are archived in [docs/archive/ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md](archive/ROADIX_PHASE_0_6_READINESS_AND_SECURITY_REVIEW.md).

---

## 4. Known Open Security Items

- **Remote deploy pending:** Migration 15 and updated Edge Functions (`403` on anonymous, strict Admin CORS) must be deployed to `rgzmoqpkugpcqfryrjkj`.
- **Supabase Auth:** Enable **Leaked Password Protection** (`HaveIBeenPwned`) in Dashboard.
- **Android signing:** Replace debug keystore on `release` buildType with a production upload keystore.
- **Post-completion GPS privacy (`NFR-05`):** Consider a sanitized mechanic job-history RPC that omits exact motorist GPS coordinates once `status = 'completed'`.
