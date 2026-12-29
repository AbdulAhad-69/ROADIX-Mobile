import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import test from "node:test";

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (
      specifier === "jsr:@supabase/functions-js/edge-runtime.d.ts" ||
      specifier === "jsr:@supabase/supabase-js@2"
    ) {
      return {
        url: 'data:text/javascript,export function createClient(){throw new Error("inject mock");}',
        shortCircuit: true,
      };
    }
    return nextResolve(specifier, context);
  },
});

const kycFn = await import("../functions/admin-kyc-signed-url/index.ts");
const revokeFn = await import("../functions/admin-revoke-session/index.ts");

const FUNCTIONS = [
  { name: "admin-kyc-signed-url", mod: kycFn, handler: kycFn.handleAdminKycSignedUrl },
  { name: "admin-revoke-session", mod: revokeFn, handler: revokeFn.handleAdminRevokeSession },
];

for (const { name, mod, handler } of FUNCTIONS) {
  test(`${name}: parseAllowedOrigins defaults to safe local dev origins when unset`, () => {
    assert.deepEqual(mod.parseAllowedOrigins(undefined), [
      "http://localhost:5173",
      "http://127.0.0.1:5173",
    ]);
    assert.deepEqual(mod.parseAllowedOrigins("   "), [
      "http://localhost:5173",
      "http://127.0.0.1:5173",
    ]);
  });

  test(`${name}: parseAllowedOrigins normalizes valid origins and drops wildcards/invalid entries`, () => {
    assert.deepEqual(
      mod.parseAllowedOrigins(
        "https://admin.roadix.app/, https://staging-admin.roadix.app , *, ftp://bad.example, https://admin.roadix.app/path",
      ),
      ["https://admin.roadix.app", "https://staging-admin.roadix.app"],
    );
    // Wildcard-only config must fail closed with empty allowlist
    assert.deepEqual(mod.parseAllowedOrigins("*"), []);
  });

  test(`${name}: buildCorsHeaders allows exact configured origin and never emits *`, () => {
    const allowedReq = new Request("https://fn.test", {
      method: "OPTIONS",
      headers: { Origin: "https://admin.roadix.app" },
    });
    const res = mod.buildCorsHeaders(allowedReq, "https://admin.roadix.app");
    assert.equal(res.allowed, true);
    assert.equal(res.headers["Access-Control-Allow-Origin"], "https://admin.roadix.app");
    assert.equal(res.headers["Vary"], "Origin");
    assert.notEqual(res.headers["Access-Control-Allow-Origin"], "*");

    // Request without Origin header (server-to-server) succeeds without ACAO header
    const noOriginReq = new Request("https://fn.test", { method: "POST" });
    const noOriginRes = mod.buildCorsHeaders(noOriginReq, "https://admin.roadix.app");
    assert.equal(noOriginRes.allowed, true);
    assert.equal(noOriginRes.headers["Access-Control-Allow-Origin"], undefined);
  });

  test(`${name}: rejects disallowed Origin on OPTIONS preflight and POST with 403 and no ACAO`, async () => {
    const env = { ADMIN_WEB_ALLOWED_ORIGINS: "https://admin.roadix.app" };
    const getEnv = (key) => env[key];

    const preflightReq = new Request("https://fn.test", {
      method: "OPTIONS",
      headers: { Origin: "https://evil.example" },
    });
    const preflightRes = await handler(preflightReq, { getEnv });
    assert.equal(preflightRes.status, 403);
    assert.equal(preflightRes.headers.get("Access-Control-Allow-Origin"), null);
    assert.equal(preflightRes.headers.get("Vary"), "Origin");

    const postReq = new Request("https://fn.test", {
      method: "POST",
      headers: { Origin: "http://localhost:5173" },
    });
    const postRes = await handler(postReq, { getEnv });
    assert.equal(postRes.status, 403);
    assert.equal(postRes.headers.get("Access-Control-Allow-Origin"), null);
  });

  test(`${name}: allows OPTIONS preflight for allowed Origin and dev fallback`, async () => {
    const prodRes = await handler(
      new Request("https://fn.test", {
        method: "OPTIONS",
        headers: { Origin: "https://admin.roadix.app" },
      }),
      { getEnv: (k) => (k === "ADMIN_WEB_ALLOWED_ORIGINS" ? "https://admin.roadix.app" : undefined) },
    );
    assert.equal(prodRes.status, 200);
    assert.equal(prodRes.headers.get("Access-Control-Allow-Origin"), "https://admin.roadix.app");
    assert.equal(prodRes.headers.get("Vary"), "Origin");

    const devRes = await handler(
      new Request("https://fn.test", {
        method: "OPTIONS",
        headers: { Origin: "http://localhost:5173" },
      }),
      { getEnv: () => undefined },
    );
    assert.equal(devRes.status, 200);
    assert.equal(devRes.headers.get("Access-Control-Allow-Origin"), "http://localhost:5173");
  });

  test(`${name}: wildcard-only ADMIN_WEB_ALLOWED_ORIGINS fails closed on cross-origin requests`, async () => {
    const res = await handler(
      new Request("https://fn.test", {
        method: "OPTIONS",
        headers: { Origin: "https://admin.roadix.app" },
      }),
      { getEnv: (k) => (k === "ADMIN_WEB_ALLOWED_ORIGINS" ? "*" : undefined) },
    );
    assert.equal(res.status, 403);
    assert.equal(res.headers.get("Access-Control-Allow-Origin"), null);
  });

  test(`${name}: allowed POST without Authorization returns 401 with strict ACAO header`, async () => {
    const res = await handler(
      new Request("https://fn.test", {
        method: "POST",
        headers: { Origin: "https://admin.roadix.app" },
      }),
      { getEnv: (k) => (k === "ADMIN_WEB_ALLOWED_ORIGINS" ? "https://admin.roadix.app" : undefined) },
    );
    assert.equal(res.status, 401);
    assert.equal(res.headers.get("Access-Control-Allow-Origin"), "https://admin.roadix.app");
  });
}
