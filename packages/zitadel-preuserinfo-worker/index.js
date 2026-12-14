import { Hono } from "hono";
import { compactVerify, createRemoteJWKSet, errors } from "jose";

const ALLOWED_ALGORITHMS = [
  "EdDSA",
  "RS256",
  "RS384",
  "RS512",
  "ES256",
  "ES384",
  "ES512",
];
const EXPECTED_FUNCTION = "function/preuserinfo";
const JWKS_COOLDOWN_MS = 30_000;
const JWKS_CACHE_MAX_AGE_MS = 10 * 60_000;
const JWKS_TIMEOUT_MS = 3_000;
const jwksCache = new Map();

export default createApp();

export function createApp(keySet) {
  const app = new Hono();

  app.post("/", async (c) => {
    const env = c.env;
    const clientRoleClaims = parseClientRoleClaims(env?.CLIENT_ROLE_CLAIMS);
    if (!env?.ZITADEL_ISSUER || !env?.ORG_ID || !clientRoleClaims) {
      console.error("Missing required Worker environment configuration");
      return c.text("Missing configuration", 500);
    }

    const rawBody = (await c.req.text()).trim();
    if (!rawBody) {
      return c.text("Missing JWS body", 400);
    }

    let payload;
    try {
      const resolvedKeySet = keySet ?? getRemoteJWKSet(env.ZITADEL_ISSUER);
      payload = await verifyJwsPayload(rawBody, resolvedKeySet);
    } catch (err) {
      if (
        err instanceof errors.JWKSTimeout ||
        !(err instanceof errors.JOSEError)
      ) {
        console.error("Failed to fetch or verify against Zitadel JWKS", err);
        return c.text("Upstream JWKS error", 502);
      }
      console.warn(
        "Rejected request with invalid JWS",
        err.code ?? err.message,
      );
      return c.text("Invalid JWS", 400);
    }

    return c.json(buildPreUserinfoResponse(payload, env, clientRoleClaims));
  });

  app.all("/", (c) => c.text("Method not allowed", 405));

  return app;
}

export async function verifyJwsPayload(jws, keySet) {
  const { payload: payloadBytes } = await compactVerify(jws, keySet, {
    algorithms: ALLOWED_ALGORITHMS,
  });

  let parsed;
  try {
    parsed = JSON.parse(new TextDecoder().decode(payloadBytes));
  } catch {
    throw new errors.JWSInvalid("JWS payload must be a JSON object");
  }

  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new errors.JWSInvalid("JWS payload must be a JSON object");
  }

  return parsed;
}

export function parseClientRoleClaims(raw) {
  let parsed = raw;
  if (typeof raw === "string") {
    try {
      parsed = JSON.parse(raw);
    } catch {
      return null;
    }
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    return null;
  }
  for (const entry of Object.values(parsed)) {
    if (
      !entry ||
      typeof entry !== "object" ||
      Array.isArray(entry) ||
      typeof entry.project_id !== "string" ||
      entry.project_id.length === 0 ||
      typeof entry.claim_key !== "string" ||
      entry.claim_key.length === 0 ||
      (entry.role_claims !== undefined &&
        !isValidRoleClaims(entry.role_claims, entry.claim_key))
    ) {
      return null;
    }
  }
  return parsed;
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function isValidRoleClaims(roleClaims, claimKey) {
  if (!isPlainObject(roleClaims)) {
    return false;
  }
  for (const [role, claims] of Object.entries(roleClaims)) {
    if (role.length === 0 || !isPlainObject(claims)) {
      return false;
    }
    for (const [key, value] of Object.entries(claims)) {
      if (
        key.length === 0 ||
        key === claimKey ||
        typeof value !== "string" ||
        value.length === 0
      ) {
        return false;
      }
    }
  }
  return true;
}

export function buildPreUserinfoResponse(payload, env, parsedClaims) {
  const clientRoleClaims =
    parsedClaims ?? parseClientRoleClaims(env?.CLIENT_ROLE_CLAIMS);
  const clientId =
    payload?.application?.client_id ?? payload?.application?.clientId;
  if (
    !clientRoleClaims ||
    payload?.function !== EXPECTED_FUNCTION ||
    payload?.org?.id !== env?.ORG_ID ||
    typeof clientId !== "string" ||
    !Object.hasOwn(clientRoleClaims, clientId)
  ) {
    return { append_claims: [] };
  }

  const entry = clientRoleClaims[clientId];
  const roles = new Set();
  const grants = Array.isArray(payload?.user_grants) ? payload.user_grants : [];

  for (const grant of grants) {
    if (!grant || typeof grant !== "object") {
      continue;
    }
    const projectId = grant.projectId ?? grant.project_id;
    if (projectId !== entry.project_id) {
      continue;
    }
    if (
      grant.state !== undefined &&
      grant.state !== 1 &&
      grant.state !== "USER_GRANT_STATE_ACTIVE"
    ) {
      continue;
    }
    if (!Array.isArray(grant.roles)) {
      continue;
    }
    for (const role of grant.roles) {
      if (typeof role === "string" && role.length > 0) {
        roles.add(role);
      }
    }
  }

  const appendClaims = [{ key: entry.claim_key, value: Array.from(roles) }];
  if (entry.role_claims) {
    const derived = new Map();
    const conflicted = new Set();
    for (const role of roles) {
      if (!Object.hasOwn(entry.role_claims, role)) {
        continue;
      }
      for (const [key, value] of Object.entries(entry.role_claims[role])) {
        if (conflicted.has(key)) {
          continue;
        }
        if (derived.has(key) && derived.get(key) !== value) {
          derived.delete(key);
          conflicted.add(key);
          continue;
        }
        derived.set(key, value);
      }
    }
    for (const [key, value] of derived) {
      appendClaims.push({ key, value });
    }
  }

  return {
    append_claims: appendClaims,
  };
}

function getRemoteJWKSet(issuer) {
  const jwksUrl = new URL("/oauth/v2/keys", issuer);
  const cacheKey = jwksUrl.toString();
  let keySet = jwksCache.get(cacheKey);
  if (!keySet) {
    keySet = createRemoteJWKSet(jwksUrl, {
      cooldownDuration: JWKS_COOLDOWN_MS,
      cacheMaxAge: JWKS_CACHE_MAX_AGE_MS,
      timeoutDuration: JWKS_TIMEOUT_MS,
    });
    jwksCache.set(cacheKey, keySet);
  }
  return keySet;
}
