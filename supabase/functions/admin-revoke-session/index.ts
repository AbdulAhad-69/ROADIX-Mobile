import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

export const DEFAULT_DEV_ALLOWED_ORIGINS = [
  "http://localhost:5173",
  "http://127.0.0.1:5173",
] as const;

const CORS_ALLOW_HEADERS = "authorization, x-client-info, apikey, content-type";
const CORS_ALLOW_METHODS = "POST, OPTIONS";
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export interface AdminCorsResult {
  allowed: boolean;
  headers: Record<string, string>;
}

export interface AdminEdgeDeps {
  createSupabaseClient?: typeof createClient;
  getEnv?: (key: string) => string | undefined;
}

function normalizeOrigin(value: string): string | null {
  const trimmed = value.trim().replace(/\/+$/, "");
  if (!trimmed || trimmed === "*") return null;
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") return null;
    if (parsed.origin !== trimmed) return null;
    return parsed.origin;
  } catch {
    return null;
  }
}

/**
 * Resolve the allowed Admin Web origin allowlist from `ADMIN_WEB_ALLOWED_ORIGINS`.
 * - When unset or blank: defaults to safe local Vite dev origins only (never `*`).
 * - When configured: strictly parses explicit http/https origins; wildcard `*`
 *   and malformed entries are dropped so misconfiguration fails closed.
 */
export function parseAllowedOrigins(raw?: string | null): string[] {
  if (raw === undefined || raw === null || raw.trim() === "") {
    return [...DEFAULT_DEV_ALLOWED_ORIGINS];
  }
  const origins = new Set<string>();
  for (const entry of raw.split(",")) {
    const normalized = normalizeOrigin(entry);
    if (normalized) origins.add(normalized);
  }
  return [...origins];
}

export function buildCorsHeaders(
  req: Request,
  rawAllowedOrigins?: string | null,
): AdminCorsResult {
  const headers: Record<string, string> = {
    "Vary": "Origin",
    "Access-Control-Allow-Headers": CORS_ALLOW_HEADERS,
    "Access-Control-Allow-Methods": CORS_ALLOW_METHODS,
  };

  const originHeader = req.headers.get("Origin");
  if (!originHeader || originHeader.trim() === "") {
    return { allowed: true, headers };
  }

  const requestOrigin = normalizeOrigin(originHeader);
  const allowlist = parseAllowedOrigins(rawAllowedOrigins);
  if (!requestOrigin || !allowlist.includes(requestOrigin)) {
    return { allowed: false, headers };
  }

  headers["Access-Control-Allow-Origin"] = requestOrigin;
  return { allowed: true, headers };
}

export async function handleAdminRevokeSession(
  req: Request,
  deps: AdminEdgeDeps = {},
): Promise<Response> {
  const getEnv = deps.getEnv ?? ((key: string) => Deno.env.get(key));
  const createSupabaseClient = deps.createSupabaseClient ?? createClient;
  const cors = buildCorsHeaders(req, getEnv("ADMIN_WEB_ALLOWED_ORIGINS"));

  if (!cors.allowed) {
    return Response.json(
      { error: "Origin not allowed." },
      { status: 403, headers: cors.headers },
    );
  }
  if (req.method === "OPTIONS") {
    return new Response("ok", { status: 200, headers: cors.headers });
  }
  if (req.method !== "POST") {
    return Response.json({ error: "Method not allowed." }, { status: 405, headers: cors.headers });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return Response.json({ error: "Missing Authorization header." }, { status: 401, headers: cors.headers });
    }

    const supabaseUrl = getEnv("SUPABASE_URL") ?? "";
    const anonKey = getEnv("SUPABASE_ANON_KEY") ?? "";
    const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return Response.json(
        { error: "Supabase service environment is not configured." },
        { status: 503, headers: cors.headers },
      );
    }

    // 1. Authenticate caller and verify MFA-enrolled active admin status server-side.
    const userClient = createSupabaseClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) {
      return Response.json({ error: "Unauthorized session." }, { status: 401, headers: cors.headers });
    }

    const { data: isAdminMfa, error: mfaErr } = await userClient.rpc("is_admin_mfa");
    if (mfaErr || isAdminMfa !== true) {
      return Response.json(
        { error: "MFA-verified administrator access required." },
        { status: 403, headers: cors.headers },
      );
    }

    // 2. Validate payload.
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return Response.json({ error: "Invalid JSON request body." }, { status: 400, headers: cors.headers });
    }
    const targetUserId = String(body.target_user_id ?? "").trim();
    const reason = String(body.reason ?? "").trim();
    if (!UUID_REGEX.test(targetUserId)) {
      return Response.json({ error: "Valid target_user_id UUID is required." }, { status: 400, headers: cors.headers });
    }
    if (reason.length < 3 || reason.length > 500) {
      return Response.json(
        { error: "Reason must be between 3 and 500 characters." },
        { status: 400, headers: cors.headers },
      );
    }

    // 3. Atomically advance session_not_before, delete live auth.sessions & auth.refresh_tokens,
    //    and write an immutable REVOKE_USER_SESSION audit entry via service_role-only DB helper.
    const adminClient = createSupabaseClient(supabaseUrl, serviceRoleKey);
    const { data: result, error: revokeErr } = await adminClient.rpc(
      "_internal_revoke_user_sessions",
      {
        p_admin_id: user.id,
        p_target_user_id: targetUserId,
        p_reason: reason,
      },
    );

    if (revokeErr || !result) {
      const status = revokeErr?.message?.includes("not found") ? 404 : 500;
      return Response.json(
        { error: status === 404 ? "Target user profile not found." : "Failed to revoke user sessions." },
        { status, headers: cors.headers },
      );
    }

    return Response.json(result, { status: 200, headers: cors.headers });
  } catch {
    return Response.json(
      { error: "Internal error while revoking user sessions." },
      { status: 500, headers: cors.headers },
    );
  }
}

if (typeof Deno !== "undefined") {
  Deno.serve((req: Request) => handleAdminRevokeSession(req));
}
