# Contributing to ROADIX

Thank you for contributing to ROADIX. Follow these conventions to keep the mobile app, Admin Web portal, and Supabase backend secure, minimal, and easy to review.

## Branching Strategy

| Branch Pattern | Purpose |
|---|---|
| `main` | Protected integration branch. Keep it green and releasable. |
| `feat/<short-topic>` | New features or enhancements (e.g., `feat/aamarpay-primary-checkout`). |
| `fix/<short-topic>` | Bug fixes and security hardening (e.g., `fix/admin-cors-allowlist`). |
| `docs/<short-topic>` | Documentation and CI updates only. |
| `refactor/<short-topic>` | Non-behavioral cleanups. |

Always branch from the latest `main` and open a Pull Request back into `main`. Never force-push to `main`.

## Conventional Commits

Use [Conventional Commits](https://www.conventionalcommits.org/):

```text
<type>(<optional scope>): <concise imperative summary>
```

Allowed types: `feat`, `fix`, `docs`, `refactor`, `test`, `chore`, `ci`, `perf`, `security`.

Examples:
- `feat(auth): remove anonymous guest login and enforce active accounts`
- `fix(admin-web): add SPA rewrite config and formula-safe CSV export`
- `ci: add secret hygiene scan, Flutter checks, and Admin Web build`
- `docs: archive legacy root reports and add Mermaid architecture diagrams`

## Pull Request Checks

Before opening or merging a PR, confirm the relevant checks pass locally and in `.github/workflows/ci.yml`:

```powershell
# Flutter mobile app (Motorist + Mechanic)
flutter analyze
$env:NO_PROXY='127.0.0.1,localhost'; flutter test

# Supabase Edge Functions
node --test supabase/tests/*.test.mjs

# Admin Web portal
Push-Location admin-web; npm.cmd run typecheck; npm.cmd test; npm.cmd run build; Pop-Location
```

PRs modifying `supabase/migrations/` must:
- Add a **new additive migration file** (never edit or delete historical migrations `01`–`14`).
- Include matching SQL verification tests under `supabase/tests/`.
- Preserve existing data (no destructive `DROP COLUMN`, `TRUNCATE`, or unapproved data deletes).

## Secret Safety & Security Rules

1. **Zero secrets in Git.** Never commit `.env`, keystores, `service_role` keys, `SSLCOMMERZ_STORE_PASSWD`, `CLOUDINARY_API_SECRET`, `AAMARPAY_SIGNATURE_KEY`, or private keys.
2. **Strict client vs. server separation.**
   - Client builds (`lib/`, `admin-web/src/`) receive only public keys (`EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_ANON_KEY`, `EXPO_PUBLIC_GEOAPIFY_API_KEY`, `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`).
   - All payment, media-signing, and CORS allowlist secrets belong exclusively in **Supabase Edge Function Secrets** (`supabase secrets set`).
   - Never run release Flutter builds with `--dart-define-from-file=.env` if your local `.env` contains server-only secrets.
3. **Fail-closed security.** Never weaken RLS policies, bypass `is_active_session()`, bypass `is_admin_mfa()` (`aal2` + TOTP), or trust client-side payment redirect params.
4. **Remote environment safety.** Never modify remote Supabase schema, data, or secrets from an automated script or PR without explicit authorization.
5. **Use the PR template.** Fill out `.github/pull_request_template.md` with verbatim test results and any post-merge deployment steps.
