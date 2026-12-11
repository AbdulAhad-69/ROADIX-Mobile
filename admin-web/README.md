# ROADIX Administration (`admin-web/`)

Independent React + TypeScript + Vite web application for ROADIX platform administrators, backed by the shared ROADIX Supabase infrastructure.

## Security Boundaries
- **No public administrator registration.** Admin accounts are provisioned strictly through a controlled server-side process.
- **No `service_role` key in browser code.** Only `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` are used client-side.
- **Fail-closed Phase 1 foundation.** Protected admin routes remain locked until Phase 2 (`is_admin_mfa()`, `get_my_account_context()`, Admin RPCs) and Phase 6 (Admin login + mandatory TOTP MFA `aal2`) are implemented.

## Commands
```bash
npm install
npm run typecheck
npm run build
npm run dev
```
