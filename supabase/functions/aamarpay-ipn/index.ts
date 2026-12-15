import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const TRAN_ID_REGEX = /^[A-Za-z0-9_-]{4,80}$/;
const APP_CALLBACK_BASE = "io.supabase.roadix://payment-callback";
export const GATEWAY_TIMEOUT_MS = 15_000;

export interface AamarPayIpnDeps {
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

function appRedirect(status: "success" | "failed" | "cancelled" | "pending", tranId?: string): Response {
  const params = new URLSearchParams({ gateway: "aamarpay", status });
  if (tranId) params.set("tran_id", tranId);
  return new Response(null, {
    status: 302,
    headers: { Location: `${APP_CALLBACK_BASE}?${params.toString()}` },
  });
}

function hexToBytes(hex: string): Uint8Array | null {
  const normalized = hex.trim().toLowerCase().replace(/^sha256=/, "");
  if (normalized.length === 0 || normalized.length % 2 !== 0 || !/^[0-9a-f]+$/.test(normalized)) {
    return null;
  }
  const out = new Uint8Array(normalized.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(normalized.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

export async function verifyHmacSha256Hex(
  secret: string,
  payload: string,
  providedHex: string,
): Promise<boolean> {
  const expectedBytes = hexToBytes(providedHex);
  if (!secret || !expectedBytes) return false;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(payload)),
  );
  if (sig.length !== expectedBytes.length) return false;

  let diff = 0;
  for (let i = 0; i < sig.length; i++) {
    diff |= sig[i] ^ expectedBytes[i];
  }
  return diff === 0;
}

function extractBodyFields(rawBody: string, contentType: string): Record<string, string> {
  const out: Record<string, string> = {};
  if (!rawBody) return out;
  if (contentType.includes("application/json")) {
    try {
      const parsed: unknown = JSON.parse(rawBody);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
        for (const [k, v] of Object.entries(parsed as Record<string, unknown>)) {
          if (v !== null && v !== undefined) out[k] = String(v);
        }
        return out;
      }
    } catch {
      return out;
    }
  }
  const params = new URLSearchParams(rawBody);
  for (const [k, v] of params.entries()) {
    out[k] = v;
  }
  return out;
}

export async function handleAamarPayIpn(
  req: Request,
  deps: AamarPayIpnDeps = {},
): Promise<Response> {
  if (req.method !== "POST" && req.method !== "GET") {
    return Response.json({ error: "Method not allowed." }, { status: 405 });
  }

  const createSupabaseClient = deps.createSupabaseClient ?? createClient;
  const fetchFn = deps.fetchFn ?? fetch;
  const getEnv = deps.getEnv ?? ((key: string) => Deno.env.get(key));
  const timeoutMs = deps.timeoutMs ?? GATEWAY_TIMEOUT_MS;

  try {
    const reqUrl = new URL(req.url);
    const rawCallback = (reqUrl.searchParams.get("callback") ?? "").trim().toLowerCase();
    const callbackMode =
      rawCallback === "success" || rawCallback === "fail" || rawCallback === "cancel"
        ? rawCallback
        : null;

    const rawBody = req.method === "POST" ? await req.text() : "";
    const contentType = (req.headers.get("content-type") ?? "").toLowerCase();
    const bodyFields = extractBodyFields(rawBody, contentType);

    const supabaseUrl = getEnv("SUPABASE_URL") ?? "";
    const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const storeId = getEnv("AAMARPAY_STORE_ID") ?? "";
    const signatureKey = getEnv("AAMARPAY_SIGNATURE_KEY") ?? "";
    const ipnSecret = getEnv("AAMARPAY_IPN_SECRET") ?? "";
    const isSandbox = (getEnv("AAMARPAY_IS_SANDBOX") ?? "true").toLowerCase() === "true";

    if (!supabaseUrl || !serviceRoleKey || !storeId || !signatureKey) {
      return callbackMode
        ? appRedirect("failed")
        : Response.json({ error: "aamarPay server configuration missing." }, { status: 503 });
    }

    // Fail-closed optional HMAC verification for headless IPN requests or whenever signature header is sent.
    const providedSig = (req.headers.get("x-aamarpay-signature") ?? "").trim();
    const shouldVerifyHmac = providedSig !== "" || (ipnSecret !== "" && !callbackMode);
    if (shouldVerifyHmac) {
      const okSig = ipnSecret !== "" && (await verifyHmacSha256Hex(ipnSecret, rawBody, providedSig));
      if (!okSig) {
        return Response.json({ error: "Invalid IPN signature." }, { status: 401 });
      }
    }

    const tranId = (
      bodyFields.mer_txnid ??
      bodyFields.tran_id ??
      reqUrl.searchParams.get("tran_id") ??
      ""
    ).trim();

    if (!TRAN_ID_REGEX.test(tranId)) {
      return callbackMode
        ? appRedirect("failed")
        : Response.json({ error: "Missing or invalid transaction ID." }, { status: 400 });
    }

    const adminClient = createSupabaseClient(supabaseUrl, serviceRoleKey);
    const { data: tx, error: txErr } = await adminClient
      .from("transactions")
      .select("id, request_id, amount, status, metadata")
      .eq("gateway_transaction_id", tranId)
      .single();

    if (txErr || !tx) {
      return callbackMode
        ? appRedirect("failed", tranId)
        : Response.json({ error: "Transaction not found." }, { status: 404 });
    }

    // Idempotent fast-path: never revert or duplicate a completed transaction.
    if (tx.status === "completed") {
      return callbackMode
        ? appRedirect("success", tranId)
        : Response.json({ ok: true, idempotent: true, status: "completed", transaction_id: tx.id });
    }

    if (tx.status === "refunded") {
      return callbackMode
        ? appRedirect("failed", tranId)
        : Response.json({ ok: false, idempotent: true, status: "refunded", transaction_id: tx.id });
    }

    // NEVER trust redirect query params or raw IPN body fields alone — always verify via trxcheck.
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
    let rawVerifyBody: string;
    try {
      gatewayResp = await fetchFn(verifyUrl, {
        method: "GET",
        signal: controller.signal,
      });
      rawVerifyBody = await gatewayResp.text();
    } catch (err) {
      if (callbackMode) return appRedirect("pending", tranId);
      if (timedOut || isTimeoutError(err)) {
        return Response.json({ error: "Gateway verification timed out." }, { status: 504 });
      }
      return Response.json({ error: "Unable to reach gateway verification API." }, { status: 502 });
    } finally {
      clearTimeout(timeoutHandle);
    }

    if (!gatewayResp.ok) {
      return callbackMode
        ? appRedirect("pending", tranId)
        : Response.json({ error: "Gateway verification API returned an error." }, { status: 502 });
    }

    let trx: Record<string, unknown> | null = null;
    try {
      const parsed: unknown = JSON.parse(rawVerifyBody);
      if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
        trx = parsed as Record<string, unknown>;
      }
    } catch {
      trx = null;
    }

    if (!trx) {
      return callbackMode
        ? appRedirect("pending", tranId)
        : Response.json({ error: "Invalid response from gateway verification API." }, { status: 502 });
    }

    const statusCode = String(trx.status_code ?? "").trim();
    const payStatus = String(trx.pay_status ?? "").trim().toLowerCase();
    const nowIso = new Date().toISOString();

    if (statusCode === "2" && payStatus === "successful") {
      const { data: otherSettled } = await adminClient
        .from("transactions")
        .select("id")
        .eq("request_id", tx.request_id)
        .eq("status", "completed")
        .limit(1);
      if (otherSettled && otherSettled.length > 0 && otherSettled[0].id !== tx.id) {
        return callbackMode
          ? appRedirect("failed", tranId)
          : Response.json({ error: "Service request already settled by another transaction." }, { status: 409 });
      }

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
              verified_via: "aamarpay_ipn_trxcheck",
              mismatch_detected: true,
              checked_at: nowIso,
            }),
          })
          .eq("id", tx.id)
          .eq("status", "pending");

        return callbackMode
          ? appRedirect("failed", tranId)
          : Response.json({ error: "Validation mismatch." }, { status: 400 });
      }

      await adminClient
        .from("transactions")
        .update({
          status: "completed",
          metadata: mergeMetadata(tx.metadata, {
            gateway: "aamarPay",
            verified_via: "aamarpay_ipn_trxcheck",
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

      return callbackMode
        ? appRedirect("success", tranId)
        : Response.json({ ok: true, status: "completed", transaction_id: tx.id });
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
            verified_via: "aamarpay_ipn_trxcheck",
            status_code: statusCode,
            pay_status: String(trx.pay_status ?? ""),
            checked_at: nowIso,
          }),
        })
        .eq("id", tx.id)
        .eq("status", "pending");

      return callbackMode
        ? appRedirect("failed", tranId)
        : Response.json({ ok: false, status: "failed" });
    }

    // Explicit fail/cancel callback with unpaid transaction marks pending row failed.
    if (callbackMode === "cancel" || callbackMode === "fail") {
      await adminClient
        .from("transactions")
        .update({
          status: "failed",
          metadata: mergeMetadata(tx.metadata, {
            gateway: "aamarPay",
            verified_via: "aamarpay_ipn_trxcheck",
            failure_reason: callbackMode === "cancel" ? "customer_cancelled" : "gateway_failed",
            status_code: statusCode || "unpaid",
            checked_at: nowIso,
          }),
        })
        .eq("id", tx.id)
        .eq("status", "pending");

      return appRedirect(callbackMode === "cancel" ? "cancelled" : "failed", tranId);
    }

    // Forged/premature success callback or unverified headless IPN: never mark completed.
    return callbackMode
      ? appRedirect("failed", tranId)
      : Response.json({ error: "Transaction is not confirmed as successful." }, { status: 400 });
  } catch {
    return Response.json({ error: "Internal error while processing IPN." }, { status: 500 });
  }
}

if (typeof Deno !== "undefined") {
  Deno.serve((req: Request) => handleAamarPayIpn(req));
}
