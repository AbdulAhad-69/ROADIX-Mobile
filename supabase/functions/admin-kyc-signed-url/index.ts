import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

export const DEFAULT_DEV_ALLOWED_ORIGINS = [
  "http://localhost:5173",
  "http://127.0.0.1:5173",
] as const;

const CORS_ALLOW_HEADERS = "authorization, x-client-info, apikey, content-type";
const CORS_ALLOW_METHODS = "POST, OPTIONS";
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SIGNED_URL_TTL_SECONDS = 60;

type DocType = "nid_front" | "nid_back" | "trade_license";

const DOC_COLUMN_MAP: Record<DocType, "nid_front_url" | "nid_back_url" | "trade_license_url"> = {
  nid_front: "nid_front_url",
  nid_back: "nid_back_url",
  trade_license: "trade_license_url",
};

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

export async function handleAdminKycSignedUrl(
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

    // 2. Validate payload. Never accept arbitrary Storage object paths from the client.
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return Response.json({ error: "Invalid JSON request body." }, { status: 400, headers: cors.headers });
    }
    const mechanicId = String(body.mechanic_id ?? "").trim();
    const documentType = String(body.document_type ?? "").trim() as DocType;

    if (!UUID_REGEX.test(mechanicId)) {
      return Response.json({ error: "Valid mechanic_id UUID is required." }, { status: 400, headers: cors.headers });
    }
    if (!(documentType in DOC_COLUMN_MAP)) {
      return Response.json(
        { error: "document_type must be nid_front, nid_back, or trade_license." },
        { status: 400, headers: cors.headers },
      );
    }

    const adminClient = createSupabaseClient(supabaseUrl, serviceRoleKey);
    const { data: verification, error: verErr } = await adminClient
      .from("mechanic_verifications")
      .select("profile_id, nid_front_url, nid_back_url, trade_license_url")
      .eq("profile_id", mechanicId)
      .single();

    if (verErr || !verification) {
      return Response.json(
        { error: "Mechanic verification record not found." },
        { status: 404, headers: cors.headers },
      );
    }

    const columnName = DOC_COLUMN_MAP[documentType];
    const objectPath = String(verification[columnName] ?? "").trim();
    if (!objectPath) {
      return Response.json(
        { error: "Requested verification document is not on file." },
        { status: 404, headers: cors.headers },
      );
    }

    if (/^https?:\/\//i.test(objectPath)) {
      return Response.json(
        { error: "Document uses a legacy external URL and has not been migrated to private Storage." },
        { status: 409, headers: cors.headers },
      );
    }

    // Strictly enforce mechanic namespace containment and block path traversal.
    if (!objectPath.startsWith(`${mechanicId}/`) || objectPath.includes("..")) {
      return Response.json(
        { error: "Stored document path failed ownership validation." },
        { status: 403, headers: cors.headers },
      );
    }

    const { data: signed, error: signErr } = await adminClient.storage
      .from("mechanic-verifications")
      .createSignedUrl(objectPath, SIGNED_URL_TTL_SECONDS);

    if (signErr || !signed?.signedUrl) {
      return Response.json(
        { error: "Failed to mint short-lived signed document URL." },
        { status: 500, headers: cors.headers },
      );
    }

    // 3. Audit every admin KYC document access without logging the signed URL token.
    // Fail closed if auditing fails so sensitive KYC documents cannot be viewed unaudited.
    const { error: auditErr } = await adminClient.from("admin_audit_logs").insert({
      admin_id: user.id,
      action: "KYC_DOCUMENT_VIEWED",
      target_entity: "mechanic_verifications",
      target_id: mechanicId,
      payload: {
        document_type: documentType,
        expires_in_seconds: SIGNED_URL_TTL_SECONDS,
      },
    });
    if (auditErr) {
      return Response.json(
        { error: "Failed to record mandatory KYC access audit log." },
        { status: 500, headers: cors.headers },
      );
    }

    return Response.json(
      {
        signed_url: signed.signedUrl,
        expires_in_seconds: SIGNED_URL_TTL_SECONDS,
        document_type: documentType,
        mechanic_id: mechanicId,
      },
      { status: 200, headers: cors.headers },
    );
  } catch {
    return Response.json(
      { error: "Internal error while generating KYC document URL." },
      { status: 500, headers: cors.headers },
    );
  }
}

if (typeof Deno !== "undefined") {
  Deno.serve((req: Request) => handleAdminKycSignedUrl(req));
}
