import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

export const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TRAN_ID_REGEX = /^[A-Za-z0-9_-]{4,80}$/;
export const GATEWAY_TIMEOUT_MS = 15_000;

export interface AamarPayVerifyDeps {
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

function mergeMetadata(
  existing: unknown,
  patch: Record<string, unknown>,
): Record<string, unknown> {
  const base =
    existing !== null && typeof existing === "object" && !Array.isArray(existing)
      ? (existing as Record<string, unknown>)
      : {};
  return { ...base, ...patch };
}

export async function handleAamarPayVerify(
  req: Request,
  deps: AamarPayVerifyDeps = {},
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
        { error: "Only motorist accounts may verify rescue payments." },
        { status: 403, headers: corsHeaders },
      );
    }

    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") {
      return Response.json({ error: "Invalid JSON request body." }, { status: 400, headers: corsHeaders });
    }

    const requestId = String(body.request_id ?? "").trim();
    const tranId = String(body.gateway_transaction_id ?? "").trim();
    if (!UUID_REGEX.test(requestId)) {
      return Response.json({ error: "Valid request_id UUID is required." }, { status: 400, headers: corsHeaders });
    }
    if (!TRAN_ID_REGEX.test(tranId)) {
      return Response.json({ error: "Valid gateway_transaction_id is required." }, { status: 400, headers: corsHeaders });
    }

    const adminClient = createSupabaseClient(supabaseUrl, serviceRoleKey);
    const { data: tx, error: txErr } = await adminClient
      .from("transactions")
      .select("id, request_id, amount, status, gateway_transaction_id, metadata")
      .eq("gateway_transaction_id", tranId)
      .single();
    if (txErr || !tx) {
      return Response.json({ error: "Transaction not found." }, { status: 404, headers: corsHeaders });
    }
    if (tx.request_id !== requestId) {
      return Response.json({ error: "Transaction does not belong to this service request." }, { status: 403, headers: corsHeaders });
    }

    const { data: sr, error: srErr } = await adminClient
      .from("service_requests")
      .select("id, motorist_id, status")
      .eq("id", requestId)
      .single();
    if (srErr || !sr || sr.motorist_id !== user.id) {
      return Response.json({ error: "Service request not found or forbidden." }, { status: 403, headers: corsHeaders });
    }

    // Idempotent fast-path for already verified transactions.
    if (tx.status === "completed") {
      return Response.json(
        {
          ok: true,
          status: "completed",
          idempotent: true,
          transaction_id: tx.id,
          gateway_transaction_id: tranId,
          amount: Number(tx.amount),
          currency: "BDT",
        },
        { status: 200, headers: corsHeaders },
      );
    }

    if (tx.status === "failed" || tx.status === "refunded") {
      return Response.json(
        {
          ok: false,
          status: tx.status,
          transaction_id: tx.id,
          gateway_transaction_id: tranId,
          message: "Transaction is already closed and cannot be confirmed.",
        },
        { status: 200, headers: corsHeaders },
      );
    }

    const { data: otherSettled } = await adminClient
      .from("transactions")
      .select("id")
      .eq("request_id", requestId)
      .eq("status", "completed")
      .limit(1);
    if (otherSettled && otherSettled.length > 0 && otherSettled[0].id !== tx.id) {
      return Response.json(
        { error: "Service request has already been settled by another transaction." },
        { status: 409, headers: corsHeaders },
      );
    }

    // Authoritative server-to-server check via aamarPay Search Transaction API.
    const host = isSandbox ? "sandbox.aamarpay.com" : "secure.aamarpay.com";
    const verifyUrl =
      `https://${host}/api/v1/trxcheck/request.php` +
      `?request_id=${encodeURIComponent(tranId)}` +
      `&store_id=${encodeURIComponent(storeId)}` +
      `&signature_key=${encodeURIComponent(signatureKey)}` +
      `&type=json`;

    const controller = new AbortController();
    let timedOut = false;
    const timeoutHandle = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, timeoutMs);

    let gatewayResp: Response;
    let rawBody: string;
    try {
      gatewayResp = await fetchFn(verifyUrl, {
        method: "GET",
        signal: controller.signal,
      });
      rawBody = await gatewayResp.text();
    } catch (err) {
      if (timedOut || isTimeoutError(err)) {
        return Response.json(
          { error: "Payment verification timed out. Please retry shortly.", status: "pending" },
          { status: 504, headers: corsHeaders },
        );
      }
      return Response.json(
        { error: "Unable to reach payment verification service. Please retry shortly.", status: "pending" },
        { status: 502, headers: corsHeaders },
      );
    } finally {
      clearTimeout(timeoutHandle);
    }

    if (!gatewayResp.ok) {
      return Response.json(
        { error: "Payment verification service returned an unexpected error.", status: "pending" },
        { status: 502, headers: corsHeaders },
      );
    }

    let trx: Record<string, unknown> | null = null;
    try {
      const parsed: unknown = JSON.parse(rawBody);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
        trx = parsed as Record<string, unknown>;
      }
    } catch {
      trx = null;
    }

    if (!trx) {
      return Response.json(
        { error: "Payment verification service returned an invalid response.", status: "pending" },
        { status: 502, headers: corsHeaders },
      );
    }

    const statusCode = String(trx.status_code ?? "").trim();
    const payStatus = String(trx.pay_status ?? "").trim().toLowerCase();
    const nowIso = new Date().toISOString();

    if (statusCode === "0") {
      return Response.json(
        {
          ok: false,
          status: "pending",
          transaction_id: tx.id,
          gateway_transaction_id: tranId,
          message: "Payment is still awaiting gateway confirmation.",
        },
        { status: 202, headers: corsHeaders },
      );
    }

    if (
      statusCode === "3" ||
      statusCode === "7" ||
      payStatus === "failed" ||
      payStatus === "expired"
    ) {
      await adminClient
        .from("transactions")
        .update({
          status: "failed",
          metadata: mergeMetadata(tx.metadata, {
            gateway: "aamarPay",
            verified_via: "aamarpay_verify_trxcheck",
            status_code: statusCode,
            pay_status: String(trx.pay_status ?? ""),
            checked_at: nowIso,
          }),
        })
        .eq("id", tx.id)
        .eq("status", "pending");

      return Response.json(
        {
          ok: false,
          status: "failed",
          transaction_id: tx.id,
          gateway_transaction_id: tranId,
          message: "Payment was not completed at aamarPay.",
        },
        { status: 200, headers: corsHeaders },
      );
    }

    if (statusCode === "2" && payStatus === "successful") {
      const merTxnId = String(trx.mer_txnid ?? "").trim();
      const returnedStore = String(trx.store_id ?? trx.merchant_id ?? "").trim();
      const currency = String(trx.currency_merchant ?? trx.currency ?? "").trim().toUpperCase();
      const paidAmount = Number(trx.amount_original ?? trx.amount);

      const hasMismatch =
        merTxnId !== tranId ||
        (returnedStore !== "" && returnedStore !== storeId) ||
        currency !== "BDT" ||
        !Number.isFinite(paidAmount) ||
        Math.abs(paidAmount - Number(tx.amount)) > 0.5;

      if (hasMismatch) {
        await adminClient
          .from("transactions")
          .update({
            status: "failed",
            metadata: mergeMetadata(tx.metadata, {
              gateway: "aamarPay",
              verified_via: "aamarpay_verify_trxcheck",
              mismatch_detected: true,
              checked_at: nowIso,
            }),
          })
          .eq("id", tx.id)
          .eq("status", "pending");

        return Response.json(
          { ok: false, status: "failed", error: "Payment verification mismatch." },
          { status: 400, headers: corsHeaders },
        );
      }

      await adminClient
        .from("transactions")
        .update({
          status: "completed",
          metadata: mergeMetadata(tx.metadata, {
            gateway: "aamarPay",
            verified_via: "aamarpay_verify_trxcheck",
            pg_txnid: String(trx.pg_txnid ?? ""),
            bank_trxid: String(trx.bank_trxid ?? ""),
            payment_type: String(trx.payment_type ?? ""),
            card_type: String(trx.card_type ?? trx.payment_processor ?? ""),
            status_code: statusCode,
            pay_status: String(trx.pay_status ?? "Successful"),
            verified_at: nowIso,
          }),
        })
        .eq("id", tx.id)
        .eq("status", "pending");

      await adminClient
        .from("service_requests")
        .update({ status: "completed", completed_at: nowIso })
        .eq("id", tx.request_id)
        .eq("status", "servicing");

      return Response.json(
        {
          ok: true,
          status: "completed",
          idempotent: false,
          transaction_id: tx.id,
          gateway_transaction_id: tranId,
          amount: Number(tx.amount),
          currency: "BDT",
        },
        { status: 200, headers: corsHeaders },
      );
    }

    // Unrecognized / "Invalid" / not-found gateway payload: never mark completed.
    return Response.json(
      { error: "Unable to confirm transaction status with payment gateway.", status: "pending" },
      { status: 502, headers: corsHeaders },
    );
  } catch {
    return Response.json(
      { error: "Internal error while verifying payment." },
      { status: 500, headers: corsHeaders },
    );
  }
}

if (typeof Deno !== "undefined") {
  Deno.serve((req: Request) => handleAamarPayVerify(req));
}
