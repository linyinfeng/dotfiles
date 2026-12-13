const MAX_SIGNATURE_AGE_SECONDS = 300;
const HEX_SHA256_RE = /^[0-9a-f]{64}$/i;
const DIGITS_RE = /^[0-9]+$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname !== "/") {
      return new Response("Not found", { status: 404 });
    }
    if (request.method !== "POST") {
      return new Response("Method not allowed", { status: 405 });
    }

    if (
      !env?.SIGNING_KEY ||
      !env?.ORG_ID ||
      !env?.HYDRA_PROJECT_ID ||
      !env?.HYDRA_CLIENT_ID
    ) {
      console.error("Missing required Worker environment configuration");
      return new Response("Missing configuration", { status: 500 });
    }

    const signatureHeader = request.headers.get("zitadel-signature");
    if (!signatureHeader) {
      return new Response("Missing signature", { status: 400 });
    }

    const rawBody = await request.text();
    const isValid = await verifySignature(
      signatureHeader,
      rawBody,
      env.SIGNING_KEY,
    );
    if (!isValid) {
      console.warn("Rejected request with invalid or expired signature");
      return new Response("Invalid signature", { status: 400 });
    }

    let payload;
    try {
      payload = JSON.parse(rawBody);
    } catch {
      return new Response("Invalid JSON body", { status: 400 });
    }

    return jsonResponse(buildPreUserinfoResponse(payload, env));
  },
};

export async function verifySignature(
  signatureHeader,
  rawBody,
  signingKey,
  nowSeconds = Math.floor(Date.now() / 1000),
) {
  if (typeof signatureHeader !== "string" || !signingKey) {
    return false;
  }

  let timestamp = null;
  const signatures = [];

  for (const part of signatureHeader.split(",")) {
    const trimmed = part.trim();
    const eqIndex = trimmed.indexOf("=");
    if (eqIndex <= 0) {
      continue;
    }
    const key = trimmed.slice(0, eqIndex);
    const value = trimmed.slice(eqIndex + 1);
    if (key === "t") {
      timestamp = value;
    } else if (key === "v1" && HEX_SHA256_RE.test(value)) {
      signatures.push(value);
    }
  }

  if (!timestamp || !DIGITS_RE.test(timestamp) || signatures.length === 0) {
    return false;
  }

  const timestampSeconds = Number(timestamp);
  if (
    !Number.isSafeInteger(timestampSeconds) ||
    Math.abs(nowSeconds - timestampSeconds) > MAX_SIGNATURE_AGE_SECONDS
  ) {
    return false;
  }

  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(signingKey),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sigBuffer = await crypto.subtle.sign(
    "HMAC",
    key,
    encoder.encode(`${timestamp}.${rawBody}`),
  );
  const expectedBytes = new Uint8Array(sigBuffer);

  let matched = false;
  for (const candidate of signatures) {
    if (constantTimeEqual(expectedBytes, hexToBytes(candidate))) {
      matched = true;
    }
  }
  return matched;
}

export function buildPreUserinfoResponse(payload, env) {
  const clientId =
    payload?.application?.client_id ?? payload?.application?.clientId;
  if (payload?.org?.id !== env.ORG_ID || clientId !== env.HYDRA_CLIENT_ID) {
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

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function constantTimeEqual(a, b) {
  if (a.length !== b.length) {
    return false;
  }
  if (typeof crypto?.subtle?.timingSafeEqual === "function") {
    return crypto.subtle.timingSafeEqual(a, b);
  }
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

function hexToBytes(hex) {
  const bytes = new Uint8Array(new ArrayBuffer(hex.length / 2));
  for (let i = 0; i < bytes.length; i += 1) {
    bytes[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return bytes;
}
