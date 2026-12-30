export type CertRole = "distribution" | "development";
export type DistributionType = "app_store" | "ad_hoc" | "development" | "enterprise";
export type AscKeyType = "team" | "individual";
export type PlayTrack = "internal" | "alpha" | "beta" | "production";

export interface AppleTeam {
  id: string;
  name: string;
  createdAt: string;
}

export interface AppleCertificate {
  id: string;
  role: CertRole;
  serialNumber: string;
  commonName: string;
  teamId: string;
  teamName: string;
  sha1: string;
  expiresAt: string;
  valid: boolean;
  p12Base64: string;
  password: string;
  privateKeyPem?: string;
  uploadedAt: string;
}

export interface ApplePushKey {
  id: string;
  keyId: string;
  teamId: string;
  teamName: string;
  p8Base64: string;
  uploadedAt: string;
}

export interface AscApiKey {
  id: string;
  name: string;
  keyType: AscKeyType;
  keyId: string;
  issuerId: string;
  teamId: string;
  p8Base64: string;
  verifiedAt?: string;
  uploadedAt: string;
}

export interface ProvisioningProfile {
  id: string;
  uuid: string;
  name: string;
  bundleId: string;
  teamId: string;
  distributionType: DistributionType;
  expiresAt: string;
  certSha1s: string[];
  udids: string[];
  capabilities: string[];
  profileBase64: string;
  uploadedAt: string;
}

export interface AndroidKeystore {
  id: string;
  name: string;
  alias: string;
  sha1: string;
  sha256: string;
  subject: string;
  expiresAt: string;
  keystoreBase64: string;
  storePassword: string;
  keyPassword: string;
  uploadedAt: string;
}

export interface GoogleServiceAccount {
  id: string;
  projectId: string;
  privateKeyId: string;
  clientEmail: string;
  jsonRaw: string;
  verifiedTracks?: Record<string, string[]>;
  uploadedAt: string;
}

export interface FirebaseConfig {
  id: string;
  platform: "ios" | "android";
  projectId: string;
  appId: string;
  bundleOrPackage: string;
  contentBase64: string;
  uploadedAt: string;
}

export interface IosBundleProfileSlot {
  certificateId?: string;
  profileId?: string;
}

export interface IosBundleConfig {
  id: string;
  bundleId: string;
  role: "main" | "extension";
  parentBundleId?: string;
  pushKeyId?: string;
  ascKeyId?: string;
  firebaseConfigId?: string;
  slots: Partial<Record<DistributionType, IosBundleProfileSlot>>;
  updatedAt: string;
}

export interface AndroidPackageConfig {
  packageName: string;
  keystoreId?: string;
  serviceAccountId?: string;
  firebaseConfigId?: string;
  defaultTrack: PlayTrack;
  updatedAt: string;
}

export interface ScopedPullToken {
  id: string;
  name: string;
  prefix: string;
  tokenHash: string;
  scopes: string[];
  createdAt: string;
  lastUsedAt?: string;
  revoked?: boolean;
}

export interface PullAuditEntry {
  timestamp: string;
  tokenName: string;
  scope: string;
  platform: string;
  ref: string;
  runId: string;
  keysDelivered: number;
}

export interface ProviderConnections {
  githubToken?: string;
  githubRepo: string;
  codemagicToken?: string;
  codemagicAppId?: string;
  expoToken?: string;
  expoProjectId?: string;
  vaultPublicUrl?: string;
}

export interface OtaRecord {
  id: string;
  ipaUrl: string;
  bundleId: string;
  version: string;
  title: string;
  createdAt: string;
}

export interface VaultData {
  protectCredentials: boolean;
  connections: ProviderConnections;
  envs: Record<string, string>;
  teams: AppleTeam[];
  certificates: AppleCertificate[];
  pushKeys: ApplePushKey[];
  ascKeys: AscApiKey[];
  profiles: ProvisioningProfile[];
  androidKeystores: AndroidKeystore[];
  serviceAccounts: GoogleServiceAccount[];
  firebaseConfigs: FirebaseConfig[];
  iosBundles: IosBundleConfig[];
  androidPackage: AndroidPackageConfig;
  pullTokens: ScopedPullToken[];
  pullAudit: PullAuditEntry[];
  otaRecords: OtaRecord[];
}
