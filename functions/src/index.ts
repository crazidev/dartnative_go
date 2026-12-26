import { initializeApp } from "firebase-admin/app";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { onRequest } from "firebase-functions/v2/https";
import type { Request } from "firebase-functions/v2/https";
import type { Response } from "express";

initializeApp();
const db = getFirestore();

const GO_PUSH_TOKEN_PATTERN = /^dgo_[A-Za-z0-9_-]{43}$/;

interface PushRequest {
  goPushToken: string;
  title: string;
  body: string;
  data?: Record<string, string>;
}

class PushError extends Error {
  constructor(
    public readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

function parsePushRequest(value: unknown): PushRequest {
  if (typeof value !== "object" || value === null) {
    throw new PushError(400, "JSON body must be an object");
  }
  const body = value as Record<string, unknown>;
  const goPushToken = body.goPushToken;
  const title = body.title;
  const pushBody = body.body;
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
    if (typeof body.data !== "object" || body.data === null) {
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
  return { goPushToken, title, body: pushBody, data };
}

/**
 * Resolves a Go push token to the device's FCM token in `push_devices`
 * and sends one notification. The Go token is the only credential: this
 * function is the trust boundary, so the FCM token never leaves the
 * server (Firestore rules deny client reads of push_devices).
 */
async function sendPush(request: PushRequest): Promise<string> {
  const deviceRef = db.doc(`push_devices/${request.goPushToken}`);
  const device = await deviceRef.get();
  if (!device.exists) {
    throw new PushError(404, "unknown goPushToken");
  }
  const fcmToken = device.get("fcmToken");
  if (typeof fcmToken !== "string" || fcmToken === "") {
    throw new PushError(404, "device has no FCM token registered");
  }
  const messageId = await getMessaging().send({
    token: fcmToken,
    notification: { title: request.title, body: request.body },
    data: { goPushToken: request.goPushToken, ...(request.data ?? {}) },
  });
  await deviceRef.update({ lastSentAt: FieldValue.serverTimestamp() });
  return messageId;
}

/**
 * In-app send page path: the app writes a `push_commands` document and
 * this function sends it, then stamps the outcome back on the command.
 */
export const onPushCommandCreated = onDocumentCreated(
  "push_commands/{commandId}",
  async (event) => {
    const ref = event.data?.ref;
    if (!ref) return;
    try {
      const request = parsePushRequest(event.data?.data());
      const messageId = await sendPush(request);
      await ref.update({
        status: "sent",
        messageId,
        sentAt: FieldValue.serverTimestamp(),
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      await ref.update({
        status: "failed",
        error: message,
        sentAt: FieldValue.serverTimestamp(),
      });
    }
  },
);

/**
 * HTTP API for external callers:
 *
 *   POST /sendPushApi
 *   Content-Type: application/json
 *   {"goPushToken":"dgo_…","title":"Hi","body":"It works","data":{"k":"v"}}
 *
 * Responses: 200 {ok:true,messageId} · 400 validation · 404 unknown
 * token · 405 method · 500 send failure. Possessing the Go push token
 * is the authorization to push to that device (by design — the token
 * is displayed in the app's push settings for exactly this paste flow).
 */
export const sendPushApi = onRequest(async (req: Request, res: Response) => {
  if (req.method !== "POST") {
    res.status(405).json({ ok: false, error: "POST only" });
    return;
  }
  const contentType = req.header("content-type") ?? "";
  if (!contentType.includes("application/json")) {
    res.status(400).json({ ok: false, error: "Content-Type must be application/json" });
    return;
  }
  try {
    const request = parsePushRequest(req.body);
    const messageId = await sendPush(request);
    res.status(200).json({ ok: true, messageId });
  } catch (error) {
    if (error instanceof PushError) {
      res.status(error.status).json({ ok: false, error: error.message });
      return;
    }
    const message = error instanceof Error ? error.message : String(error);
    res.status(500).json({ ok: false, error: message });
  }
});
