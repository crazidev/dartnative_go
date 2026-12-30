import crypto from "crypto";
import fs from "fs";
import path from "path";
import { getAdminDb, isCloudRuntime } from "./firebase-admin";
import manifestJson from "./manifest.json";
import type { DistributionType, ScopedPullToken, VaultData } from "./types";

const DASHBOARD_DIR = process.cwd();
const VAULT_FILE = path.join(DASHBOARD_DIR, ".ci-vault.enc");
const KEY_FILE = path.join(DASHBOARD_DIR, ".ci-vault.key");

function getMasterKey(): Buffer {
  const envKey = process.env.CI_VAULT_MASTER_KEY;
  if (envKey) {
    return crypto.createHash("sha256").update(envKey).digest();
  }
  if (isCloudRuntime()) {
    const projectSeed = `${process.env.GOOGLE_CLOUD_PROJECT || "steady-daylight-63zd3"}:${process.env.K_SERVICE || "dngo-ci"}`;
    return crypto.createHash("sha256").update(projectSeed).digest();
  }
  if (fs.existsSync(KEY_FILE)) {
    return Buffer.from(fs.readFileSync(KEY_FILE, "utf8").trim(), "hex");
  }
  const key = crypto.randomBytes(32);
  fs.writeFileSync(KEY_FILE, key.toString("hex"), { mode: 0o600 });
  return key;
}

function encryptVault(data: VaultData) {
  const key = getMasterKey();
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
  const encrypted = Buffer.concat([cipher.update(JSON.stringify(data), "utf8"), cipher.final()]);
  return {
    iv: iv.toString("hex"),
    tag: cipher.getAuthTag().toString("hex"),
    data: encrypted.toString("hex"),
    updatedAt: new Date().toISOString(),
  };
}

function decryptVault(raw: { iv: string; tag: string; data: string }): VaultData {
  const key = getMasterKey();
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, Buffer.from(raw.iv, "hex"));
  decipher.setAuthTag(Buffer.from(raw.tag, "hex"));
  const decrypted = Buffer.concat([
    decipher.update(Buffer.from(raw.data, "hex")),
    decipher.final(),
  ]).toString("utf8");
  return { ...defaultVault(), ...JSON.parse(decrypted) };
}

export function defaultVault(): VaultData {
  return {
    protectCredentials: false,
    connections: {
      githubRepo: process.env.GITHUB_REPO || "crazidev/dartnative_go",
      vaultPublicUrl: process.env.CI_VAULT_URL || "",
    },
    envs: {},
    teams: [],
    certificates: [],
    pushKeys: [],
    ascKeys: [],
    profiles: [],
    androidKeystores: [],
    serviceAccounts: [],
    firebaseConfigs: [],
    iosBundles: [],
    androidPackage: {
      packageName: "com.beatcodestudio.dngo",
      defaultTrack: "internal",
      updatedAt: new Date().toISOString(),
    },
    pullTokens: [],
    pullAudit: [],
    otaRecords: [],
  };
}

export async function readVault(): Promise<VaultData> {
  if (isCloudRuntime()) {
    const snap = await getAdminDb().collection("ci_vault").doc("primary").get();
    if (!snap.exists) return defaultVault();
    const raw = snap.data() as { iv?: string; tag?: string; data?: string } | undefined;
    if (!raw?.iv || !raw?.tag || !raw?.data) return defaultVault();
    return decryptVault({ iv: raw.iv, tag: raw.tag, data: raw.data });
  }
  if (!fs.existsSync(VAULT_FILE)) {
    return defaultVault();
  }
  const raw = JSON.parse(fs.readFileSync(VAULT_FILE, "utf8")) as {
    iv: string;
    tag: string;
    data: string;
  };
  return decryptVault(raw);
}

export async function writeVault(data: VaultData): Promise<void> {
  const payload = encryptVault(data);
  if (isCloudRuntime()) {
    await getAdminDb().collection("ci_vault").doc("primary").set(payload);
    return;
  }
  fs.writeFileSync(VAULT_FILE, JSON.stringify(payload), { mode: 0o600 });
}

export function readManifest() {
  return manifestJson as {
    defaults: Record<string, string>;
    scopes: Record<string, string[]>;
    entries: Array<{
      key: string;
      aliases?: string[];
      kind: "secret" | "variable";
      encoding: string;
      category: string;
      description: string;
      github: "secret" | "variable" | null;
      codemagic: { group: string; secure: boolean } | null;
      eas: { environments: string[]; visibility: string } | null;
    }>;
  };
}

export async function createPullToken(
  vault: VaultData,
  name: string,
  scopes: string[],
): Promise<{ plainToken: string; record: ScopedPullToken }> {
  const plainToken = `dngo_vt_${crypto.randomBytes(24).toString("base64url")}`;
  const tokenHash = crypto.createHash("sha256").update(plainToken).digest("hex");
  const record: ScopedPullToken = {
    id: crypto.randomUUID(),
    name,
    prefix: plainToken.slice(0, 14),
    tokenHash,
    scopes,
    createdAt: new Date().toISOString(),
  };
  vault.pullTokens.unshift(record);
  await writeVault(vault);
  return { plainToken, record };
}

export function verifyPullToken(vault: VaultData, bearer: string): ScopedPullToken | null {
  const hash = crypto.createHash("sha256").update(bearer).digest("hex");
  return vault.pullTokens.find((t) => !t.revoked && t.tokenHash === hash) ?? null;
}

export function buildEffectiveEnvMap(vault: VaultData): Record<string, string> {
  const out: Record<string, string> = { ...vault.envs };

  const mainIos = vault.iosBundles.find((b) => b.role === "main") || vault.iosBundles[0];
  const extIos = vault.iosBundles.find((b) => b.role === "extension");

  const bindSlot = (
    bundle: typeof mainIos | undefined,
    dist: DistributionType,
    targetSuffix: "APP" | "WIDGETS",
  ) => {
    if (!bundle) return;
    const slot = bundle.slots[dist];
    if (!slot) return;
    if (slot.certificateId) {
      const cert = vault.certificates.find((c) => c.id === slot.certificateId);
      if (cert) {
        if (cert.role === "development") {
          out.IOS_DEVELOPMENT_CERT_P12_BASE64 = cert.p12Base64;
          out.IOS_DEVELOPMENT_CERT_PASSWORD = cert.password;
        } else {
          out.IOS_DISTRIBUTION_CERT_P12_BASE64 = cert.p12Base64;
          out.IOS_DISTRIBUTION_CERT_PASSWORD = cert.password;
        }
        if (cert.teamId && !out.APPLE_TEAM_ID) out.APPLE_TEAM_ID = cert.teamId;
      }
    }
    if (slot.profileId) {
      const prof = vault.profiles.find((p) => p.id === slot.profileId);
      if (prof) {
        const prefix =
          dist === "app_store" ? "IOS_APPSTORE" : dist === "ad_hoc" ? "IOS_ADHOC" : "IOS_DEV";
        out[`${prefix}_PROFILE_${targetSuffix}_BASE64`] = prof.profileBase64;
      }
    }
  };

  for (const dist of ["app_store", "ad_hoc", "development"] as DistributionType[]) {
    bindSlot(mainIos, dist, "APP");
    bindSlot(extIos, dist, "WIDGETS");
  }

  const ascKey =
    (mainIos?.ascKeyId && vault.ascKeys.find((k) => k.id === mainIos.ascKeyId)) ||
    vault.ascKeys[0];
  if (ascKey) {
    out.APP_STORE_CONNECT_KEY_ID = ascKey.keyId;
    if (ascKey.issuerId) out.APP_STORE_CONNECT_ISSUER_ID = ascKey.issuerId;
    out.APP_STORE_CONNECT_API_KEY_P8_BASE64 = ascKey.p8Base64;
    if (ascKey.teamId && !out.APPLE_TEAM_ID) out.APPLE_TEAM_ID = ascKey.teamId;
  }

  const iosFb =
    (mainIos?.firebaseConfigId &&
      vault.firebaseConfigs.find((f) => f.id === mainIos.firebaseConfigId)) ||
    vault.firebaseConfigs.find((f) => f.platform === "ios");
  if (iosFb) out.GOOGLE_SERVICE_INFO_PLIST = iosFb.contentBase64;

  const andFb =
    (vault.androidPackage.firebaseConfigId &&
      vault.firebaseConfigs.find((f) => f.id === vault.androidPackage.firebaseConfigId)) ||
    vault.firebaseConfigs.find((f) => f.platform === "android");
  if (andFb) out.GOOGLE_SERVICES_JSON = andFb.contentBase64;

  const ks =
    (vault.androidPackage.keystoreId &&
      vault.androidKeystores.find((k) => k.id === vault.androidPackage.keystoreId)) ||
    vault.androidKeystores[0];
  if (ks) {
    out.ANDROID_KEYSTORE_BASE64 = ks.keystoreBase64;
    out.ANDROID_KEYSTORE_PASSWORD = ks.storePassword;
    out.ANDROID_KEY_ALIAS = ks.alias;
    out.ANDROID_KEY_PASSWORD = ks.keyPassword;
  }

  const sa =
    (vault.androidPackage.serviceAccountId &&
      vault.serviceAccounts.find((s) => s.id === vault.androidPackage.serviceAccountId)) ||
    vault.serviceAccounts[0];
  if (sa) out.PLAY_SERVICE_ACCOUNT_JSON = sa.jsonRaw;

  if (vault.connections.vaultPublicUrl) {
    out.CI_VAULT_URL = vault.connections.vaultPublicUrl;
  }

  return out;
}

export function resolveSecretsForScope(vault: VaultData, scope: string): Record<string, string> {
  const manifest = readManifest();
  const allowedKeys = manifest.scopes[scope] || [];
  const all = buildEffectiveEnvMap(vault);
  const scoped: Record<string, string> = {};
  for (const k of allowedKeys) {
    if (all[k]) scoped[k] = all[k];
  }
  return scoped;
}

export function sanitizeVaultForClient(vault: VaultData) {
  return {
    protectCredentials: vault.protectCredentials,
    connections: {
      githubRepo: vault.connections.githubRepo,
      githubConnected: Boolean(vault.connections.githubToken),
      codemagicConnected: Boolean(vault.connections.codemagicToken && vault.connections.codemagicAppId),
      codemagicAppId: vault.connections.codemagicAppId || "",
      expoConnected: Boolean(vault.connections.expoToken),
      expoProjectId: vault.connections.expoProjectId || "",
      vaultPublicUrl: vault.connections.vaultPublicUrl || "",
    },
    envKeysSet: Object.keys(buildEffectiveEnvMap(vault)),
    plainEnvs: Object.fromEntries(
      Object.entries(vault.envs).filter(([k]) => !/KEY|TOKEN|SECRET|PASSWORD|P12|P8|JSON|PLIST|LINK/i.test(k)),
    ),
    teams: vault.teams,
    certificates: vault.certificates.map(({ p12Base64: _p, password: _pw, privateKeyPem: _k, ...rest }) => rest),
    pushKeys: vault.pushKeys.map(({ p8Base64: _p, ...rest }) => rest),
    ascKeys: vault.ascKeys.map(({ p8Base64: _p, ...rest }) => rest),
    profiles: vault.profiles.map(({ profileBase64: _p, ...rest }) => rest),
    androidKeystores: vault.androidKeystores.map(({ keystoreBase64: _k, storePassword: _s, keyPassword: _kp, ...rest }) => rest),
    serviceAccounts: vault.serviceAccounts.map(({ jsonRaw: _j, ...rest }) => rest),
    firebaseConfigs: vault.firebaseConfigs.map(({ contentBase64: _c, ...rest }) => rest),
    iosBundles: vault.iosBundles,
    androidPackage: vault.androidPackage,
    pullTokens: vault.pullTokens.map(({ tokenHash: _h, ...rest }) => rest),
    pullAudit: vault.pullAudit.slice(0, 30),
    otaRecords: vault.otaRecords.slice(0, 20),
  };
}
