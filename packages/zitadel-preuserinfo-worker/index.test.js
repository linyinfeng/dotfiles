import test from "node:test";
import assert from "node:assert/strict";
import {
  CompactSign,
  createLocalJWKSet,
  exportJWK,
  generateKeyPair,
} from "jose";
import {
  buildPreUserinfoResponse,
  createApp,
  verifyJwsPayload,
} from "./index.js";

const ZITADEL_ISSUER = "https://zitadel.example.com";
const ORG_ID = "org-111";
const PROJECT_ID = "proj-hydra-222";
const CLIENT_ID = "client-hydra-333";
const env = {
  ZITADEL_ISSUER,
  ORG_ID,
  HYDRA_PROJECT_ID: PROJECT_ID,
  HYDRA_CLIENT_ID: CLIENT_ID,
};

const rsaKey = await makeKeyPair("RS256", "kid-rsa-1");
const esKey = await makeKeyPair("ES256", "kid-es-1");
const jwkSet = createLocalJWKSet({
  keys: [rsaKey.publicJwk, esKey.publicJwk],
});
const app = createApp(jwkSet);

test("valid RS256 JWS and active grant return deduplicated hydra_roles", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: CLIENT_ID },
      user_grants: [
        { projectId: PROJECT_ID, state: 1, roles: ["admin", "admin", ""] },
        { projectId: "other-proj", state: 1, roles: ["superuser"] },
        { projectId: PROJECT_ID, state: 2, roles: ["disabled-role"] },
      ],
    },
    rsaKey,
  );
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [{ key: "hydra_roles", value: ["admin"] }],
  });
});

test("valid ES256 JWS accepts snake_case project_id and USER_GRANT_STATE_ACTIVE", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: CLIENT_ID },
      user_grants: [
        {
          project_id: PROJECT_ID,
          state: "USER_GRANT_STATE_ACTIVE",
          roles: ["eval-jobset"],
        },
      ],
    },
    esKey,
  );
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [{ key: "hydra_roles", value: ["eval-jobset"] }],
  });
});

test("matching org, client, and function with zero matching grants returns empty hydra_roles array", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: CLIENT_ID },
      user_grants: [{ projectId: "other", roles: ["admin"] }],
    },
    rsaKey,
  );
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [{ key: "hydra_roles", value: [] }],
  });
});

test("JWS without preuserinfo function claim is ignored to prevent token confusion", async () => {
  const jws = await signPayload(
    {
      iss: ZITADEL_ISSUER,
      sub: "user-123",
      org: { id: ORG_ID },
      application: { client_id: CLIENT_ID },
      user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
    },
    rsaKey,
  );
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { append_claims: [] });
});

test("different org.id, client_id, or missing application leaves claims untouched", async () => {
  for (const payload of [
    {
      function: "function/preuserinfo",
      org: { id: "other-org" },
      application: { client_id: CLIENT_ID },
      user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
    },
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: "other-client" },
      user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
    },
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      user_grants: [{ projectId: PROJECT_ID, roles: ["admin"] }],
    },
  ]) {
    const jws = await signPayload(payload, rsaKey);
    const res = await app.request("/", { method: "POST", body: jws }, env);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { append_claims: [] });
  }
});

test("tampered JWS signature returns 400", async () => {
  const jws = await signPayload({ function: "function/preuserinfo" }, rsaKey);
  const parts = jws.split(".");
  const tamperedSig = (parts[2][0] === "A" ? "B" : "A") + parts[2].slice(1);
  const res = await app.request(
    "/",
    { method: "POST", body: `${parts[0]}.${parts[1]}.${tamperedSig}` },
    env,
  );
  assert.equal(res.status, 400);
});

test("unknown kid returns 400", async () => {
  const rogueKey = await makeKeyPair("RS256", "kid-unknown");
  const jws = await signPayload({ function: "function/preuserinfo" }, rogueKey);
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 400);
});

test("disallowed HS256 and none algorithms return 400", async () => {
  const secret = new TextEncoder().encode("shared-secret");
  const hs256Jws = await new CompactSign(
    new TextEncoder().encode(
      JSON.stringify({ function: "function/preuserinfo" }),
    ),
  )
    .setProtectedHeader({ alg: "HS256", kid: "kid-rsa-1" })
    .sign(secret);

  const hsRes = await app.request("/", { method: "POST", body: hs256Jws }, env);
  assert.equal(hsRes.status, 400);

  const noneHeader = Buffer.from(JSON.stringify({ alg: "none" })).toString(
    "base64url",
  );
  const nonePayload = Buffer.from(
    JSON.stringify({ function: "function/preuserinfo" }),
  ).toString("base64url");
  const noneRes = await app.request(
    "/",
    { method: "POST", body: `${noneHeader}.${nonePayload}.` },
    env,
  );
  assert.equal(noneRes.status, 400);
});

test("empty body and non-JSON signed payload return 400", async () => {
  const emptyRes = await app.request("/", { method: "POST", body: "   " }, env);
  assert.equal(emptyRes.status, 400);

  const nonJsonJws = await new CompactSign(
    new TextEncoder().encode("{not-json"),
  )
    .setProtectedHeader({ alg: rsaKey.alg, kid: rsaKey.kid })
    .sign(rsaKey.privateKey);
  const nonJsonRes = await app.request(
    "/",
    { method: "POST", body: nonJsonJws },
    env,
  );
  assert.equal(nonJsonRes.status, 400);
});

test("rejects wrong path, wrong method, missing env, and upstream JWKS failures", async () => {
  const r404 = await app.request("/other", { method: "POST" }, env);
  assert.equal(r404.status, 404);

  const r405 = await app.request("/", { method: "GET" }, env);
  assert.equal(r405.status, 405);

  const r500 = await app.request(
    "/",
    { method: "POST" },
    { ZITADEL_ISSUER, ORG_ID, HYDRA_PROJECT_ID: PROJECT_ID },
  );
  assert.equal(r500.status, 500);

  const jws = await signPayload({ function: "function/preuserinfo" }, rsaKey);
  const failingApp = createApp(async () => {
    throw new Error("network error");
  });
  const r502 = await failingApp.request(
    "/",
    { method: "POST", body: jws },
    env,
  );
  assert.equal(r502.status, 502);
});

test("verifyJwsPayload and buildPreUserinfoResponse helpers", async () => {
  const payload = {
    function: "function/preuserinfo",
    org: { id: ORG_ID },
    application: { client_id: CLIENT_ID },
  };
  const jws = await signPayload(payload, rsaKey);
  assert.deepEqual(await verifyJwsPayload(jws, jwkSet), payload);
  assert.deepEqual(buildPreUserinfoResponse(payload, env), {
    append_claims: [{ key: "hydra_roles", value: [] }],
  });
});

async function makeKeyPair(alg, kid) {
  const { publicKey, privateKey } = await generateKeyPair(alg);
  const publicJwk = await exportJWK(publicKey);
  publicJwk.alg = alg;
  publicJwk.kid = kid;
  publicJwk.use = "sig";
  return { alg, kid, privateKey, publicJwk };
}

async function signPayload(payload, key) {
  return new CompactSign(new TextEncoder().encode(JSON.stringify(payload)))
    .setProtectedHeader({ alg: key.alg, kid: key.kid })
    .sign(key.privateKey);
}
