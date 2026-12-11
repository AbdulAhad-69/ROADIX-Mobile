import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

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

    // 2. Validate payload.
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return Response.json({ error: "Invalid JSON request body." }, { status: 400, headers: corsHeaders });
    }
    const targetUserId = String(body.target_user_id ?? "").trim();
    const reason = String(body.reason ?? "").trim();
    if (!UUID_REGEX.test(targetUserId)) {
      return Response.json({ error: "Valid target_user_id UUID is required." }, { status: 400, headers: corsHeaders });
    }
    if (reason.length < 3 || reason.length > 500) {
      return Response.json(
        { error: "Reason must be between 3 and 500 characters." },
        { status: 400, headers: corsHeaders },
      );
    }

    // 3. Atomically advance session_not_before, delete live auth.sessions & auth.refresh_tokens,
    //    and write an immutable REVOKE_USER_SESSION audit entry via service_role-only DB helper.
    const adminClient = createClient(supabaseUrl, serviceRoleKey);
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
        { status, headers: corsHeaders },
      );
    }

    return Response.json(result, { status: 200, headers: corsHeaders });
  } catch {
    return Response.json(
      { error: "Internal error while revoking user sessions." },
      { status: 500, headers: corsHeaders },
    );
  }
});
