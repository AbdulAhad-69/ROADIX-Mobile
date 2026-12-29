import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const PLACEHOLDER_NAMES = new Set(["roadside motorist", "guest motorist", "unknown"]);
const PLACEHOLDER_PHONES = new Set(["+8801700000000", "01700000000", "8801700000000"]);
export const GATEWAY_TIMEOUT_MS = 15_000;

export interface AamarPayInitDeps {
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

function isValidAamarPayUrl(raw: string, expectedHost: string): boolean {
  try {
    const parsed = new URL(raw);
    return parsed.protocol === "https:" && parsed.hostname.toLowerCase() === expectedHost;
  } catch {
    return false;
  }
}

function normalizeText(value: unknown): string {
  return String(value ?? "").trim();
}

function isValidCustomerName(name: string): boolean {
  return name.length >= 2 && !PLACEHOLDER_NAMES.has(name.toLowerCase());
}

function isValidCustomerEmail(email: string): boolean {
  return EMAIL_REGEX.test(email);
}

function isValidCustomerPhone(phone: string): boolean {
  const cleaned = phone.replace(/[\s()-]/g, "");
  if (PLACEHOLDER_PHONES.has(cleaned)) return false;
  const digits = cleaned.replace(/\D/g, "");
  return digits.length >= 10 && digits.length <= 15;
}

export async function handleAamarPayInit(
  req: Request,
  deps: AamarPayInitDeps = {},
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
    const storeId = getEnv("AAMARPAY_STORE_ID") ?? "";
    const signatureKey = getEnv("AAMARPAY_SIGNATURE_KEY") ?? "";
    const isSandbox = (getEnv("AAMARPAY_IS_SANDBOX") ?? "true").toLowerCase() === "true";

    if (!supabaseUrl || !anonKey || !serviceRoleKey || !storeId || !signatureKey) {
      return Response.json(
        { error: "aamarPay gateway secrets are not configured on Edge Function." },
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

    const requestId = normalizeText(body.request_id);
    const quotationId = normalizeText(body.quotation_id);
    const paymentMethod = normalizeText(body.payment_method || "aamarPay-Online").slice(0, 64) || "aamarPay-Online";
    if (!UUID_REGEX.test(requestId)) {
      return Response.json({ error: "Valid request_id UUID is required." }, { status: 400, headers: corsHeaders });
    }
    if (quotationId && !UUID_REGEX.test(quotationId)) {
      return Response.json({ error: "Invalid quotation_id UUID." }, { status: 400, headers: corsHeaders });
    }

    adminClient = createSupabaseClient(supabaseUrl, serviceRoleKey);
    const { data: sr, error: srErr } = await adminClient
      .from("service_requests")
      .select("id, motorist_id, status, request_code, breakdown_address")
      .eq("id", requestId)
      .single();
    if (srErr || !sr || sr.motorist_id !== user.id) {
      return Response.json({ error: "Service request not found or forbidden." }, { status: 403, headers: corsHeaders });
    }
    if (sr.status !== "servicing" && sr.status !== "completed") {
      return Response.json(
        { error: "Request must be in servicing or completed state for payment." },
        { status: 409, headers: corsHeaders },
      );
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

    const amount = Number(quote.total_amount);
    if (!Number.isFinite(amount) || amount <= 0) {
      return Response.json({ error: "Accepted quotation amount is invalid." }, { status: 409, headers: corsHeaders });
    }

    // Prefer authenticated Motorist profile/auth fields; accept body only to fill missing fields.
    const { data: profile } = await adminClient
      .from("profiles")
      .select("full_name, phone")
      .eq("id", user.id)
      .single();

    const profileName = normalizeText(profile?.full_name);
    const bodyName = normalizeText(body.customer_name);
    const cusName = isValidCustomerName(profileName) ? profileName : bodyName;

    const authEmail = normalizeText(user.email);
    const bodyEmail = normalizeText(body.customer_email);
    const cusEmail = isValidCustomerEmail(authEmail) ? authEmail : bodyEmail;

    const profilePhone = normalizeText(profile?.phone || user.phone);
    const bodyPhone = normalizeText(body.customer_phone);
    const cusPhone = isValidCustomerPhone(profilePhone) ? profilePhone : bodyPhone;

    const missingFields: string[] = [];
    if (!isValidCustomerName(cusName)) missingFields.push("full_name");
    if (!isValidCustomerEmail(cusEmail)) missingFields.push("email");
    if (!isValidCustomerPhone(cusPhone)) missingFields.push("phone");

    if (missingFields.length > 0) {
      return Response.json(
        {
          error: "Customer profile details are incomplete for online checkout.",
          missing_fields: missingFields,
        },
        { status: 422, headers: corsHeaders },
      );
    }

    const tranId = `RDX-AMP-${isSandbox ? "SBX" : "LIVE"}-${crypto.randomUUID().replaceAll("-", "").slice(0, 16).toUpperCase()}`;

    const { data: tx, error: txErr } = await adminClient
      .from("transactions")
      .insert({
        request_id: requestId,
        quotation_id: quote.id,
        amount,
        payment_method: paymentMethod,
        status: "pending",
        gateway_transaction_id: tranId,
        metadata: { gateway: "aamarPay", environment: isSandbox ? "sandbox" : "production" },
      })
      .select("id")
      .single();
    if (txErr || !tx?.id) {
      return Response.json({ error: "Could not create pending transaction record." }, { status: 500, headers: corsHeaders });
    }
    createdTxId = String(tx.id);

    const expectedHost = isSandbox ? "sandbox.aamarpay.com" : "secure.aamarpay.com";
    const endpoint = `https://${expectedHost}/jsonpost.php`;
    const callbackBase = `${supabaseUrl}/functions/v1/aamarpay-ipn`;

    const payload = {
      store_id: storeId,
      signature_key: signatureKey,
      tran_id: tranId,
      success_url: `${callbackBase}?callback=success&tran_id=${encodeURIComponent(tranId)}`,
      fail_url: `${callbackBase}?callback=fail&tran_id=${encodeURIComponent(tranId)}`,
      cancel_url: `${callbackBase}?callback=cancel&tran_id=${encodeURIComponent(tranId)}`,
      amount: amount.toFixed(2),
      currency: "BDT",
      desc: `ROADIX Rescue ${sr.request_code ?? requestId}`,
      cus_name: cusName,
      cus_email: cusEmail,
      cus_add1: normalizeText(sr.breakdown_address) || "Dhaka, Bangladesh",
      cus_add2: "Roadside Assistance",
      cus_city: "Dhaka",
      cus_state: "Dhaka",
      cus_postcode: "1206",
      cus_country: "Bangladesh",
      cus_phone: cusPhone,
      opt_a: requestId,
      opt_b: String(quote.id),
      type: "json",
    };

    const controller = new AbortController();
    let timedOut = false;
    const timeoutHandle = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, timeoutMs);

    let gatewayResp: Response;
    let rawGatewayBody: string;
    try {
      gatewayResp = await fetchFn(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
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

    const resultOk = gatewayJson.result === "true" || gatewayJson.result === true;
    const paymentUrl = normalizeText(gatewayJson.payment_url);
    if (!resultOk || !paymentUrl || !isValidAamarPayUrl(paymentUrl, expectedHost)) {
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
        payment_url: paymentUrl,
        amount,
        currency: "BDT",
        gateway: "aamarPay",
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
  Deno.serve((req: Request) => handleAamarPayInit(req));
}
