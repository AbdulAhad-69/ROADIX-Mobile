import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import test from "node:test";

// Intercept Deno JSR specifiers so Node executes the real Edge Function source directly.
registerHooks({
  resolve(specifier, context, nextResolve) {
    if (
      specifier === "jsr:@supabase/functions-js/edge-runtime.d.ts" ||
      specifier === "jsr:@supabase/supabase-js@2"
    ) {
      return { url: `data:text/javascript,export function createClient(){throw new Error("inject mock");}`, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
});

const {
  GATEWAY_TIMEOUT_MS,
  handleSslcommerzInit,
} = await import("../functions/sslcommerz-init/index.ts");

const MOTORIST_ID = "11111111-1111-4111-8111-111111111111";
const OTHER_USER_ID = "22222222-2222-4222-8222-222222222222";
const REQUEST_ID = "33333333-3333-4333-8333-333333333333";
const QUOTATION_ID = "44444444-4444-4444-8444-444444444444";

const TEST_SECRETS = {
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_ANON_KEY: "test-anon-key-secret",
  SUPABASE_SERVICE_ROLE_KEY: "test-service-role-secret-value",
  SSLCOMMERZ_STORE_ID: "roadix_store_secret_id",
  SSLCOMMERZ_STORE_PASSWD: "roadix_store_secret_passwd",
  SSLCOMMERZ_IS_SANDBOX: "true",
};

function assertNoSecretsLeaked(text) {
  for (const val of [
    TEST_SECRETS.SUPABASE_SERVICE_ROLE_KEY,
    TEST_SECRETS.SSLCOMMERZ_STORE_ID,
    TEST_SECRETS.SSLCOMMERZ_STORE_PASSWD,
    TEST_SECRETS.SUPABASE_ANON_KEY,
  ]) {
    assert.equal(text.includes(val), false, `Response leaked secret: ${val}`);
  }
}

function createHarness(overrides = {}) {
  const db = {
    user: overrides.user !== undefined ? overrides.user : { id: MOTORIST_ID, email: "driver@roadix.test", phone: "+8801700000001" },
    userError: overrides.userError ?? null,
    accountContext:
      overrides.accountContext !== undefined
        ? overrides.accountContext
        : { role: "motorist", is_active: true, session_valid: true, is_anonymous: false },
    accountContextError: overrides.accountContextError ?? null,
    serviceRequest:
      overrides.serviceRequest !== undefined
        ? overrides.serviceRequest
        : { id: REQUEST_ID, motorist_id: MOTORIST_ID, status: "servicing", request_code: "RDX-20261211-ABC123" },
    existingCompletedTransactions: overrides.existingCompletedTransactions ?? [],
    quotation:
      overrides.quotation !== undefined
        ? overrides.quotation
        : { id: QUOTATION_ID, total_amount: 1250, status: "accepted" },
    profile:
      overrides.profile !== undefined
        ? overrides.profile
        : { full_name: "Test Motorist", phone: "+8801711111111" },
    transactions: [],
    throwOnTxUpdate: overrides.throwOnTxUpdate ?? false,
  };

  let txSeq = 0;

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
              const statusFilter = filters.find((f) => f.col === "status")?.val;
              const rows =
                statusFilter === "completed"
                  ? db.existingCompletedTransactions
                  : db.transactions.filter((t) =>
                      filters.every((f) => t[f.col] === f.val),
                    );
              return Promise.resolve({ data: rows, error: null });
            }
            return builder;
          },
          async single() {
            if (table === "service_requests") {
              const reqFilter = filters.find((f) => f.col === "id")?.val;
              if (!db.serviceRequest || db.serviceRequest.id !== reqFilter) {
                return { data: null, error: { message: "not found" } };
              }
              return { data: db.serviceRequest, error: null };
            }
            if (table === "quotations") {
              if (!db.quotation) {
                return { data: null, error: { message: "not found" } };
              }
              const idFilter = filters.find((f) => f.col === "id")?.val;
              if (idFilter && db.quotation.id !== idFilter) {
                return { data: null, error: { message: "not found" } };
              }
              return { data: db.quotation, error: null };
            }
            if (table === "profiles") {
              return { data: db.profile, error: null };
            }
            throw new Error(`Unexpected single() on table ${table}`);
          },
          insert(payload) {
            assert.equal(table, "transactions");
            const id = `tx-${++txSeq}`;
            const row = { id, ...payload };
            db.transactions.push(row);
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
            assert.equal(table, "transactions");
            const updFilters = [];
            const updBuilder = {
              eq(col, val) {
                updFilters.push({ col, val });
                return updBuilder;
              },
              then(resolve, reject) {
                if (db.throwOnTxUpdate) {
                  return Promise.reject(new Error("DB update failed")).then(resolve, reject);
                }
                for (const tx of db.transactions) {
                  if (updFilters.every((f) => tx[f.col] === f.val)) {
                    Object.assign(tx, patch);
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

function makeRequest(body = { request_id: REQUEST_ID, quotation_id: QUOTATION_ID }, opts = {}) {
  const headers = new Headers(opts.headers ?? { Authorization: "Bearer valid.jwt.token", "Content-Type": "application/json" });
  return new Request("https://example.supabase.co/functions/v1/sslcommerz-init", {
    method: opts.method ?? "POST",
    headers,
    body: opts.method === "OPTIONS" || opts.method === "GET" ? undefined : JSON.stringify(body),
  });
}

test("GATEWAY_TIMEOUT_MS defaults to exactly 15 seconds", () => {
  assert.equal(GATEWAY_TIMEOUT_MS, 15_000);
});

test("CORS OPTIONS and non-POST method enforcement", async () => {
  const { deps } = createHarness();
  const optRes = await handleSslcommerzInit(makeRequest(undefined, { method: "OPTIONS" }), deps);
  assert.equal(optRes.status, 200);
  assert.equal(optRes.headers.get("Access-Control-Allow-Origin"), "*");

  const getRes = await handleSslcommerzInit(makeRequest(undefined, { method: "GET" }), deps);
  assert.equal(getRes.status, 405);
});

test("Preserves auth, session, role, ownership, status, duplicate-payment, and quotation checks", async () => {
  // Missing auth header -> 401
  {
    const { db, deps } = createHarness();
    const res = await handleSslcommerzInit(makeRequest(undefined, { headers: {} }), deps);
    assert.equal(res.status, 401);
    assert.equal(db.transactions.length, 0);
  }
  // Invalid user session -> 401
  {
    const { db, deps } = createHarness({ user: null, userError: { message: "bad token" } });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 401);
    assert.equal(db.transactions.length, 0);
  }
  // Inactive or revoked session -> 403
  {
    const { db, deps } = createHarness({
      accountContext: { role: "motorist", is_active: true, session_valid: false },
    });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Anonymous guest session -> 403
  {
    const { db, deps } = createHarness({
      accountContext: { role: "motorist", is_active: true, session_valid: true, is_anonymous: true },
    });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Non-motorist role -> 403
  {
    const { db, deps } = createHarness({
      accountContext: { role: "mechanic", is_active: true, session_valid: true },
    });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Unowned service request -> 403
  {
    const { db, deps } = createHarness({
      serviceRequest: { id: REQUEST_ID, motorist_id: OTHER_USER_ID, status: "servicing", request_code: "RDX-1" },
    });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 403);
    assert.equal(db.transactions.length, 0);
  }
  // Wrong request status -> 409
  {
    const { db, deps } = createHarness({
      serviceRequest: { id: REQUEST_ID, motorist_id: MOTORIST_ID, status: "searching", request_code: "RDX-1" },
    });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 409);
    assert.equal(db.transactions.length, 0);
  }
  // Duplicate payment -> 409
  {
    const { db, deps } = createHarness({
      existingCompletedTransactions: [{ id: "tx-settled" }],
    });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 409);
    assert.equal(db.transactions.length, 0);
  }
  // Missing accepted quotation -> 404
  {
    const { db, deps } = createHarness({ quotation: null });
    const res = await handleSslcommerzInit(makeRequest(), deps);
    assert.equal(res.status, 404);
    assert.equal(db.transactions.length, 0);
  }
});

test("Timeout during gateway fetch returns 504, marks transaction failed, and leaks no secrets", async () => {
  const { db, deps } = createHarness({
    timeoutMs: 30,
    fetchFn: (_url, init) =>
      new Promise((_resolve, reject) => {
        assert.ok(init?.signal instanceof AbortSignal, "Expected AbortSignal on gateway fetch");
        init.signal.addEventListener("abort", () => {
          const err = new Error("Aborted");
          err.name = "AbortError";
          reject(err);
        });
      }),
  });

  const res = await handleSslcommerzInit(makeRequest(), deps);
  const raw = await res.text();
  assert.equal(res.status, 504);
  assertNoSecretsLeaked(raw);
  assert.equal(JSON.parse(raw).error, "Payment gateway timed out. Please try again shortly.");
  assert.equal(db.transactions.length, 1);
  assert.equal(db.transactions[0].status, "failed");
});

test("Timeout while reading stalled gateway response body returns 504 and marks transaction failed", async () => {
  const { db, deps } = createHarness({
    timeoutMs: 30,
    fetchFn: async (_url, init) => ({
      ok: true,
      status: 200,
      text: () =>
        new Promise((_resolve, reject) => {
          init.signal.addEventListener("abort", () => {
            const err = new Error("Body read aborted");
            err.name = "AbortError";
            reject(err);
          });
        }),
    }),
  });

  const res = await handleSslcommerzInit(makeRequest(), deps);
  const raw = await res.text();
  assert.equal(res.status, 504);
  assertNoSecretsLeaked(raw);
  assert.equal(db.transactions.length, 1);
  assert.equal(db.transactions[0].status, "failed");
});

test("Network failure returns 502, marks transaction failed, and hides internal exception/secrets", async () => {
  const { db, deps } = createHarness({
    fetchFn: async () => {
      throw new TypeError(`connect ECONNREFUSED 103.26.139.87:443 ${TEST_SECRETS.SSLCOMMERZ_STORE_PASSWD}`);
    },
  });

  const res = await handleSslcommerzInit(makeRequest(), deps);
  const raw = await res.text();
  assert.equal(res.status, 502);
  assertNoSecretsLeaked(raw);
  assert.equal(raw.includes("ECONNREFUSED"), false);
  assert.equal(db.transactions.length, 1);
  assert.equal(db.transactions[0].status, "failed");
});

test("Non-2xx gateway HTTP error returns 502 and marks transaction failed", async () => {
  const { db, deps } = createHarness({
    fetchFn: async () => new Response("<html><body>503 Service Unavailable</body></html>", { status: 503 }),
  });

  const res = await handleSslcommerzInit(makeRequest(), deps);
  const raw = await res.text();
  assert.equal(res.status, 502);
  assertNoSecretsLeaked(raw);
  assert.equal(raw.includes("<html>"), false);
  assert.equal(db.transactions.length, 1);
  assert.equal(db.transactions[0].status, "failed");
});

test("Malformed or non-JSON gateway responses return 502 and mark transaction failed", async () => {
  for (const badBody of [
    "<html><body>Cloudflare Error</body></html>",
    "{truncated-json",
    "",
    "[]",
    '"plain-string"',
  ]) {
    const { db, deps } = createHarness({
      fetchFn: async () => new Response(badBody, { status: 200 }),
    });

    const res = await handleSslcommerzInit(makeRequest(), deps);
    const raw = await res.text();
    assert.equal(res.status, 502);
    assertNoSecretsLeaked(raw);
    assert.equal(db.transactions.length, 1);
    assert.equal(db.transactions[0].status, "failed");
  }
});

test("Unsuccessful gateway JSON payloads return 502, mark transaction failed, and hide failedreason", async () => {
  const payloads = [
    { status: "FAILED", failedreason: `Store Credential Error: ${TEST_SECRETS.SSLCOMMERZ_STORE_PASSWD}` },
    { status: "SUCCESS", sessionkey: "abc" }, // missing GatewayPageURL
    { status: "SUCCESS", GatewayPageURL: "javascript:alert(1)", sessionkey: "abc" }, // unsafe URL scheme
    { status: "SUCCESS", GatewayPageURL: "http://sandbox.sslcommerz.com/insecure", sessionkey: "abc" }, // non-HTTPS
  ];

  for (const payload of payloads) {
    const { db, deps } = createHarness({
      fetchFn: async () => new Response(JSON.stringify(payload), { status: 200 }),
    });

    const res = await handleSslcommerzInit(makeRequest(), deps);
    const raw = await res.text();
    assert.equal(res.status, 502);
    assertNoSecretsLeaked(raw);
    assert.equal(raw.includes("Store Credential Error"), false);
    assert.equal(db.transactions.length, 1);
    assert.equal(db.transactions[0].status, "failed");
  }
});

test("Cleanup DB error does not mask 502 gateway response or leak internals", async () => {
  const { deps } = createHarness({
    throwOnTxUpdate: true,
    fetchFn: async () => new Response("not-json", { status: 200 }),
  });

  const res = await handleSslcommerzInit(makeRequest(), deps);
  const raw = await res.text();
  assert.equal(res.status, 502);
  assertNoSecretsLeaked(raw);
});

test("Successful initialization returns 200 with gateway URL and preserves pending transaction", async () => {
  let capturedUrl = "";
  let capturedBody = "";
  let capturedSignal = null;

  const { db, deps } = createHarness({
    fetchFn: async (url, init) => {
      capturedUrl = String(url);
      capturedBody = String(init?.body ?? "");
      capturedSignal = init?.signal ?? null;
      return new Response(
        JSON.stringify({
          status: "SUCCESS",
          sessionkey: "SBXSESSIONKEY123",
          GatewayPageURL: "https://sandbox.sslcommerz.com/EasyCheckOut/test123",
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    },
  });

  const res = await handleSslcommerzInit(makeRequest(), deps);
  const raw = await res.text();
  assert.equal(res.status, 200);
  assertNoSecretsLeaked(raw);

  const json = JSON.parse(raw);
  assert.equal(json.transaction_id, "tx-1");
  assert.equal(json.gateway_transaction_id.startsWith("RDX-SBX-"), true);
  assert.equal(json.session_key, "SBXSESSIONKEY123");
  assert.equal(json.gateway_page_url, "https://sandbox.sslcommerz.com/EasyCheckOut/test123");
  assert.equal(json.amount, 1250);
  assert.equal(json.currency, "BDT");

  assert.equal(capturedUrl, "https://sandbox.sslcommerz.com/gwprocess/v4/api.php");
  assert.ok(capturedSignal instanceof AbortSignal);
  assert.equal(capturedBody.includes("total_amount=1250.00"), true);
  assert.equal(capturedBody.includes("currency=BDT"), true);
  assert.equal(capturedBody.includes(encodeURIComponent("io.supabase.roadix://payment-callback")), true);

  assert.equal(db.transactions.length, 1);
  assert.equal(db.transactions[0].status, "pending");
});
