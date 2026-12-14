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
  parseClientRoleClaims,
  verifyJwsPayload,
} from "./index.js";

const ZITADEL_ISSUER = "https://zitadel.example.com";
const ORG_ID = "org-111";
const HYDRA_PROJECT_ID = "proj-hydra-222";
const HYDRA_CLIENT_ID = "client-hydra-333";
const FORGEJO_PROJECT_ID = "proj-forgejo-444";
const FORGEJO_CLIENT_ID = "client-forgejo-555";
const AGENT_SSH_PROJECT_ID = "proj-agent-ssh-666";
const AGENT_SSH_CLIENT_ID = "client-agent-ssh-777";
const env = {
  ZITADEL_ISSUER,
  ORG_ID,
  CLIENT_ROLE_CLAIMS: JSON.stringify({
    [HYDRA_CLIENT_ID]: {
      project_id: HYDRA_PROJECT_ID,
      claim_key: "hydra_roles",
    },
    [FORGEJO_CLIENT_ID]: {
      project_id: FORGEJO_PROJECT_ID,
      claim_key: "forgejo_roles",
    },
    [AGENT_SSH_CLIENT_ID]: {
      project_id: AGENT_SSH_PROJECT_ID,
      claim_key: "agent_ssh_roles",
      role_claims: {
        agent: {
          linux_username: "agent",
        },
      },
    },
  }),
};

const rsaKey = await makeKeyPair("RS256", "kid-rsa-1");
const esKey = await makeKeyPair("ES256", "kid-es-1");
const jwkSet = createLocalJWKSet({
  keys: [rsaKey.publicJwk, esKey.publicJwk],
});
const app = createApp(jwkSet);

test("Hydra client receives deduplicated active hydra_roles only", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: HYDRA_CLIENT_ID },
      user_grants: [
        {
          projectId: HYDRA_PROJECT_ID,
          state: 1,
          roles: ["admin", "admin", ""],
        },
        { projectId: FORGEJO_PROJECT_ID, state: 1, roles: ["user"] },
        {
          projectId: HYDRA_PROJECT_ID,
          state: 2,
          roles: ["disabled-role"],
        },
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

test("Forgejo client receives forgejo_roles from Forgejo grants only and accepts ES256", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: FORGEJO_CLIENT_ID },
      user_grants: [
        {
          project_id: FORGEJO_PROJECT_ID,
          state: "USER_GRANT_STATE_ACTIVE",
          roles: ["admin", "user"],
        },
        {
          project_id: HYDRA_PROJECT_ID,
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
    append_claims: [{ key: "forgejo_roles", value: ["admin", "user"] }],
  });
});

test("matching org, client, and function with zero matching grants returns empty claim array", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: HYDRA_CLIENT_ID },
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
      application: { client_id: HYDRA_CLIENT_ID },
      user_grants: [{ projectId: HYDRA_PROJECT_ID, roles: ["admin"] }],
    },
    rsaKey,
  );
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { append_claims: [] });
});

test("different org.id, unknown client_id, prototype keys, or missing application leave claims untouched", async () => {
  for (const payload of [
    {
      function: "function/preuserinfo",
      org: { id: "other-org" },
      application: { client_id: HYDRA_CLIENT_ID },
      user_grants: [{ projectId: HYDRA_PROJECT_ID, roles: ["admin"] }],
    },
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: "other-client" },
      user_grants: [{ projectId: HYDRA_PROJECT_ID, roles: ["admin"] }],
    },
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: "toString" },
      user_grants: [{ projectId: HYDRA_PROJECT_ID, roles: ["admin"] }],
    },
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      user_grants: [{ projectId: HYDRA_PROJECT_ID, roles: ["admin"] }],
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

test("rejects wrong path, wrong method, missing/malformed env, and upstream JWKS failures", async () => {
  const r404 = await app.request("/other", { method: "POST" }, env);
  assert.equal(r404.status, 404);

  const r405 = await app.request("/", { method: "GET" }, env);
  assert.equal(r405.status, 405);

  for (const badEnv of [
    { ZITADEL_ISSUER, ORG_ID },
    { ZITADEL_ISSUER, ORG_ID, CLIENT_ROLE_CLAIMS: "{not-json" },
    { ZITADEL_ISSUER, ORG_ID, CLIENT_ROLE_CLAIMS: "[]" },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({ c1: { project_id: "p1" } }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: { project_id: "", claim_key: "roles" },
      }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: { project_id: "p1", claim_key: "roles", role_claims: [] },
      }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: {
          project_id: "p1",
          claim_key: "roles",
          role_claims: { agent: "agent" },
        },
      }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: {
          project_id: "p1",
          claim_key: "roles",
          role_claims: { agent: { "": "agent" } },
        },
      }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: {
          project_id: "p1",
          claim_key: "roles",
          role_claims: { agent: { roles: "agent" } },
        },
      }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: {
          project_id: "p1",
          claim_key: "roles",
          role_claims: { agent: { linux_username: "" } },
        },
      }),
    },
    {
      ZITADEL_ISSUER,
      ORG_ID,
      CLIENT_ROLE_CLAIMS: JSON.stringify({
        c1: {
          project_id: "p1",
          claim_key: "roles",
          role_claims: { agent: { linux_username: 123 } },
        },
      }),
    },
  ]) {
    const r500 = await app.request("/", { method: "POST" }, badEnv);
    assert.equal(r500.status, 500);
  }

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

test("verifyJwsPayload, parseClientRoleClaims, and buildPreUserinfoResponse helpers", async () => {
  const payload = {
    function: "function/preuserinfo",
    org: { id: ORG_ID },
    application: { client_id: HYDRA_CLIENT_ID },
  };
  const jws = await signPayload(payload, rsaKey);
  assert.deepEqual(await verifyJwsPayload(jws, jwkSet), payload);
  assert.deepEqual(
    parseClientRoleClaims({ c1: { project_id: "p1", claim_key: "r1" } }),
    {
      c1: { project_id: "p1", claim_key: "r1" },
    },
  );
  assert.deepEqual(buildPreUserinfoResponse(payload, env), {
    append_claims: [{ key: "hydra_roles", value: [] }],
  });
});

test("active role_claims emit configured string claims even with unmapped extra roles", async () => {
  const jws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: AGENT_SSH_CLIENT_ID },
      user_grants: [
        {
          projectId: AGENT_SSH_PROJECT_ID,
          state: 1,
          roles: ["agent", "auditor", "agent"],
        },
        {
          projectId: HYDRA_PROJECT_ID,
          state: 1,
          roles: ["admin"],
        },
      ],
    },
    rsaKey,
  );
  const res = await app.request("/", { method: "POST", body: jws }, env);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    append_claims: [
      { key: "agent_ssh_roles", value: ["agent", "auditor"] },
      { key: "linux_username", value: "agent" },
    ],
  });
});

test("zero, inactive, unmapped, or prototype roles omit role_claims", async () => {
  for (const userGrants of [
    [],
    [{ projectId: AGENT_SSH_PROJECT_ID, state: 2, roles: ["agent"] }],
    [{ projectId: AGENT_SSH_PROJECT_ID, state: 1, roles: ["auditor"] }],
    [{ projectId: AGENT_SSH_PROJECT_ID, state: 1, roles: ["toString"] }],
  ]) {
    const jws = await signPayload(
      {
        function: "function/preuserinfo",
        org: { id: ORG_ID },
        application: { client_id: AGENT_SSH_CLIENT_ID },
        user_grants: userGrants,
      },
      rsaKey,
    );
    const res = await app.request("/", { method: "POST", body: jws }, env);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.append_claims.length, 1);
    assert.equal(body.append_claims[0].key, "agent_ssh_roles");
  }
});

test("conflicting role_claims fail closed while matching role_claims still emit", async () => {
  const multiRoleEnv = {
    ZITADEL_ISSUER,
    ORG_ID,
    CLIENT_ROLE_CLAIMS: JSON.stringify({
      [AGENT_SSH_CLIENT_ID]: {
        project_id: AGENT_SSH_PROJECT_ID,
        claim_key: "agent_ssh_roles",
        role_claims: {
          agent: { linux_username: "agent" },
          other_user: { linux_username: "other" },
          agent_alias: { linux_username: "agent" },
        },
      },
    }),
  };

  const conflictJws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: AGENT_SSH_CLIENT_ID },
      user_grants: [
        {
          projectId: AGENT_SSH_PROJECT_ID,
          state: 1,
          roles: ["agent", "other_user", "agent_alias"],
        },
      ],
    },
    rsaKey,
  );
  const conflictRes = await app.request(
    "/",
    { method: "POST", body: conflictJws },
    multiRoleEnv,
  );
  assert.equal(conflictRes.status, 200);
  assert.deepEqual(await conflictRes.json(), {
    append_claims: [
      {
        key: "agent_ssh_roles",
        value: ["agent", "other_user", "agent_alias"],
      },
    ],
  });

  const agreeJws = await signPayload(
    {
      function: "function/preuserinfo",
      org: { id: ORG_ID },
      application: { client_id: AGENT_SSH_CLIENT_ID },
      user_grants: [
        {
          projectId: AGENT_SSH_PROJECT_ID,
          state: 1,
          roles: ["agent", "agent_alias"],
        },
      ],
    },
    rsaKey,
  );
  const agreeRes = await app.request(
    "/",
    { method: "POST", body: agreeJws },
    multiRoleEnv,
  );
  assert.equal(agreeRes.status, 200);
  assert.deepEqual(await agreeRes.json(), {
    append_claims: [
      { key: "agent_ssh_roles", value: ["agent", "agent_alias"] },
      { key: "linux_username", value: "agent" },
    ],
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
