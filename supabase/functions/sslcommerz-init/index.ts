import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const GATEWAY_TIMEOUT_MS = 15_000;

export interface SslcommerzInitDeps {
  createSupabaseClient?: typeof createClient;
  fetchFn?: typeof fetch;
  getEnv?: (key: string) => string | undefined;
  timeoutMs?: number;
}

function isTimeoutError(err: unknown): boolean {
  if (!err || typeof err !== "object") return false;
  const name = "name" in err ? String((err as { name?: unknown }).name ?? "") : "";
  return name === "TimeoutError" || name === "AbortError";
}

function isValidHttpsUrl(raw: string): boolean {
  try {
    const parsed = new URL(raw);
    return parsed.protocol === "https:";
  } catch {
    return false;
  }
}

export async function handleSslcommerzInit(
  req: Request,
  deps: SslcommerzInitDeps = {},
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return Response.json({ error: "Method not allowed." }, { status: 405, headers: corsHeaders });
  }

  const createSupabaseClient = deps.createSupabaseClient ?? createClient;
  const fetchFn = deps.fetchFn ?? fetch;
  const getEnv = deps.getEnv ?? ((key: string) => Deno.env.get(key));
  const timeoutMs = deps.timeoutMs ?? GATEWAY_TIMEOUT_MS;

  let adminClient: ReturnType<typeof createClient> | null = null;
  let createdTxId: string | null = null;
  let txMarkedFailed = false;

  const markTransactionFailed = async (): Promise<void> => {
    if (!adminClient || !createdTxId || txMarkedFailed) return;
    txMarkedFailed = true;
    try {
      await adminClient
        .from("transactions")
        .update({ status: "failed" })
        .eq("id", createdTxId)
        .eq("status", "pending");
    } catch {
      // Best-effort cleanup; never expose internal errors or mask gateway status.
    }
  };

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return Response.json({ error: "Missing Authorization header." }, { status: 401, headers: corsHeaders });
    }

    const supabaseUrl = getEnv("SUPABASE_URL") ?? "";
    const anonKey = getEnv("SUPABASE_ANON_KEY") ?? "";
    const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const storeId = getEnv("SSLCOMMERZ_STORE_ID") ?? "";
    const storePasswd = getEnv("SSLCOMMERZ_STORE_PASSWD") ?? "";
    const isSandbox = (getEnv("SSLCOMMERZ_IS_SANDBOX") ?? "true").toLowerCase() === "true";

    if (!supabaseUrl || !anonKey || !serviceRoleKey || !storeId || !storePasswd) {
      return Response.json(
        { error: "SSLCommerz gateway secrets are not configured on Edge Function." },
        { status: 503, headers: corsHeaders },
      );
    }

    const userClient = createSupabaseClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: userError } = await userClient.auth.getUser();
    if (userError || !user) {
      return Response.json({ error: "Unauthorized session." }, { status: 401, headers: corsHeaders });
    }

    // Server-side canonical account status, role, and active-session enforcement.
    const { data: ctx, error: ctxErr } = await userClient.rpc("get_my_account_context");
    if (ctxErr || !ctx || ctx.is_active !== true || ctx.session_valid !== true) {
      return Response.json(
        { error: "Account is inactive or session has been revoked." },
        { status: 403, headers: corsHeaders },
      );
    }
    if (ctx.is_anonymous === true) {
      return Response.json(
        { error: "Anonymous guest sessions are disabled. Please sign in with a registered account." },
        { status: 403, headers: corsHeaders },
      );
    }
    if (ctx.role !== "motorist") {
      return Response.json(
        { error: "Only motorist accounts may initiate rescue payments." },
        { status: 403, headers: corsHeaders },
      );
    }

    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return Response.json({ error: "Invalid JSON request body." }, { status: 400, headers: corsHeaders });
    }
    const requestId = String(body.request_id ?? "").trim();
    const quotationId = String(body.quotation_id ?? "").trim();
    const paymentMethod = String(body.payment_method ?? "SSLCommerz-Online").trim().slice(0, 64) || "SSLCommerz-Online";
    if (!UUID_REGEX.test(requestId)) {
      return Response.json({ error: "Valid request_id UUID is required." }, { status: 400, headers: corsHeaders });
    }
    if (quotationId && !UUID_REGEX.test(quotationId)) {
      return Response.json({ error: "Invalid quotation_id UUID." }, { status: 400, headers: corsHeaders });
    }

    adminClient = createSupabaseClient(supabaseUrl, serviceRoleKey);
    const { data: sr, error: srErr } = await adminClient
      .from("service_requests")
      .select("id, motorist_id, status, request_code")
      .eq("id", requestId)
      .single();
    if (srErr || !sr || sr.motorist_id !== user.id) {
      return Response.json({ error: "Service request not found or forbidden." }, { status: 403, headers: corsHeaders });
    }
    if (sr.status !== "servicing" && sr.status !== "completed") {
      return Response.json({ error: "Request must be in servicing or completed state for payment." }, { status: 409, headers: corsHeaders });
    }

    // Prevent duplicate payment initiation after completed settlement.
    const { data: existingPaid } = await adminClient
      .from("transactions")
      .select("id")
      .eq("request_id", requestId)
      .eq("status", "completed")
      .limit(1);
    if (existingPaid && existingPaid.length > 0) {
      return Response.json(
        { error: "Service request has already been settled." },
        { status: 409, headers: corsHeaders },
      );
    }

    const quoteQuery = adminClient
      .from("quotations")
      .select("id, total_amount, status")
      .eq("request_id", requestId)
      .eq("status", "accepted");
    const { data: quote, error: qErr } = quotationId
      ? await quoteQuery.eq("id", quotationId).single()
      : await quoteQuery.order("created_at", { ascending: false }).limit(1).single();
    if (qErr || !quote) {
      return Response.json({ error: "Accepted quotation not found." }, { status: 404, headers: corsHeaders });
    }

    const { data: profile } = await adminClient
      .from("profiles")
      .select("full_name, phone")
      .eq("id", user.id)
      .single();

    const tranId = `RDX-${isSandbox ? "SBX" : "LIVE"}-${crypto.randomUUID().replaceAll("-", "").slice(0, 16).toUpperCase()}`;
    const amount = Number(quote.total_amount);
    if (!Number.isFinite(amount) || amount <= 0) {
      return Response.json({ error: "Accepted quotation amount is invalid." }, { status: 409, headers: corsHeaders });
    }

    const { data: tx, error: txErr } = await adminClient
      .from("transactions")
      .insert({
        request_id: requestId,
        quotation_id: quote.id,
        amount,
        payment_method: paymentMethod,
        status: "pending",
        gateway_transaction_id: tranId,
        metadata: { gateway: "SSLCommerz", environment: isSandbox ? "sandbox" : "production" },
      })
      .select("id")
      .single();
    if (txErr || !tx?.id) {
      return Response.json({ error: "Could not create pending transaction record." }, { status: 500, headers: corsHeaders });
    }
    createdTxId = String(tx.id);

    const ipnUrl = `${supabaseUrl}/functions/v1/sslcommerz-ipn`;
    const sessionUrl = isSandbox
      ? "https://sandbox.sslcommerz.com/gwprocess/v4/api.php"
      : "https://securepay.sslcommerz.com/gwprocess/v4/api.php";

    const form = new URLSearchParams({
      store_id: storeId,
      store_passwd: storePasswd,
      total_amount: amount.toFixed(2),
      currency: "BDT",
      tran_id: tranId,
      success_url: "io.supabase.roadix://payment-callback?status=success&tran_id=" + encodeURIComponent(tranId),
      fail_url: "io.supabase.roadix://payment-callback?status=failed&tran_id=" + encodeURIComponent(tranId),
      cancel_url: "io.supabase.roadix://payment-callback?status=cancelled&tran_id=" + encodeURIComponent(tranId),
      ipn_url: ipnUrl,
      cus_name: profile?.full_name || "Roadside Motorist",
      cus_email: user.email || "motorist@roadix.app",
      cus_phone: profile?.phone || user.phone || "+8801700000000",
      cus_add1: "Dhaka, Bangladesh",
      cus_city: "Dhaka",
      cus_country: "Bangladesh",
      shipping_method: "NO",
      product_name: `ROADIX Rescue ${sr.request_code ?? requestId}`,
      product_category: "Automotive Rescue",
      product_profile: "general",
    });

    // Enforce a strict 15-second timeout across both gateway connection and body read.
    const controller = new AbortController();
    let timedOut = false;
    const timeoutHandle = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, timeoutMs);

    let gatewayResp: Response;
    let rawGatewayBody: string;
    try {
      gatewayResp = await fetchFn(sessionUrl, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: form.toString(),
        signal: controller.signal,
      });
      rawGatewayBody = await gatewayResp.text();
    } catch (gatewayErr) {
      await markTransactionFailed();
      if (timedOut || isTimeoutError(gatewayErr)) {
        return Response.json(
          { error: "Payment gateway timed out. Please try again shortly." },
          { status: 504, headers: corsHeaders },
        );
      }
      return Response.json(
        { error: "Unable to reach payment gateway. Please try again shortly." },
        { status: 502, headers: corsHeaders },
      );
    } finally {
      clearTimeout(timeoutHandle);
    }

    if (!gatewayResp.ok) {
      await markTransactionFailed();
      return Response.json(
        { error: "Payment gateway returned an unexpected error. Please try again shortly." },
        { status: 502, headers: corsHeaders },
      );
    }

    let gatewayJson: Record<string, unknown> | null = null;
    try {
      const parsed: unknown = JSON.parse(rawGatewayBody);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
        gatewayJson = parsed as Record<string, unknown>;
      }
    } catch {
      gatewayJson = null;
    }

    if (!gatewayJson) {
      await markTransactionFailed();
      return Response.json(
        { error: "Payment gateway returned an invalid response. Please try again shortly." },
        { status: 502, headers: corsHeaders },
      );
    }

    const gatewayStatus = String(gatewayJson.status ?? "");
    const gatewayPageUrl = String(gatewayJson.GatewayPageURL ?? "").trim();
    if (gatewayStatus !== "SUCCESS" || !gatewayPageUrl || !isValidHttpsUrl(gatewayPageUrl)) {
      await markTransactionFailed();
      return Response.json(
        { error: "Payment gateway declined the payment initialization request." },
        { status: 502, headers: corsHeaders },
      );
    }

    return Response.json(
      {
        transaction_id: createdTxId,
        gateway_transaction_id: tranId,
        session_key: String(gatewayJson.sessionkey ?? ""),
        gateway_page_url: gatewayPageUrl,
        amount,
        currency: "BDT",
      },
      { status: 200, headers: corsHeaders },
    );
  } catch {
    await markTransactionFailed();
    return Response.json(
      { error: "Internal error while initiating payment session." },
      { status: 500, headers: corsHeaders },
    );
  }
}

if (typeof Deno !== "undefined") {
  Deno.serve((req: Request) => handleSslcommerzInit(req));
}
