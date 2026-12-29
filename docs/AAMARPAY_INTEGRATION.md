# ROADIX aamarPay Sandbox Integration

> **Current Status:** **Promoted as primary online checkout option (local branch); deployed on Supabase (`v2`); live sandbox E2E verification still blocked by external provider connectivity.** Do not enable aamarPay in production or retire SSLCommerz until all 10 remaining E2E checks pass.

aamarPay is integrated alongside **SSLCommerz** and **Cash Settlement** as an audited payment option for roadside assistance rescues. All merchant credentials live strictly in **Supabase Edge Function Secrets** — never in Flutter, React, or committed files.

## 1. Architecture Flow

1. **Flutter Checkout (`DispatchSettlementSheet`):** Reads the authenticated Motorist's real profile (`full_name`, `phone`) and Auth email. If any billing detail is missing (or matches a placeholder), the UI prompts the Motorist to complete it before proceeding.
2. **`aamarpay-init` Edge Function (`verify_jwt: true`):**
   - Validates active, non-revoked, non-anonymous `motorist` session via `get_my_account_context()` (`403` if `ctx.is_anonymous === true` — pending remote Edge Function redeploy).
   - Verifies service-request ownership, `servicing`/`completed` status, no existing `completed` transaction, and an `accepted` quotation.
   - Rejects incomplete customer details (`422` + `missing_fields`) before creating any DB row.
   - Inserts a `pending` row in `public.transactions` (`RDX-AMP-SBX-...` / `RDX-AMP-LIVE-...`).
   - Calls aamarPay `jsonpost.php` with a strict **15-second timeout** (`AbortController`). Every failure marks the row `failed` and returns a secret-free `502`/`504`.
3. **Hosted Checkout WebView (`SslcommerzCheckoutScreen` with `gatewayLabel: 'aamarPay'`):** Presents only validated `https://sandbox.aamarpay.com/...` (or `https://secure.aamarpay.com/...` in live mode) URLs.
4. **`aamarpay-ipn` Edge Function (`verify_jwt: false`):**
   - Receives both aamarPay browser callbacks (`?callback=success|fail|cancel&tran_id=...`) and headless server-to-server IPN webhooks.
   - When `AAMARPAY_IPN_SECRET` is set (or `x-aamarpay-signature` is provided), verifies HMAC-SHA256 hex in constant time (`401` on failure).
   - **Never trusts redirect query params or raw IPN fields alone** — always confirms payment state with aamarPay's Search Transaction API (`api/v1/trxcheck/request.php`, 15s timeout).
   - Redirects browser callbacks back to `io.supabase.roadix://payment-callback?gateway=aamarpay&status=...&tran_id=...`.
5. **`aamarpay-verify` Edge Function (`verify_jwt: true`):**
   - Called by Flutter after checkout returns (never trusting the redirect).
   - Confirms ownership and calls `api/v1/trxcheck/request.php` server-to-server.
   - Requires `status_code === "2"`, `pay_status === "Successful"`, matching `mer_txnid`, matching `store_id`, `currency === "BDT"`, and amount tolerance `<= 0.5 BDT`.
   - Marks `public.transactions` `completed` (preserving and merging `metadata` with `pg_txnid`, `bank_trxid`, `payment_type`, `verified_via`, `verified_at`) and transitions `service_requests` `servicing -> completed`.
   - Fully idempotent on duplicate calls.
6. **Admin Financials (`admin-web/src/pages/FinancialsPage.tsx`):** Displays `aamarPay-Online`, `SSLCommerz-*`, and `Cash` transactions seamlessly through the existing `admin_list_transactions` RPC.

## 2. Official Endpoints

| Purpose | Sandbox | Live |
|---|---|---|
| Payment Initiation (`POST` JSON) | `https://sandbox.aamarpay.com/jsonpost.php` | `https://secure.aamarpay.com/jsonpost.php` |
| Search Transaction API (`GET`) | `https://sandbox.aamarpay.com/api/v1/trxcheck/request.php` | `https://secure.aamarpay.com/api/v1/trxcheck/request.php` |

## 3. Required Supabase Edge Function Secrets

Configure these in **Supabase Dashboard -> Edge Functions -> Secrets** before deploying:

| Secret Name | Sandbox Test Value (from `aamarpay.readme.io`) | Notes |
|---|---|---|
| `AAMARPAY_STORE_ID` | `aamarpaytest` | Publicly documented aamarPay sandbox store ID. |
| `AAMARPAY_SIGNATURE_KEY` | `<see aamarpay.readme.io>` | Publicly documented aamarPay sandbox signature key (never commit actual key strings). |
| `AAMARPAY_IS_SANDBOX` | `true` | Set `false` only with approved production credentials. |
| `AAMARPAY_IPN_SECRET` | *(optional random secret)* | Optional HMAC-SHA256 secret for `x-aamarpay-signature` on headless IPN calls. |

## 4. Deployment & Live Verification Status (`rgzmoqpkugpcqfryrjkj` — Phase 8.1)

**Current State:** Implementation and deployment complete; **sandbox E2E verification blocked by external provider connectivity.**

| Function | Deployed Version | Status | `verify_jwt` | Runtime / Live Probe Result |
|---|---|---|---|---|
| `aamarpay-init` | **`v2`** (`48560e98...`) | `ACTIVE` | `true` | Booted cleanly (`41 ms`); `OPTIONS 200` CORS; no-auth/bad-JWT `401`; mechanic `403`; bad UUID `400`; unowned request `403`; live call timed out at `15_000 ms` (`504` after `17,264 ms`) and marked tx `failed`. |
| `aamarpay-verify` | **`v2`** (`5bf67cff...`) | `ACTIVE` | `true` | Booted cleanly (`26 ms`); `OPTIONS 200` CORS; no-auth/bad-JWT `401`. Pre-/post-payment live verification blocked by provider outage. |
| `aamarpay-ipn` | **`v2`** (`7fc518b0...`) | `ACTIVE` | `false` | `PUT 405`; secrets confirmed active (`POST` unknown `mer_txnid=RDX-AMP-NONEXISTENT-1` returned `404 {"error":"Transaction not found."}`, replacing earlier `503`). |

All six pre-existing Edge Functions (`sslcommerz-init` v5, `sslcommerz-ipn` v3, `cloudinary-sign` v4, `dispatch-orchestrator` v3, `admin-revoke-session` v2, `admin-kyc-signed-url` v2) remain untouched in code/hashes (Supabase incremented deployed version numbers when dashboard secrets changed).

### Live Verification Results (2026-12-23 UTC / 2026-12-22 18:37–18:40 UTC)

| Check | Result | Evidence |
|---|---|---|
| Secrets active (`aamarpay-ipn`) | **PASS** | `POST mer_txnid=RDX-AMP-NONEXISTENT-1` -> **`404`** `{"error":"Transaction not found."}` |
| `aamarpay-init` authorization & validation | **PASS** | Mechanic JWT `403`, bad UUID `400`, unowned UUID `403` |
| `aamarpay-init` timeout & tx cleanup | **PASS** | `POST` on valid `req_ok` (`150.00` BDT) -> **`504`** after `17,264 ms` (`15_000 ms` `AbortController`); `transactions.status` updated to **`failed`** (`RDX-AMP-SBX-B968EBD6202C4E3D`, no orphaned `pending` row) |
| Admin Financials (`admin_list_transactions`, live `aal2` TOTP) | **PASS** | **`200`** returned 3 rows including `RDX-AMP-SBX-B968EBD6202C4E3D` (`aamarPay-Online`, `failed`, `150.00`) alongside `CASH-QAM2-101` (`Cash`, `completed`, `1850.00`) and `TXN_1795251994` (`sslcommerz`, `completed`, `900.00`) |
| Live sandbox checkout (`jsonpost.php` -> hosted checkout) | **BLOCKED (external outage)** | Both Supabase `ap-south-1` and local Windows timed out at TCP connect: `sandbox.aamarpay.com` (`103.42.4.23`) `jsonpost.php` `curl (28)` (`CONNECT=0.000s`, `12s`), `trxcheck/request.php` `curl (28)` (`CONNECT=0.000s`, `8s`), `secure.aamarpay.com/jsonpost.php` `curl (28)` (`CONNECT=0.000s`, `8s`), `https://aamarpay.com/` returned **`HTTP 500`** |
| Forged callback, IPN capture, `trxcheck` verify, duplicate IPN, cancel path | **NOT TESTED (blocked)** | Require a live `pending` sandbox session / reachable `sandbox.aamarpay.com` |
| Flutter emulator E2E (`emulator-5554`) | **NOT TESTED (blocked)** | Stopped at external gateway outage; APK was not rebuilt/reinstalled in this resumed run |

> [!WARNING]
> **End-to-end sandbox checkout is NOT complete.** Because `sandbox.aamarpay.com` (`103.42.4.23`) and `secure.aamarpay.com` are unreachable at TCP connect time while `https://aamarpay.com/` returns `HTTP 500`, live checkout, callback payload confirmation, `trxcheck` verification, duplicate-IPN idempotency, and cancel/failure tests must be re-run once aamarPay restores service. Do **not** set `AAMARPAY_IPN_SECRET` for standard sandbox testing unless aamarPay confirms a standalone webhook HMAC header contract.

### Read-Only Fail-Closed & Flutter UI Review

- **Edge Functions fail closed on unreachable provider:**
  - `aamarpay-init` (`15_000 ms` `AbortController`): marks the `pending` transaction row `failed` and returns `502`/`504`; never returns a checkout URL or marks anything `completed`.
  - `aamarpay-verify` (`15_000 ms` `AbortController`): returns `502`/`504` with `status: "pending"`; never marks a transaction or service request `completed` without `status_code === "2"` and `pay_status === "Successful"` from `api/v1/trxcheck/request.php` plus `mer_txnid`, `store_id`, `currency === "BDT"`, and amount (`<= 0.5 BDT`) checks.
  - `aamarpay-ipn` (`15_000 ms` `AbortController`): returns `502`/`504` for headless IPN or `302` with `status=pending` for browser callbacks; never trusts raw IPN body claims or redirect query params alone.
- **Flutter UI (`DispatchSettlementSheet`, `AamarPayService`):**
  - **Primary Online Checkout:** `aamarPay-Online` is now promoted as the default online checkout option in `DispatchSettlementSheet`. **SSLCommerz** remains available as a labeled **legacy / fallback** option (and **Cash Settlement** is unchanged) until live aamarPay sandbox E2E passes.
  - On timeout/error/unreachable gateway, `aamarpay-init` failure throws inside `_submitAamarPayPayment`, keeps the sheet open, resets `_isProcessing = false`, and displays a red error `SnackBar` — it never silently succeeds. `AamarPayService.verifyPayment` treats `502`/`504`/network errors as `pending` rather than `completed`.
  - **Transparency note:** Because external provider recovery is pending, the `aamarPay` `ChoiceChip` remains selectable and fails closed with a clear error message if tapped during an outage.
- **Existing SSLCommerz & Cash flows preserved:**
  - **Cash Settlement** (`confirm_cash_settlement` RPC) is untouched and unaffected by external gateway outages.
  - **SSLCommerz** (`sslcommerz-init` v5 / `sslcommerz-ipn` v3, code unchanged since Phase 7.2 `v4`) remains untouched in code and deployed state *(note Phase 7.2's separate SSLCommerz sandbox credential `502` issue, which requires dashboard credential verification independently of aamarPay)*.

### Exact Remaining E2E Tests & Outdated APK Requirement

Run these once `sandbox.aamarpay.com` is reachable again:

1. Live `aamarpay-init` returning **`200`** with `RDX-AMP-SBX-...` and `https://sandbox.aamarpay.com/...` `payment_url` (`transactions.status = 'pending'`).
2. Forged pre-payment callback (`POST aamarpay-ipn?callback=success&tran_id=<tran_ok>`) returning **`302`** to `status=failed` while leaving DB status `'pending'`.
3. Pre-payment `aamarpay-verify` returning **`202`** `status: "pending"`.
4. Real hosted sandbox checkout completion and live `function_edge_logs` capture of `aamarpay-ipn` (exact HTTP method, status, query/body contract).
5. Database confirmation that `transactions.status = 'completed'`, `metadata` holds `pg_txnid`/`payment_type`/`verified_via`/`verified_at`, and `service_requests.status = 'completed'`.
6. Post-payment `aamarpay-verify` returning **`200 { ok: true, status: "completed", idempotent: true }`** (or transitioning via `trxcheck` if IPN did not fire, then confirming `idempotent: true` on replay).
7. Duplicate `POST aamarpay-ipn` replay returning **`200 { ok: true, idempotent: true, status: "completed" }`** with zero duplicate rows.
8. Cancel/failure callback path (`GET aamarpay-ipn?callback=cancel&tran_id=<tran_fail>`) returning **`302`** `status=cancelled`, DB `transactions.status = 'failed'` (`metadata.failure_reason = 'customer_cancelled'`), `service_requests.status` still `'servicing'`, and `aamarpay-verify` returning **`200 { ok: false, status: "failed" }`**.
9. Admin Financials (`admin_list_transactions` with live `aal2` TOTP) confirming both `completed` and `failed` `aamarPay-Online` rows appear alongside `Cash` and `sslcommerz`.
10. Full Flutter WebView E2E (`Flutter -> aamarPay -> Supabase -> Flutter`) on `emulator-5554`.

> [!IMPORTANT]
> **Outdated APK Requirement:** `build/app/outputs/flutter-apk/app-debug.apk` is dated **`2026-12-11 21:05:47`**, which predates the **`2026-12-23`** Phase 8 Flutter payment edits (`dispatch_settlement_sheet.dart`, `dispatch_screen.dart`, `sslcommerz_checkout_screen.dart`, `aamarpay_service.dart`). Before executing test #10 on `emulator-5554`, rebuild and install it:
> `flutter build apk --debug; adb install -r build/app/outputs/flutter-apk/app-debug.apk`

## 5. Documented Gateway Uncertainty & Mitigation

- Official `aamarpay.readme.io` docs state IPN messages are signed, but do **not** publish a standardized HMAC header name or signing formula for standalone webhook verification.
- **Mitigation:** ROADIX never marks a payment `completed` from IPN body claims or redirect URLs. Both `aamarpay-ipn` and `aamarpay-verify` perform an authoritative server-to-server `GET` against `api/v1/trxcheck/request.php` authenticated with `store_id` and `signature_key`. In addition, optional `AAMARPAY_IPN_SECRET` (`x-aamarpay-signature`, HMAC-SHA256 hex) is supported fail-closed for proxy/webhook authentication.
## 6. SSLCommerz Retention & Retirement Gate

Do **not** delete SSLCommerz code, Edge Functions, or secrets until all 10 live aamarPay sandbox E2E tests in Section 4 pass. Once verified, retire SSLCommerz in a dedicated PR:

1. Confirm live aamarPay `aamarpay-init`, `aamarpay-ipn`, `aamarpay-verify`, duplicate replay, cancel path, and WebView E2E pass.
2. Remove SSLCommerz option chip from `DispatchSettlementSheet` and fallback paths in `dispatch_screen.dart`.
3. Remove `lib/src/core/services/sslcommerz_service.dart` (renaming `sslcommerz_checkout_screen.dart` to a gateway-neutral checkout screen if retained for aamarPay WebView).
4. Delete `supabase/functions/sslcommerz-init/` and `supabase/functions/sslcommerz-ipn/` after undeploying them from Supabase, and remove `supabase/tests/sslcommerz_init.test.mjs`.
5. Remove `SSLCOMMERZ_STORE_ID`, `SSLCOMMERZ_STORE_PASSWD`, and `SSLCOMMERZ_IS_SANDBOX` from Supabase Edge Function Secrets and [.env.example](../.env.example).
6. Preserve historical `sslcommerz` rows in `public.transactions` and Admin Web `FinancialsPage` rendering (never delete financial audit history).

*(Note: exact per-file retirement checklist from the `mobile-pay-perf` audit should be cross-checked before executing the removal PR.)*
