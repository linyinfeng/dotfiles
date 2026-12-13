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
    if (
      !env?.ZITADEL_ISSUER ||
      !env?.ORG_ID ||
      !env?.HYDRA_PROJECT_ID ||
      !env?.HYDRA_CLIENT_ID
    ) {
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

    return c.json(buildPreUserinfoResponse(payload, env));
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

export function buildPreUserinfoResponse(payload, env) {
  const clientId =
    payload?.application?.client_id ?? payload?.application?.clientId;
  if (
    payload?.function !== EXPECTED_FUNCTION ||
    payload?.org?.id !== env.ORG_ID ||
    clientId !== env.HYDRA_CLIENT_ID
  ) {
    return { append_claims: [] };
  }

  const roles = new Set();
  const grants = Array.isArray(payload?.user_grants) ? payload.user_grants : [];

  for (const grant of grants) {
    if (!grant || typeof grant !== "object") {
      continue;
    }
    const projectId = grant.projectId ?? grant.project_id;
    if (projectId !== env.HYDRA_PROJECT_ID) {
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

  return {
    append_claims: [{ key: "hydra_roles", value: Array.from(roles) }],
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
