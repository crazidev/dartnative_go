import { cert, getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";
import firebaseConfig from "../../firebase-applet-config.json";

const ADMIN_EMAIL = (process.env.CI_ADMIN_EMAIL || "abigailedit359@gmail.com").toLowerCase();

function getAdminApp() {
  if (getApps().length) return getApps()[0];
  const saJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (saJson) {
    return initializeApp({
      credential: cert(JSON.parse(saJson)),
      projectId: firebaseConfig.projectId,
    });
  }
  return initializeApp({ projectId: firebaseConfig.projectId });
}

export function getAdminDb() {
  return getFirestore(getAdminApp(), firebaseConfig.firestoreDatabaseId);
}

export function isCloudRuntime(): boolean {
  return Boolean(process.env.K_SERVICE || process.env.USE_FIRESTORE === "true");
}

export async function requireOperatorAuth(req: Request): Promise<{ ok: true; email: string } | { ok: false; status: number; error: string }> {
  if (!isCloudRuntime() && process.env.REQUIRE_AUTH !== "true") {
    return { ok: true, email: ADMIN_EMAIL };
  }
  const authHeader = req.headers.get("authorization") || "";
  const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
  if (!token) {
    return { ok: false, status: 401, error: "Sign in with Google to access the CI/CD dashboard." };
  }
  try {
    const decoded = await getAuth(getAdminApp()).verifyIdToken(token);
    const email = (decoded.email || "").toLowerCase();
    if (!decoded.email_verified || email !== ADMIN_EMAIL) {
      return { ok: false, status: 403, error: `Access restricted to verified operator (${ADMIN_EMAIL}).` };
    }
    return { ok: true, email };
  } catch (err) {
    return { ok: false, status: 401, error: err instanceof Error ? err.message : "Invalid auth token" };
  }
}
