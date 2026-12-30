import { execFileSync } from "child_process";
import crypto from "crypto";
import fs from "fs";
import os from "os";
import path from "path";
import AdmZip from "adm-zip";
import plist from "plist";
import type { CertRole, DistributionType } from "./types";

function withTempDir<T>(fn: (dir: string) => T): T {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "dngo-val-"));
  try {
    return fn(dir);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function derToRawEs256(der: Buffer): Buffer {
  let i = der[1] & 0x80 ? 2 + (der[1] & 0x7f) : 2;
  const parts: Buffer[] = [];
  for (let p = 0; p < 2; p++) {
    if (der[i] !== 0x02) throw new Error("Invalid DER signature");
    i++;
    let len = der[i++];
    if (len & 0x80) {
      const n = len & 0x7f;
      len = der.readUIntBE(i, n);
      i += n;
    }
    let slice = der.subarray(i, i + len);
    i += len;
    while (slice.length > 0 && slice[0] === 0) slice = slice.subarray(1);
    const padded = Buffer.alloc(32);
    slice.copy(padded, 32 - slice.length);
    parts.push(padded);
  }
  return Buffer.concat(parts);
}

export function validateAppleP12(p12Base64: string, password: string, expectedRole: CertRole) {
  return withTempDir((dir) => {
    const p12Path = path.join(dir, "cert.p12");
    fs.writeFileSync(p12Path, Buffer.from(p12Base64.replace(/\s+/g, ""), "base64"));

    const runPkcs12 = (extra: string[]) => {
      try {
        return execFileSync("openssl", ["pkcs12", "-in", p12Path, "-passin", `pass:${password}`, ...extra], {
          encoding: "utf8",
          stdio: ["ignore", "pipe", "pipe"],
        });
      } catch {
        return execFileSync("openssl", ["pkcs12", "-legacy", "-in", p12Path, "-passin", `pass:${password}`, ...extra], {
          encoding: "utf8",
          stdio: ["ignore", "pipe", "pipe"],
        });
      }
    };

    const certPem = runPkcs12(["-nokeys", "-clcerts"]);
    const keyPem = runPkcs12(["-nocerts", "-nodes"]);
    if (!certPem.includes("BEGIN CERTIFICATE") || !keyPem.includes("PRIVATE KEY")) {
      throw new Error("P12 must contain both a client certificate and its private key.");
    }

    const x509 = new crypto.X509Certificate(certPem);
    const subject = x509.subject;
    const cn = subject.match(/CN=([^\n]+)/)?.[1]?.trim() || "Unknown";
    const ou = subject.match(/OU=([^\n]+)/)?.[1]?.trim() || "";
    const o = subject.match(/O=([^\n]+)/)?.[1]?.trim() || "";
    const sha1 = x509.fingerprint.replace(/:/g, "").toUpperCase();
    const expiresAt = new Date(x509.validTo).toISOString();
    const valid = new Date(x509.validTo).getTime() > Date.now();

    if (expectedRole === "distribution" && !/Distribution|iPhone Distribution/i.test(cn)) {
      throw new Error(`Expected an Apple Distribution certificate, got '${cn}'.`);
    }
    if (expectedRole === "development" && !/Development|iPhone Developer/i.test(cn)) {
      throw new Error(`Expected an Apple Development certificate, got '${cn}'.`);
    }

    return {
      serialNumber: x509.serialNumber.toUpperCase(),
      commonName: cn,
      teamId: ou,
      teamName: o,
      sha1,
      expiresAt,
      valid,
    };
  });
}

export function validateMobileProvision(profileBase64: string, expectedBundleId?: string, expectedCertSha1?: string) {
  const raw = Buffer.from(profileBase64.replace(/\s+/g, ""), "base64");
  const text = raw.toString("latin1");
  const start = text.indexOf("<?xml");
  const end = text.indexOf("</plist>");
  if (start === -1 || end === -1) {
    throw new Error("Invalid .mobileprovision file (missing embedded XML plist).");
  }
  const xml = text.slice(start, end + "</plist>".length);
  const parsed = plist.parse(xml) as Record<string, unknown>;
  const ent = (parsed.Entitlements || {}) as Record<string, unknown>;
  const appId = String(ent["application-identifier"] || "");
  const dot = appId.indexOf(".");
  const teamId = dot > 0 ? appId.slice(0, dot) : String(((parsed.TeamIdentifier as string[]) || [])[0] || "");
  const bundleId = dot > 0 ? appId.slice(dot + 1) : appId;

  if (!bundleId || bundleId.includes("*")) {
    throw new Error(`Provisioning profile must target an explicit bundle ID, got '${bundleId}'.`);
  }
  if (expectedBundleId && bundleId !== expectedBundleId) {
    throw new Error(`Profile bundle ID '${bundleId}' does not match expected '${expectedBundleId}'.`);
  }

  const udids = Array.isArray(parsed.ProvisionedDevices) ? (parsed.ProvisionedDevices as string[]) : [];
  const getTaskAllow = Boolean(ent["get-task-allow"]);
  const isEnterprise = Boolean(parsed.ProvisionsAllDevices);
  const distributionType: DistributionType = isEnterprise
    ? "enterprise"
    : getTaskAllow
      ? "development"
      : udids.length > 0
        ? "ad_hoc"
        : "app_store";

  const devCerts = Array.isArray(parsed.DeveloperCertificates) ? (parsed.DeveloperCertificates as Buffer[]) : [];
  const certSha1s = devCerts.map((buf) =>
    crypto.createHash("sha1").update(Buffer.from(buf)).digest("hex").toUpperCase(),
  );

  if (expectedCertSha1 && !certSha1s.includes(expectedCertSha1.toUpperCase())) {
    throw new Error("Selected signing certificate is NOT included in this provisioning profile.");
  }

  const capabilities = Object.keys(ent).filter((k) => !["application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups"].includes(k));

  return {
    uuid: String(parsed.UUID || ""),
    name: String(parsed.Name || bundleId),
    bundleId,
    teamId,
    distributionType,
    expiresAt: parsed.ExpirationDate ? new Date(String(parsed.ExpirationDate)).toISOString() : "",
    certSha1s,
    udids,
    capabilities,
  };
}

export async function validateAscP8(p8RawOrBase64: string, keyId: string, issuerId: string, keyType: "team" | "individual") {
  const pem = p8RawOrBase64.includes("BEGIN PRIVATE KEY")
    ? p8RawOrBase64
    : Buffer.from(p8RawOrBase64.replace(/\s+/g, ""), "base64").toString("utf8");
  const keyObj = crypto.createPrivateKey(pem);
  if (keyObj.asymmetricKeyType !== "ec") {
    throw new Error("ASC API key must be an EC P-256 .p8 private key.");
  }

  const now = Math.floor(Date.now() / 1000);
  const b64u = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const header = b64u({ alg: "ES256", kid: keyId, typ: "JWT" });
  const payload = b64u(
    keyType === "individual"
      ? { sub: "user", iat: now, exp: now + 300, aud: "appstoreconnect-v1" }
      : { iss: issuerId, iat: now, exp: now + 300, aud: "appstoreconnect-v1" },
  );
  const unsigned = `${header}.${payload}`;
  const derSig = crypto.sign("sha256", Buffer.from(unsigned), keyObj);
  const token = `${unsigned}.${derToRawEs256(derSig).toString("base64url")}`;

  const res = await fetch("https://api.appstoreconnect.apple.com/v1/apps?limit=1", {
    headers: { Authorization: `Bearer ${token}`, Accept: "application/json" },
  });
  if (!res.ok) {
    const body = await res.text();
    throw new Error(`App Store Connect rejected key (HTTP ${res.status}): ${body.slice(0, 200)}`);
  }
  return { p8Base64: Buffer.from(pem, "utf8").toString("base64"), verifiedAt: new Date().toISOString() };
}

export function validateApplePushP8(p8RawOrBase64: string) {
  const pem = p8RawOrBase64.includes("BEGIN PRIVATE KEY")
    ? p8RawOrBase64
    : Buffer.from(p8RawOrBase64.replace(/\s+/g, ""), "base64").toString("utf8");
  const keyObj = crypto.createPrivateKey(pem);
  if (keyObj.asymmetricKeyType !== "ec") {
    throw new Error("Apple Push Key must be an EC P-256 .p8 private key.");
  }
  return { p8Base64: Buffer.from(pem, "utf8").toString("base64") };
}

export function validateAndroidKeystore(keystoreBase64: string, storePassword: string, alias: string, keyPassword: string) {
  return withTempDir((dir) => {
    const ksPath = path.join(dir, "upload.jks");
    fs.writeFileSync(ksPath, Buffer.from(keystoreBase64.replace(/\s+/g, ""), "base64"));
    const out = execFileSync(
      "keytool",
      ["-list", "-v", "-keystore", ksPath, "-storepass", storePassword, "-alias", alias, "-keypass", keyPassword],
      { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] },
    );
    const sha1 = out.match(/SHA1:\s*([0-9A-F:]+)/i)?.[1] || "";
    const sha256 = out.match(/SHA256:\s*([0-9A-F:]+)/i)?.[1] || "";
    const subject = out.match(/Owner:\s*(.+)/)?.[1]?.trim() || "";
    const until = out.match(/until:\s*(.+)/)?.[1]?.trim() || "";
    return {
      sha1,
      sha256,
      subject,
      expiresAt: until ? new Date(until).toISOString() : "",
    };
  });
}

export async function validatePlayServiceAccount(jsonRaw: string, packageName: string) {
  const sa = JSON.parse(jsonRaw) as {
    project_id?: string;
    private_key_id?: string;
    client_email?: string;
    private_key?: string;
  };
  if (!sa.client_email || !sa.private_key || !sa.project_id) {
    throw new Error("Invalid Google Service Account JSON (missing project_id, client_email, or private_key).");
  }
  const now = Math.floor(Date.now() / 1000);
  const b64u = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const unsigned = `${b64u({ alg: "RS256", typ: "JWT" })}.${b64u({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/androidpublisher",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 300,
  })}`;
  const sig = crypto.sign("RSA-SHA256", Buffer.from(unsigned), crypto.createPrivateKey(sa.private_key));
  const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${sig.toString("base64url")}`,
    }),
  });
  if (!tokenRes.ok) {
    throw new Error(`Google OAuth rejected service account (HTTP ${tokenRes.status}).`);
  }
  const { access_token } = (await tokenRes.json()) as { access_token: string };
  const verifiedTracks: Record<string, string[]> = {};
  if (packageName) {
    const base = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${packageName}/edits`;
    const editRes = await fetch(base, {
      method: "POST",
      headers: { Authorization: `Bearer ${access_token}`, "Content-Type": "application/json" },
      body: "{}",
    });
    if (editRes.ok) {
      const { id } = (await editRes.json()) as { id: string };
      const trRes = await fetch(`${base}/${id}/tracks`, {
        headers: { Authorization: `Bearer ${access_token}` },
      });
      if (trRes.ok) {
        const data = (await trRes.json()) as {
          tracks?: Array<{ track: string; releases?: Array<{ versionCodes?: string[] }> }>;
        };
        for (const t of data.tracks || []) {
          verifiedTracks[t.track] = (t.releases || []).flatMap((r) => r.versionCodes || []);
        }
      }
      await fetch(`${base}/${id}`, { method: "DELETE", headers: { Authorization: `Bearer ${access_token}` } }).catch(() => {});
    }
  }
  return {
    projectId: sa.project_id,
    privateKeyId: sa.private_key_id || "",
    clientEmail: sa.client_email,
    verifiedTracks,
  };
}

export function validateFirebaseConfig(platform: "ios" | "android", rawContent: string) {
  if (platform === "ios") {
    const parsed = plist.parse(rawContent) as Record<string, unknown>;
    const projectId = String(parsed.PROJECT_ID || "");
    const appId = String(parsed.GOOGLE_APP_ID || "");
    const bundleOrPackage = String(parsed.BUNDLE_ID || "");
    if (!projectId || !appId || !bundleOrPackage) {
      throw new Error("Invalid GoogleService-Info.plist (missing PROJECT_ID, GOOGLE_APP_ID, or BUNDLE_ID).");
    }
    return {
      projectId,
      appId,
      bundleOrPackage,
      contentBase64: Buffer.from(rawContent, "utf8").toString("base64"),
    };
  }
  const parsed = JSON.parse(rawContent) as {
    project_info?: { project_id?: string };
    client?: Array<{ client_info?: { mobilesdk_app_id?: string; android_client_info?: { package_name?: string } } }>;
  };
  const projectId = parsed.project_info?.project_id || "";
  const first = parsed.client?.[0]?.client_info;
  const appId = first?.mobilesdk_app_id || "";
  const bundleOrPackage = first?.android_client_info?.package_name || "";
  if (!projectId || !appId || !bundleOrPackage) {
    throw new Error("Invalid google-services.json (missing project_id, mobilesdk_app_id, or package_name).");
  }
  return {
    projectId,
    appId,
    bundleOrPackage,
    contentBase64: Buffer.from(rawContent, "utf8").toString("base64"),
  };
}

export function inspectIpaBuffer(buf: Buffer) {
  const zip = new AdmZip(buf);
  const entries = zip.getEntries();
  const infoEntry = entries.find((e) => /^Payload\/[^/]+\.app\/Info\.plist$/.test(e.entryName));
  if (!infoEntry) throw new Error("Not a valid IPA (missing Payload/*.app/Info.plist).");
  const info = plist.parse(infoEntry.getData().toString("utf8")) as Record<string, unknown>;
  const provEntry = entries.find((e) => /^Payload\/[^/]+\.app\/embedded\.mobileprovision$/.test(e.entryName));
  let provision: ReturnType<typeof validateMobileProvision> | null = null;
  if (provEntry) {
    try {
      provision = validateMobileProvision(provEntry.getData().toString("base64"));
    } catch {
      provision = null;
    }
  }
  return {
    bundleId: String(info.CFBundleIdentifier || ""),
    displayName: String(info.CFBundleDisplayName || info.CFBundleName || "DartNative Go"),
    version: String(info.CFBundleShortVersionString || ""),
    buildNumber: String(info.CFBundleVersion || ""),
    signed: Boolean(provEntry),
    provision,
  };
}
