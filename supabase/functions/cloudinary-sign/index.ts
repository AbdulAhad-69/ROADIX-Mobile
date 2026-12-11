import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

async function sha1Hex(input: string): Promise<string> {
  const data = new TextEncoder().encode(input);
  const hashBuffer = await crypto.subtle.digest("SHA-1", data);
  const hashArray = Array.from(new Uint8Array(hashBuffer));
  return hashArray.map((b) => b.toString(16).padStart(2, "0")).join("");
}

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
    const cloudName = Deno.env.get("CLOUDINARY_CLOUD_NAME") ?? "";
    const apiKey = Deno.env.get("CLOUDINARY_API_KEY") ?? "";
    const apiSecret = Deno.env.get("CLOUDINARY_API_SECRET") ?? "";

    if (!supabaseUrl || !anonKey || !cloudName || !apiKey || !apiSecret || apiKey === "Root") {
      return Response.json(
        { error: "Valid Cloudinary credentials are not configured on Edge Function." },
        { status: 503, headers: corsHeaders },
      );
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) {
      return Response.json({ error: "Unauthorized session." }, { status: 401, headers: corsHeaders });
    }

    // Validate canonical profile status & active session on the server (never trust client claims).
    const { data: ctx, error: ctxErr } = await userClient.rpc("get_my_account_context");
    if (ctxErr || !ctx || ctx.is_active !== true || ctx.session_valid !== true) {
      return Response.json(
        { error: "Account is inactive or session has been revoked." },
        { status: 403, headers: corsHeaders },
      );
    }

    const body = await req.json().catch(() => ({}));
    const rawFolder = String(body.folder ?? "roadix/uploads").trim();

    // Private KYC documents MUST NEVER be uploaded to public Cloudinary.
    if (rawFolder === "roadix/verifications" || rawFolder.startsWith("roadix/verifications/")) {
      return Response.json(
        { error: "Verification documents must be uploaded to private Supabase Storage." },
        { status: 403, headers: corsHeaders },
      );
    }

    const allowedBaseFolders = ["roadix/avatars", "roadix/faults", "roadix/uploads"];
    if (!allowedBaseFolders.includes(rawFolder)) {
      return Response.json(
        { error: "Requested upload folder is not permitted." },
        { status: 400, headers: corsHeaders },
      );
    }

    // Anonymous SOS guests may upload breakdown fault photos, but not avatars or general uploads.
    if (ctx.is_anonymous === true && rawFolder !== "roadix/faults") {
      return Response.json(
        { error: "Anonymous guest sessions may only upload breakdown fault photos." },
        { status: 403, headers: corsHeaders },
      );
    }

    // Scope uploads strictly to the authenticated caller's namespace.
    const folder = `${rawFolder}/${user.id}`;
    const timestamp = Math.floor(Date.now() / 1000).toString();
    const paramsToSign = `folder=${folder}&timestamp=${timestamp}${apiSecret}`;
    const signature = await sha1Hex(paramsToSign);

    return Response.json(
      {
        signature,
        timestamp,
        api_key: apiKey,
        cloud_name: cloudName,
        folder,
      },
      { status: 200, headers: corsHeaders },
    );
  } catch {
    return Response.json(
      { error: "Internal error while signing upload request." },
      { status: 500, headers: corsHeaders },
    );
  }
});
