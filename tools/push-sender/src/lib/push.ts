import crypto from "node:crypto";

const GO_PUSH_TOKEN_PATTERN = /^dgo_[A-Za-z0-9_-]{43}$/;
const SCOPES =
  "https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging";

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

export interface PushRequest {
  goPushToken: string;
  title: string;
  body: string;
  data?: Record<string, string>;
  validateOnly?: boolean;
}

export class PushError extends Error {
  constructor(
    public readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

function base64url(input: Buffer | string): string {
  return Buffer.from(input)
    .toString("base64")
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

function loadServiceAccount(): ServiceAccount {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (!raw || raw.trim() === "") {
    throw new PushError(500, "FIREBASE_SERVICE_ACCOUNT_JSON is not configured");
  }
  let parsed: Partial<ServiceAccount>;
  try {
    parsed = JSON.parse(raw) as Partial<ServiceAccount>;
  } catch {
    throw new PushError(500, "FIREBASE_SERVICE_ACCOUNT_JSON is not valid JSON");
  }
  if (!parsed.project_id || !parsed.client_email || !parsed.private_key) {
    throw new PushError(
      500,
      "FIREBASE_SERVICE_ACCOUNT_JSON is missing project_id, client_email, or private_key",
    );
  }
  return {
    project_id: parsed.project_id,
    client_email: parsed.client_email,
    private_key: parsed.private_key,
    token_uri: parsed.token_uri || "https://oauth2.googleapis.com/token",
  };
}

let cachedToken: { accessToken: string; expiresAt: number; projectId: string } | null = null;

async function getAccessToken(): Promise<{ accessToken: string; projectId: string }> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && cachedToken.expiresAt - 60 > now) {
    return { accessToken: cachedToken.accessToken, projectId: cachedToken.projectId };
  }

  const sa = loadServiceAccount();
  const header = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = base64url(
    JSON.stringify({
      iss: sa.client_email,
      scope: SCOPES,
      aud: sa.token_uri,
      iat: now,
      exp: now + 3600,
    }),
  );
  const signingInput = `${header}.${claim}`;
  const signer = crypto.createSign("RSA-SHA256");
  signer.update(signingInput);
  signer.end();
  const signature = base64url(signer.sign(sa.private_key));
  const assertion = `${signingInput}.${signature}`;

  const tokenUri = sa.token_uri ?? "https://oauth2.googleapis.com/token";
  const resp = await fetch(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });

  if (!resp.ok) {
    const text = await resp.text();
    throw new PushError(500, `OAuth token exchange failed (${resp.status}): ${text}`);
  }

  const payload = (await resp.json()) as { access_token: string; expires_in?: number };
  cachedToken = {
    accessToken: payload.access_token,
    expiresAt: now + (payload.expires_in ?? 3600),
    projectId: sa.project_id,
  };
  return { accessToken: cachedToken.accessToken, projectId: cachedToken.projectId };
}

export function parsePushRequest(value: unknown): PushRequest {
  if (typeof value !== "object" || value === null) {
    throw new PushError(400, "JSON body must be an object");
  }
  const body = value as Record<string, unknown>;
  const goPushToken = body.goPushToken;
  const title = body.title;
  const pushBody = body.body;
  const validateOnly = body.validateOnly === true;

  if (typeof goPushToken !== "string" || !GO_PUSH_TOKEN_PATTERN.test(goPushToken)) {
    throw new PushError(400, "goPushToken must look like dgo_<43 token chars>");
  }
  if (typeof title !== "string" || title.trim() === "") {
    throw new PushError(400, "title is required");
  }
  if (typeof pushBody !== "string" || pushBody.trim() === "") {
    throw new PushError(400, "body is required");
  }

  let data: Record<string, string> | undefined;
  if (body.data !== undefined) {
    if (typeof body.data !== "object" || body.data === null || Array.isArray(body.data)) {
      throw new PushError(400, "data must be an object of strings");
    }
    data = {};
    for (const [key, entry] of Object.entries(body.data as Record<string, unknown>)) {
      if (typeof entry !== "string") {
        throw new PushError(400, `data.${key} must be a string`);
      }
      data[key] = entry;
    }
  }

  return {
    goPushToken,
    title: title.trim(),
    body: pushBody.trim(),
    data,
    validateOnly,
  };
}

/**
 * Resolves a Go push token (`dgo_*`) to its FCM registration token via
 * Firestore REST API and sends one notification via FCM HTTP v1.
 */
export async function sendPush(request: PushRequest): Promise<string> {
  const { accessToken, projectId } = await getAccessToken();

  const docUrl =
    `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}` +
    `/databases/(default)/documents/push_devices/${encodeURIComponent(request.goPushToken)}`;

  const docResp = await fetch(docUrl, {
    headers: { Authorization: `Bearer ${accessToken}` },
    cache: "no-store",
  });

  if (docResp.status === 404) {
    throw new PushError(404, "unknown goPushToken");
  }
  if (!docResp.ok) {
    const text = await docResp.text();
    throw new PushError(500, `Firestore lookup failed (${docResp.status}): ${text}`);
  }

  const doc = (await docResp.json()) as {
    fields?: { fcmToken?: { stringValue?: string } };
  };
  const fcmToken = doc.fields?.fcmToken?.stringValue;
  if (!fcmToken) {
    throw new PushError(404, "device has no FCM token registered");
  }

  const fcmUrl = `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/messages:send`;
  const fcmResp = await fetch(fcmUrl, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      validate_only: Boolean(request.validateOnly),
      message: {
        token: fcmToken,
        notification: {
          title: request.title,
          body: request.body,
        },
        data: {
          goPushToken: request.goPushToken,
          ...(request.data ?? {}),
        },
      },
    }),
  });

  if (!fcmResp.ok) {
    const text = await fcmResp.text();
    throw new PushError(500, `FCM send failed (${fcmResp.status}): ${text}`);
  }

  const fcmPayload = (await fcmResp.json()) as { name?: string };
  const messageId = fcmPayload.name ?? "";

  if (!request.validateOnly) {
    // Best-effort timestamp update; do not fail a delivered push if this write fails.
    const patchUrl = `${docUrl}?updateMask.fieldPaths=lastSentAt`;
    await fetch(patchUrl, {
      method: "PATCH",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        fields: {
          lastSentAt: { timestampValue: new Date().toISOString() },
        },
      }),
    }).catch(() => {});
  }

  return messageId;
}
