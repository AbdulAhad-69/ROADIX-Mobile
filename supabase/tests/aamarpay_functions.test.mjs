import assert from "node:assert/strict";
import crypto from "node:crypto";
import { registerHooks } from "node:module";
import test from "node:test";

// Intercept Deno JSR specifiers so Node executes the real Edge Function handlers directly.
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (
      specifier === "jsr:@supabase/functions-js/edge-runtime.d.ts" ||
      specifier === "jsr:@supabase/supabase-js@2"
    ) {
      return {
        url: `data:text/javascript,export function createClient(){throw new Error("inject mock");}`,
        shortCircuit: true,
      };
    }
    return nextResolve(specifier, context);
  },
});

const {
  GATEWAY_TIMEOUT_MS: INIT_TIMEOUT_MS,
  handleAamarPayInit,
} = await import("../functions/aamarpay-init/index.ts");
const {
  GATEWAY_TIMEOUT_MS: VERIFY_TIMEOUT_MS,
  handleAamarPayVerify,
} = await import("../functions/aamarpay-verify/index.ts");
const {
  GATEWAY_TIMEOUT_MS: IPN_TIMEOUT_MS,
  handleAamarPayIpn,
  verifyHmacSha256Hex,
} = await import("../functions/aamarpay-ipn/index.ts");

const MOTORIST_ID = "11111111-1111-4111-8111-111111111111";
const OTHER_USER_ID = "22222222-2222-4222-8222-222222222222";
const REQUEST_ID = "33333333-3333-4333-8333-333333333333";
const QUOTATION_ID = "44444444-4444-4444-8444-444444444444";
const TRAN_ID = "RDX-AMP-SBX-1234567890ABCDEF";

const TEST_SECRETS = {
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_ANON_KEY: "test-anon-key-secret",
  SUPABASE_SERVICE_ROLE_KEY: "test-service-role-secret-value",
  AAMARPAY_STORE_ID: "unit_test_store_id",
  AAMARPAY_SIGNATURE_KEY: "unit_test_signature_key_never_leak",
  AAMARPAY_IS_SANDBOX: "true",
  AAMARPAY_IPN_SECRET: "unit_test_ipn_hmac_secret",
};

function assertNoSecretsLeaked(text) {
  for (const val of [
    TEST_SECRETS.SUPABASE_SERVICE_ROLE_KEY,
    TEST_SECRETS.AAMARPAY_STORE_ID,
    TEST_SECRETS.AAMARPAY_SIGNATURE_KEY,
    TEST_SECRETS.AAMARPAY_IPN_SECRET,
    TEST_SECRETS.SUPABASE_ANON_KEY,
  ]) {
    assert.equal(text.includes(val), false, `Response leaked secret: ${val}`);
  }
}

function hmacHex(secret, body) {
  return crypto.createHmac("sha256", secret).update(body).digest("hex");
}

function createHarness(overrides = {}) {
  const db = {
    user:
      overrides.user !== undefined
        ? overrides.user
        : {
            id: MOTORIST_ID,
            email: "driver@roadix.test",
            phone: "+8801711223344",
          },
    userError: overrides.userError ?? null,
    accountContext:
      overrides.accountContext !== undefined
        ? overrides.accountContext
        : { role: "motorist", is_active: true, session_valid: true, is_anonymous: false },
    accountContextError: overrides.accountContextError ?? null,
    serviceRequest:
      overrides.serviceRequest !== undefined
        ? overrides.serviceRequest
        : {
            id: REQUEST_ID,
            motorist_id: MOTORIST_ID,
            status: "servicing",
            request_code: "RDX-20261223-AMP1",
            breakdown_address: "Banani Road 11, Dhaka",
          },
    quotation:
      overrides.quotation !== undefined
        ? overrides.quotation
        : { id: QUOTATION_ID, total_amount: 1250, status: "accepted" },
    profile:
      overrides.profile !== undefined
        ? overrides.profile
        : { full_name: "Tanvir Ahmed", phone: "+8801711223344" },
    transactions: overrides.transactions ? overrides.transactions.map((t) => ({ ...t })) : [],
  };

  let txSeq = db.transactions.length;

  const createSupabaseClient = (_url, key) => {
    if (key === TEST_SECRETS.SUPABASE_ANON_KEY) {
      return {
        auth: {
          async getUser() {
            return { data: { user: db.user }, error: db.userError };
          },
        },
        async rpc(fnName) {
          assert.equal(fnName, "get_my_account_context");
          return { data: db.accountContext, error: db.accountContextError };
        },
      };
    }

    assert.equal(key, TEST_SECRETS.SUPABASE_SERVICE_ROLE_KEY);
    return {
      from(table) {
        const filters = [];
        const builder = {
          select() {
            return builder;
          },
          eq(col, val) {
            filters.push({ col, val });
            return builder;
          },
          order() {
            return builder;
          },
          limit() {
            if (table === "transactions") {
              const rows = db.transactions.filter((t) =>
                filters.every((f) => t[f.col] === f.val),
              );
              return Promise.resolve({ data: rows, error: null });
            }
            return builder;
          },
          async single() {
            if (table === "service_requests") {
              const idVal = filters.find((f) => f.col === "id")?.val;
              if (!db.serviceRequest || db.serviceRequest.id !== idVal) {
                return { data: null, error: { message: "not found" } };
              }
              return { data: db.serviceRequest, error: null };
            }
            if (table === "quotations") {
              if (!db.quotation) {
                return { data: null, error: { message: "not found" } };
              }
              const idVal = filters.find((f) => f.col === "id")?.val;
              if (idVal && db.quotation.id !== idVal) {
                return { data: null, error: { message: "not found" } };
              }
              return { data: db.quotation, error: null };
            }
            if (table === "profiles") {
              return { data: db.profile, error: null };
            }
            if (table === "transactions") {
              const found = db.transactions.find((t) =>
                filters.every((f) => t[f.col] === f.val),
              );
              if (!found) {
                return { data: null, error: { message: "not found" } };
              }
              return { data: found, error: null };
            }
            throw new Error(`Unexpected single() on ${table}`);
          },
          insert(payload) {
            assert.equal(table, "transactions");
            const id = `tx-${++txSeq}`;
            db.transactions.push({ id, ...payload });
            return {
              select() {
                return {
                  async single() {
                    return { data: { id }, error: null };
                  },
                };
              },
            };
          },
          update(patch) {
            const updFilters = [];
            const updBuilder = {
              eq(col, val) {
                updFilters.push({ col, val });
                return updBuilder;
              },
              then(resolve, reject) {
                if (table === "transactions") {
                  for (const tx of db.transactions) {
                    if (updFilters.every((f) => tx[f.col] === f.val)) {
                      Object.assign(tx, patch);
                    }
                  }
                } else if (table === "service_requests") {
                  if (
                    db.serviceRequest &&
                    updFilters.every((f) => db.serviceRequest[f.col] === f.val)
                  ) {
                    Object.assign(db.serviceRequest, patch);
                  }
                }
                return Promise.resolve({ data: null, error: null }).then(resolve, reject);
              },
            };
            return updBuilder;
          },
        };
        return builder;
      },
    };
  };

  const env = { ...TEST_SECRETS, ...(overrides.env ?? {}) };
  const deps = {
    createSupabaseClient,
    getEnv: (k) => env[k],
    timeoutMs: overrides.timeoutMs ?? 50,
    fetchFn:
      overrides.fetchFn ??
      (async () => {
        throw new Error("fetchFn should not have been called");
      }),
  };

  return { db, deps };
}

function makePendingTx(overrides = {}) {
  return {
    id: "tx-1",
    request_id: REQUEST_ID,
    quotation_id: QUOTATION_ID,
    amount: 1250,
    payment_method: "aamarPay-Online",
    status: "pending",
    gateway_transaction_id: TRAN_ID,
    metadata: { gateway: "aamarPay", environment: "sandbox" },
    ...overrides,
  };
}

function makeInitReq(body = { request_id: REQUEST_ID, quotation_id: QUOTATION_ID }, opts = {}) {
  const headers = new Headers(
    opts.headers ?? { Authorization: "Bearer valid.jwt", "Content-Type": "application/json" },
  );
  return new Request("https://example.supabase.co/functions/v1/aamarpay-init", {
    method: opts.method ?? "POST",
    headers,
    body: opts.method === "OPTIONS" || opts.method === "GET" ? undefined : JSON.stringify(body),
  });
}

function makeVerifyReq(
  body = { request_id: REQUEST_ID, gateway_transaction_id: TRAN_ID },
  opts = {},
) {
  const headers = new Headers(
    opts.headers ?? { Authorization: "Bearer valid.jwt", "Content-Type": "application/json" },
  );
  return new Request("https://example.supabase.co/functions/v1/aamarpay-verify", {
    method: opts.method ?? "POST",
    headers,
    body: opts.method === "OPTIONS" || opts.method === "GET" ? undefined : JSON.stringify(body),
  });
}

function trxSuccessPayload(overrides = {}) {
  return {
    pg_txnid: "AAM1732200000999",
    mer_txnid: TRAN_ID,
    store_id: TEST_SECRETS.AAMARPAY_STORE_ID,
    currency: "BDT",
    currency_merchant: "BDT",
    amount: "1250.00",
    amount_original: "1250.00",
    pay_status: "Successful",
    status_code: "2",
    bank_trxid: "BKASH-998877",
    payment_type: "bKash-bKash",
    card_type: "bKash",
    ...overrides,
  };
}

test("All three aamarPay Edge Functions default to 15-second timeout", () => {
  assert.equal(INIT_TIMEOUT_MS, 15_000);
  assert.equal(VERIFY_TIMEOUT_MS, 15_000);
  assert.equal(IPN_TIMEOUT_MS, 15_000);
});

test("aamarpay-init enforces auth, role, ownership, duplicate-payment, and profile validation", async () => {
  // CORS OPTIONS & GET 405
  {
    const { deps } = createHarness();
    assert.equal((await handleAamarPayInit(makeInitReq(undefined, { method: "OPTIONS" }), deps)).status, 200);
    assert.equal((await handleAamarPayInit(makeInitReq(undefined, { method: "GET" }), deps)).status, 405);
  }
  // Missing auth -> 401
  {
    const { db, deps } = createHarness();
    assert.equal((await handleAamarPayInit(makeInitReq(undefined, { headers: {} }), deps)).status, 401);
    assert.equal(db.transactions.length, 0);
  }
  // Revoked session -> 403
  {
    const { db, deps } = createHarness({
      accountContext: { role: "motorist", is_active: true, session_valid: false },
    });
    assert.equal((await handleAamarPayInit(makeInitReq(), deps)).status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Anonymous guest session -> 403
  {
    const { db, deps } = createHarness({
      accountContext: { role: "motorist", is_active: true, session_valid: true, is_anonymous: true },
    });
    assert.equal((await handleAamarPayInit(makeInitReq(), deps)).status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Mechanic role -> 403
  {
    const { db, deps } = createHarness({
      accountContext: { role: "mechanic", is_active: true, session_valid: true },
    });
    assert.equal((await handleAamarPayInit(makeInitReq(), deps)).status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Unowned service request -> 403
  {
    const { db, deps } = createHarness({
      serviceRequest: { id: REQUEST_ID, motorist_id: OTHER_USER_ID, status: "servicing" },
    });
    assert.equal((await handleAamarPayInit(makeInitReq(), deps)).status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Already settled -> 409
  {
    const { db, deps } = createHarness({
      transactions: [makePendingTx({ status: "completed" })],
    });
    assert.equal((await handleAamarPayInit(makeInitReq(), deps)).status, 409);
    assert.equal(db.transactions.length, 1);
  }
  // Missing motorist profile details -> 422 with missing_fields and 0 transactions
  {
    const { db, deps } = createHarness({
      user: { id: MOTORIST_ID, email: "", phone: "" },
      profile: { full_name: "Roadside Motorist", phone: "+8801700000000" },
    });
    const res = await handleAamarPayInit(makeInitReq(), deps);
    const json = await res.json();
    assert.equal(res.status, 422);
    assert.deepEqual(json.missing_fields, ["full_name", "email", "phone"]);
    assert.equal(db.transactions.length, 0);
  }
});

test("aamarpay-init succeeds with valid profile, sends jsonpost.php payload, and never leaks secrets", async () => {
  let sentUrl = "";
  let sentBody = null;

  const { db, deps } = createHarness({
    fetchFn: async (url, init) => {
      sentUrl = String(url);
      sentBody = JSON.parse(String(init.body));
      assert.ok(init.signal instanceof AbortSignal);
      return new Response(
        JSON.stringify({
          result: "true",
          payment_url: "https://sandbox.aamarpay.com/paynow.php?track=AAM123",
        }),
        { status: 200 },
      );
    },
  });

  const res = await handleAamarPayInit(makeInitReq(), deps);
  const raw = await res.text();
  assert.equal(res.status, 200);
  assertNoSecretsLeaked(raw);
  const json = JSON.parse(raw);

  assert.equal(json.gateway, "aamarPay");
  assert.equal(json.gateway_transaction_id.startsWith("RDX-AMP-SBX-"), true);
  assert.equal(json.payment_url, "https://sandbox.aamarpay.com/paynow.php?track=AAM123");
  assert.equal(json.amount, 1250);
  assert.equal(json.currency, "BDT");

  assert.equal(sentUrl, "https://sandbox.aamarpay.com/jsonpost.php");
  assert.equal(sentBody.type, "json");
  assert.equal(sentBody.amount, "1250.00");
  assert.equal(sentBody.cus_name, "Tanvir Ahmed");
  assert.equal(sentBody.cus_email, "driver@roadix.test");
  assert.equal(sentBody.cus_phone, "+8801711223344");
  assert.equal(sentBody.success_url.startsWith("https://example.supabase.co/functions/v1/aamarpay-ipn?callback=success"), true);
  assert.equal(db.transactions.length, 1);
  assert.equal(db.transactions[0].status, "pending");
});

test("aamarpay-init marks transaction failed on timeout, network error, bad JSON, declined result, or foreign payment_url", async () => {
  // Timeout -> 504
  {
    const { db, deps } = createHarness({
      timeoutMs: 25,
      fetchFn: (_url, init) =>
        new Promise((_resolve, reject) => {
          init.signal.addEventListener("abort", () => {
            const e = new Error("aborted");
            e.name = "AbortError";
            reject(e);
          });
        }),
    });
    const res = await handleAamarPayInit(makeInitReq(), deps);
    const raw = await res.text();
    assert.equal(res.status, 504);
    assertNoSecretsLeaked(raw);
    assert.equal(db.transactions[0].status, "failed");
  }
  // Network failure -> 502
  {
    const { db, deps } = createHarness({
      fetchFn: async () => {
        throw new Error(`ECONNRESET ${TEST_SECRETS.AAMARPAY_SIGNATURE_KEY}`);
      },
    });
    const res = await handleAamarPayInit(makeInitReq(), deps);
    const raw = await res.text();
    assert.equal(res.status, 502);
    assertNoSecretsLeaked(raw);
    assert.equal(db.transactions[0].status, "failed");
  }
  // Malformed JSON, declined result, and untrusted payment_url host -> 502
  for (const badBody of [
    "<html>down</html>",
    "{bad",
    JSON.stringify({ result: "false", payment_url: "" }),
    JSON.stringify({ result: "true", payment_url: "https://evil.example/pay" }),
    JSON.stringify({ result: "true", payment_url: "http://sandbox.aamarpay.com/pay" }),
  ]) {
    const { db, deps } = createHarness({
      fetchFn: async () => new Response(badBody, { status: 200 }),
    });
    const res = await handleAamarPayInit(makeInitReq(), deps);
    assert.equal(res.status, 502);
    assert.equal(db.transactions[0].status, "failed");
  }
});

test("aamarpay-verify confirms successful payment, is idempotent, and handles pending -> retry -> completed", async () => {
  let gatewayCalls = 0;
  let gatewayMode = "pending";
  const { db, deps } = createHarness({
    transactions: [makePendingTx()],
    fetchFn: async (url) => {
      gatewayCalls++;
      assert.equal(String(url).includes("/api/v1/trxcheck/request.php"), true);
      if (gatewayMode === "pending") {
        return new Response(JSON.stringify({ status_code: "0", pay_status: "Initiated", mer_txnid: TRAN_ID }), { status: 200 });
      }
      return new Response(JSON.stringify(trxSuccessPayload()), { status: 200 });
    },
  });

  // Pending -> 202, stays pending
  const r1 = await handleAamarPayVerify(makeVerifyReq(), deps);
  assert.equal(r1.status, 202);
  assert.equal(db.transactions[0].status, "pending");
  assert.equal(db.serviceRequest.status, "servicing");

  // Retry after settlement -> 200 completed
  gatewayMode = "paid";
  const r2 = await handleAamarPayVerify(makeVerifyReq(), deps);
  const raw2 = await r2.text();
  assert.equal(r2.status, 200);
  assertNoSecretsLeaked(raw2);
  assert.equal(JSON.parse(raw2).status, "completed");
  assert.equal(db.transactions[0].status, "completed");
  assert.equal(db.transactions[0].metadata.verified_via, "aamarpay_verify_trxcheck");
  assert.equal(db.transactions[0].metadata.pg_txnid, "AAM1732200000999");
  assert.equal(db.serviceRequest.status, "completed");
  assert.equal(gatewayCalls, 2);

  // Duplicate verification call -> idempotent 200 without hitting gateway again
  const r3 = await handleAamarPayVerify(makeVerifyReq(), deps);
  assert.equal(r3.status, 200);
  assert.equal((await r3.json()).idempotent, true);
  assert.equal(gatewayCalls, 2);
});

test("aamarpay-verify rejects failed/expired/mismatched payments and preserves pending on timeout", async () => {
  // Failed (7) and Expired (3)
  for (const statusCode of ["7", "3"]) {
    const { db, deps } = createHarness({
      transactions: [makePendingTx()],
      fetchFn: async () =>
        new Response(JSON.stringify({ status_code: statusCode, pay_status: statusCode === "7" ? "Failed" : "Expired" }), { status: 200 }),
    });
    const res = await handleAamarPayVerify(makeVerifyReq(), deps);
    assert.equal(res.status, 200);
    assert.equal((await res.json()).status, "failed");
    assert.equal(db.transactions[0].status, "failed");
    assert.equal(db.serviceRequest.status, "servicing");
  }

  // Mismatches (amount, mer_txnid, store_id, currency) -> 400 failed
  for (const patch of [
    { amount_original: "100.00", amount: "100.00" },
    { mer_txnid: "OTHER-TXN-ID" },
    { store_id: "wrong_store" },
    { currency_merchant: "USD", currency: "USD" },
  ]) {
    const { db, deps } = createHarness({
      transactions: [makePendingTx()],
      fetchFn: async () => new Response(JSON.stringify(trxSuccessPayload(patch)), { status: 200 }),
    });
    const res = await handleAamarPayVerify(makeVerifyReq(), deps);
    assert.equal(res.status, 400);
    assert.equal(db.transactions[0].status, "failed");
    assert.equal(db.transactions[0].metadata.mismatch_detected, true);
    assert.equal(db.serviceRequest.status, "servicing");
  }

  // Timeout -> 504, leaves tx pending so caller can retry
  {
    const { db, deps } = createHarness({
      timeoutMs: 25,
      transactions: [makePendingTx()],
      fetchFn: (_url, init) =>
        new Promise((_resolve, reject) => {
          init.signal.addEventListener("abort", () => {
            const e = new Error("aborted");
            e.name = "AbortError";
            reject(e);
          });
        }),
    });
    const res = await handleAamarPayVerify(makeVerifyReq(), deps);
    assert.equal(res.status, 504);
    assert.equal(db.transactions[0].status, "pending");
  }
});

test("aamarpay-verify rejects anonymous guest sessions with 403", async () => {
  const { db, deps } = createHarness({
    transactions: [makePendingTx()],
    accountContext: { role: "motorist", is_active: true, session_valid: true, is_anonymous: true },
  });
  const res = await handleAamarPayVerify(makeVerifyReq(), deps);
  assert.equal(res.status, 403);
  assert.equal(db.transactions[0].status, "pending");
});

test("verifyHmacSha256Hex validates exact HMAC-SHA256 hex digest", async () => {
  const payload = JSON.stringify({ mer_txnid: TRAN_ID, pay_status: "Successful" });
  const good = hmacHex(TEST_SECRETS.AAMARPAY_IPN_SECRET, payload);
  assert.equal(await verifyHmacSha256Hex(TEST_SECRETS.AAMARPAY_IPN_SECRET, payload, good), true);
  assert.equal(await verifyHmacSha256Hex(TEST_SECRETS.AAMARPAY_IPN_SECRET, payload, `sha256=${good}`), true);
  assert.equal(await verifyHmacSha256Hex(TEST_SECRETS.AAMARPAY_IPN_SECRET, payload, good.slice(0, -1) + (good.endsWith("0") ? "1" : "0")), false);
  assert.equal(await verifyHmacSha256Hex(TEST_SECRETS.AAMARPAY_IPN_SECRET, payload, ""), false);
});

test("aamarpay-ipn enforces HMAC signature, blocks forged callbacks, handles duplicates and cancels", async () => {
  // Missing / invalid signature on headless IPN -> 401, no DB mutation
  {
    const { db, deps } = createHarness({ transactions: [makePendingTx()] });
    const body = JSON.stringify({ mer_txnid: TRAN_ID, pay_status: "Successful", status_code: "2" });
    const badReq = new Request("https://example.supabase.co/functions/v1/aamarpay-ipn", {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-aamarpay-signature": "deadbeef" },
      body,
    });
    const res = await handleAamarPayIpn(badReq, deps);
    assert.equal(res.status, 401);
    assert.equal(db.transactions[0].status, "pending");
  }

  // Valid signed headless IPN + trxcheck confirmed -> 200 completed, then duplicate -> idempotent 200
  {
    let checkCount = 0;
    const { db, deps } = createHarness({
      transactions: [makePendingTx()],
      fetchFn: async () => {
        checkCount++;
        return new Response(JSON.stringify(trxSuccessPayload()), { status: 200 });
      },
    });
    const body = new URLSearchParams({ mer_txnid: TRAN_ID, pay_status: "Successful" }).toString();
    const sig = hmacHex(TEST_SECRETS.AAMARPAY_IPN_SECRET, body);
    const makeSigned = () =>
      new Request("https://example.supabase.co/functions/v1/aamarpay-ipn", {
        method: "POST",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          "x-aamarpay-signature": sig,
        },
        body,
      });

    const r1 = await handleAamarPayIpn(makeSigned(), deps);
    assert.equal(r1.status, 200);
    assert.equal(db.transactions[0].status, "completed");
    assert.equal(db.serviceRequest.status, "completed");
    assert.equal(checkCount, 1);

    const r2 = await handleAamarPayIpn(makeSigned(), deps);
    assert.equal(r2.status, 200);
    assert.equal((await r2.json()).idempotent, true);
    assert.equal(checkCount, 1);
  }

  // Forged callback=success when trxcheck shows status_code=0 (unpaid) -> NEVER completes, redirects failed
  {
    const { db, deps } = createHarness({
      transactions: [makePendingTx()],
      fetchFn: async () =>
        new Response(JSON.stringify({ status_code: "0", pay_status: "Initiated", mer_txnid: TRAN_ID }), { status: 200 }),
    });
    const forgedReq = new Request(
      `https://example.supabase.co/functions/v1/aamarpay-ipn?callback=success&tran_id=${TRAN_ID}`,
      { method: "POST" },
    );
    const res = await handleAamarPayIpn(forgedReq, deps);
    assert.equal(res.status, 302);
    assert.equal(res.headers.get("Location"), `io.supabase.roadix://payment-callback?gateway=aamarpay&status=failed&tran_id=${TRAN_ID}`);
    assert.equal(db.transactions[0].status, "pending");
    assert.equal(db.serviceRequest.status, "servicing");
  }

  // Legitimate browser callback=success verified by trxcheck -> marks completed & redirects success
  {
    const { db, deps } = createHarness({
      transactions: [makePendingTx()],
      fetchFn: async () => new Response(JSON.stringify(trxSuccessPayload()), { status: 200 }),
    });
    const okReq = new Request(
      `https://example.supabase.co/functions/v1/aamarpay-ipn?callback=success&tran_id=${TRAN_ID}`,
      { method: "POST" },
    );
    const res = await handleAamarPayIpn(okReq, deps);
    assert.equal(res.status, 302);
    assert.equal(res.headers.get("Location"), `io.supabase.roadix://payment-callback?gateway=aamarpay&status=success&tran_id=${TRAN_ID}`);
    assert.equal(db.transactions[0].status, "completed");
    assert.equal(db.serviceRequest.status, "completed");
  }

  // Browser callback=cancel when unpaid -> marks pending tx failed & redirects cancelled
  {
    const { db, deps } = createHarness({
      transactions: [makePendingTx()],
      fetchFn: async () =>
        new Response(JSON.stringify({ status_code: "0", pay_status: "Initiated", mer_txnid: TRAN_ID }), { status: 200 }),
    });
    const cancelReq = new Request(
      `https://example.supabase.co/functions/v1/aamarpay-ipn?callback=cancel&tran_id=${TRAN_ID}`,
      { method: "GET" },
    );
    const res = await handleAamarPayIpn(cancelReq, deps);
    assert.equal(res.status, 302);
    assert.equal(res.headers.get("Location"), `io.supabase.roadix://payment-callback?gateway=aamarpay&status=cancelled&tran_id=${TRAN_ID}`);
    assert.equal(db.transactions[0].status, "failed");
    assert.equal(db.transactions[0].metadata.failure_reason, "customer_cancelled");
  }

  // Timeout during trxcheck in callback mode -> redirects pending, keeps tx pending for verification retry
  {
    const { db, deps } = createHarness({
      timeoutMs: 25,
      transactions: [makePendingTx()],
      fetchFn: (_url, init) =>
        new Promise((_resolve, reject) => {
          init.signal.addEventListener("abort", () => {
            const e = new Error("aborted");
            e.name = "AbortError";
            reject(e);
          });
        }),
    });
    const req = new Request(
      `https://example.supabase.co/functions/v1/aamarpay-ipn?callback=success&tran_id=${TRAN_ID}`,
      { method: "POST" },
    );
    const res = await handleAamarPayIpn(req, deps);
    assert.equal(res.status, 302);
    assert.equal(res.headers.get("Location"), `io.supabase.roadix://payment-callback?gateway=aamarpay&status=pending&tran_id=${TRAN_ID}`);
    assert.equal(db.transactions[0].status, "pending");
  }
});
