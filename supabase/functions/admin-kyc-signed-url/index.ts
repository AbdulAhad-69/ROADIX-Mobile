import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SIGNED_URL_TTL_SECONDS = 60;

type DocType = "nid_front" | "nid_back" | "trade_license";

const DOC_COLUMN_MAP: Record<DocType, "nid_front_url" | "nid_back_url" | "trade_license_url"> = {
  nid_front: "nid_front_url",
  nid_back: "nid_back_url",
  trade_license: "trade_license_url",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return Response.json({ error: "Method not allowed." }, { status: 405, headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return Response.json({ error: "Missing Authorization header." }, { status: 401, headers: corsHeaders });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !anonKey || !serviceRoleKey) {
      return Response.json(
        { error: "Supabase service environment is not configured." },
        { status: 503, headers: corsHeaders },
      );
    }

    // 1. Authenticate caller and verify MFA-enrolled active admin status server-side.
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) {
      return Response.json({ error: "Unauthorized session." }, { status: 401, headers: corsHeaders });
    }

    const { data: isAdminMfa, error: mfaErr } = await userClient.rpc("is_admin_mfa");
    if (mfaErr || isAdminMfa !== true) {
      return Response.json(
        { error: "MFA-verified administrator access required." },
        { status: 403, headers: corsHeaders },
      );
    }

    // 2. Validate payload. Never accept arbitrary Storage object paths from the client.
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return Response.json({ error: "Invalid JSON request body." }, { status: 400, headers: corsHeaders });
    }
    const mechanicId = String(body.mechanic_id ?? "").trim();
    const documentType = String(body.document_type ?? "").trim() as DocType;

    if (!UUID_REGEX.test(mechanicId)) {
      return Response.json({ error: "Valid mechanic_id UUID is required." }, { status: 400, headers: corsHeaders });
    }
    if (!(documentType in DOC_COLUMN_MAP)) {
      return Response.json(
        { error: "document_type must be nid_front, nid_back, or trade_license." },
        { status: 400, headers: corsHeaders },
      );
    }

    const adminClient = createClient(supabaseUrl, serviceRoleKey);
    const { data: verification, error: verErr } = await adminClient
      .from("mechanic_verifications")
      .select("profile_id, nid_front_url, nid_back_url, trade_license_url")
      .eq("profile_id", mechanicId)
      .single();

    if (verErr || !verification) {
      return Response.json(
        { error: "Mechanic verification record not found." },
        { status: 404, headers: corsHeaders },
      );
    }

    const columnName = DOC_COLUMN_MAP[documentType];
    const objectPath = String(verification[columnName] ?? "").trim();
    if (!objectPath) {
      return Response.json(
        { error: "Requested verification document is not on file." },
        { status: 404, headers: corsHeaders },
      );
    }

    if (/^https?:\/\//i.test(objectPath)) {
      return Response.json(
        { error: "Document uses a legacy external URL and has not been migrated to private Storage." },
        { status: 409, headers: corsHeaders },
      );
    }

    // Strictly enforce mechanic namespace containment and block path traversal.
    if (!objectPath.startsWith(`${mechanicId}/`) || objectPath.includes("..")) {
      return Response.json(
        { error: "Stored document path failed ownership validation." },
        { status: 403, headers: corsHeaders },
      );
    }

    const { data: signed, error: signErr } = await adminClient.storage
      .from("mechanic-verifications")
      .createSignedUrl(objectPath, SIGNED_URL_TTL_SECONDS);

    if (signErr || !signed?.signedUrl) {
      return Response.json(
        { error: "Failed to mint short-lived signed document URL." },
        { status: 500, headers: corsHeaders },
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
        { status: 500, headers: corsHeaders },
      );
    }

    return Response.json(
      {
        signed_url: signed.signedUrl,
        expires_in_seconds: SIGNED_URL_TTL_SECONDS,
        document_type: documentType,
        mechanic_id: mechanicId,
      },
      { status: 200, headers: corsHeaders },
    );
  } catch {
    return Response.json(
      { error: "Internal error while generating KYC document URL." },
      { status: 500, headers: corsHeaders },
    );
  }
});
