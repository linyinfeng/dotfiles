import test from "node:test";
import assert from "node:assert/strict";
import { webcrypto } from "node:crypto";
import worker, { buildPreUserinfoResponse, verifySignature } from "./index.js";

if (!globalThis.crypto) {
  globalThis.crypto = webcrypto;
}

const SIGNING_KEY = "test-signing-key-12345";
const ORG_ID = "org-111";
const PROJECT_ID = "proj-hydra-222";
const CLIENT_ID = "client-hydra-333";
const env = {
  SIGNING_KEY,
  ORG_ID,
  HYDRA_PROJECT_ID: PROJECT_ID,
  HYDRA_CLIENT_ID: CLIENT_ID,
};

test("valid HMAC and active grant return deduplicated hydra_roles", async () => {
  const now = Math.floor(Date.now() / 1000);
  const body = JSON.stringify({
    org: { id: ORG_ID },
    application: { client_id: CLIENT_ID },
    user_grants: [
      { projectId: PROJECT_ID, state: 1, roles: ["admin", "admin", ""] },
      { projectId: "other-proj", state: 1, roles: ["superuser"] },
      { projectId: PROJECT_ID, state: 2, roles: ["disabled-role"] },
    ],
  });
  const sig = await sign(now, body);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${now},v1=${sig}` },
    body,
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [{ key: "hydra_roles", value: ["admin"] }],
  });
});

test("multiple v1 signatures accept rotated key and snake_case project_id", async () => {
  const now = Math.floor(Date.now() / 1000);
  const body = JSON.stringify({
    org: { id: ORG_ID },
    application: { client_id: CLIENT_ID },
    user_grants: [
      {
        project_id: PROJECT_ID,
        state: "USER_GRANT_STATE_ACTIVE",
        roles: ["eval-jobset"],
      },
    ],
  });
  const bad = "0".repeat(64);
  const good = await sign(now, body);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${now},v1=${bad},v1=${good}` },
    body,
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [{ key: "hydra_roles", value: ["eval-jobset"] }],
  });
});

test("matching org with zero matching grants returns empty hydra_roles array", async () => {
  const now = Math.floor(Date.now() / 1000);
  const body = JSON.stringify({
    org: { id: ORG_ID },
    application: { client_id: CLIENT_ID },
    user_grants: [{ projectId: "other", roles: ["admin"] }],
  });
  const sig = await sign(now, body);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${now},v1=${sig}` },
    body,
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [{ key: "hydra_roles", value: [] }],
  });
});

test("different org.id leaves claims untouched", async () => {
  const now = Math.floor(Date.now() / 1000);
  const body = JSON.stringify({
    org: { id: "other-org" },
    application: { client_id: CLIENT_ID },
    user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
  });
  const sig = await sign(now, body);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${now},v1=${sig}` },
    body,
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { append_claims: [] });
});

test("different or missing application.client_id leaves claims untouched", async () => {
  const now = Math.floor(Date.now() / 1000);

  for (const payload of [
    {
      org: { id: ORG_ID },
      application: { client_id: "other-client" },
      user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
    },
    {
      org: { id: ORG_ID },
      user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
    },
  ]) {
    const body = JSON.stringify(payload);
    const sig = await sign(now, body);
    const req = new Request("https://zitadel-actions.li7g.com/", {
      method: "POST",
      headers: { "zitadel-signature": `t=${now},v1=${sig}` },
      body,
    });
    const res = await worker.fetch(req, env);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { append_claims: [] });
  }
});

test("expired timestamp returns 400", async () => {
  const oldTs = Math.floor(Date.now() / 1000) - 301;
  const body = "{}";
  const sig = await sign(oldTs, body);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${oldTs},v1=${sig}` },
    body,
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 400);
});

test("tampered signature returns 400", async () => {
  const now = Math.floor(Date.now() / 1000);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${now},v1=${"a".repeat(64)}` },
    body: "{}",
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 400);
});

test("missing signature returns 400", async () => {
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    body: "{}",
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 400);
});

test("invalid JSON returns 400", async () => {
  const now = Math.floor(Date.now() / 1000);
  const body = "{not-json";
  const sig = await sign(now, body);
  const req = new Request("https://zitadel-actions.li7g.com/", {
    method: "POST",
    headers: { "zitadel-signature": `t=${now},v1=${sig}` },
    body,
  });
  const res = await worker.fetch(req, env);
  assert.equal(res.status, 400);
});

test("rejects wrong path, wrong method, and missing env", async () => {
  const r404 = await worker.fetch(
    new Request("https://zitadel-actions.li7g.com/other", { method: "POST" }),
    env,
  );
  assert.equal(r404.status, 404);

  const r405 = await worker.fetch(
    new Request("https://zitadel-actions.li7g.com/", { method: "GET" }),
    env,
  );
  assert.equal(r405.status, 405);

  const r500 = await worker.fetch(
    new Request("https://zitadel-actions.li7g.com/", { method: "POST" }),
    {},
  );
  assert.equal(r500.status, 500);

  const r500MissingClient = await worker.fetch(
    new Request("https://zitadel-actions.li7g.com/", { method: "POST" }),
    { SIGNING_KEY, ORG_ID, HYDRA_PROJECT_ID: PROJECT_ID },
  );
  assert.equal(r500MissingClient.status, 500);
});

test("verifySignature replay boundary and buildPreUserinfoResponse helper", async () => {
  const sig = await sign(1000, "abc");
  assert.equal(
    await verifySignature(`t=1000,v1=${sig}`, "abc", SIGNING_KEY, 1300),
    true,
  );
  assert.equal(
    await verifySignature(`t=1000,v1=${sig}`, "abc", SIGNING_KEY, 1301),
    false,
  );
  assert.deepEqual(
    buildPreUserinfoResponse(
      { org: { id: ORG_ID }, application: { client_id: CLIENT_ID } },
      env,
    ),
    {
      append_claims: [{ key: "hydra_roles", value: [] }],
    },
  );
});

async function sign(ts, body, keyStr = SIGNING_KEY) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(keyStr),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const buf = await crypto.subtle.sign(
    "HMAC",
    key,
    enc.encode(`${ts}.${body}`),
  );
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}
