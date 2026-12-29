## Summary

<!-- Briefly describe what this PR changes and why. -->

- **Type:** `feat` | `fix` | `docs` | `refactor` | `test` | `chore` | `ci`
- **Scope / Area:** `mobile` | `admin-web` | `supabase` | `payments` | `docs` | `ci`
- **Related Issue / SRS Req:** <!-- e.g., FR-M08, NFR-01, #123 -->

## Changes Made

- 

## Verification Evidence

Check every command you actually ran locally (leave unchecked if not applicable and note why):

- [ ] `flutter analyze` (0 issues)
- [ ] `NO_PROXY='127.0.0.1,localhost' flutter test`
- [ ] `node --test supabase/tests/*.test.mjs`
- [ ] `admin-web`: `npm run typecheck && npm test && npm run build`
- [ ] Database migrations / SQL tests verified against an isolated local Postgres instance (if `supabase/migrations/` changed)

## Security & Secret Safety Checklist

- [ ] No `.env`, API secrets, `service_role` keys, `SSLCOMMERZ_STORE_PASSWD`, `CLOUDINARY_API_SECRET`, `AAMARPAY_SIGNATURE_KEY`, or private keys added to source, tests, docs, or client bundles.
- [ ] No destructive database changes (dropped columns, truncated data, altered historical migrations `01`–`14`).
- [ ] No remote Supabase data, secrets, or schema modified without explicit authorization.
- [ ] RLS policies, `is_active_session()`, `is_admin_mfa()`, and payment verification fail closed on errors.

## Docs & Deployment Notes

- [ ] Documentation updated (`README.md`, `docs/`, `.env.example`) if contracts, env vars, or workflows changed.
- [ ] Remote deploy steps noted (if any migration, Edge Function, or Supabase Secret must be applied after merge):
