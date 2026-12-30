import crypto from "crypto";
import { NextResponse } from "next/server";
import type { CertRole, DistributionType, PlayTrack } from "@/lib/types";
import {
  validateAndroidKeystore,
  validateAppleP12,
  validateApplePushP8,
  validateAscP8,
  validateFirebaseConfig,
  validateMobileProvision,
  validatePlayServiceAccount,
} from "@/lib/validators";
import { readVault, sanitizeVaultForClient, writeVault } from "@/lib/vault";

export async function POST(req: Request) {
  try {
    const body = (await req.json()) as Record<string, unknown>;
    const type = String(body.type || "");
    const vault = readVault();

    const ensureTeam = (teamId: string, teamName: string) => {
      if (!teamId) return;
      const existing = vault.teams.find((t) => t.id === teamId);
      if (!existing) {
        vault.teams.push({ id: teamId, name: teamName || "None", createdAt: new Date().toISOString() });
      } else if (teamName && (existing.name === "None" || !existing.name)) {
        existing.name = teamName;
      }
    };

    if (type === "team") {
      const id = String(body.id || "").trim().toUpperCase();
      const name = String(body.name || "").trim() || "None";
      if (!id) throw new Error("Apple Team ID is required.");
      ensureTeam(id, name);
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "apple_cert") {
      const role = (body.role === "development" ? "development" : "distribution") as CertRole;
      const p12Base64 = String(body.p12Base64 || "");
      const password = String(body.password || "");
      const selectedTeamId = String(body.teamId || "");
      const meta = validateAppleP12(p12Base64, password, role);
      const teamId = meta.teamId || selectedTeamId;
      ensureTeam(teamId, meta.teamName);
      const record = {
        id: crypto.randomUUID(),
        role,
        ...meta,
        teamId,
        p12Base64,
        password,
        privateKeyPem: body.privateKeyPem ? String(body.privateKeyPem) : undefined,
        uploadedAt: new Date().toISOString(),
      };
      vault.certificates.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "apple_push_key") {
      const keyId = String(body.keyId || "").trim().toUpperCase();
      const teamId = String(body.teamId || "").trim();
      const { p8Base64 } = validateApplePushP8(String(body.p8Content || ""));
      if (!keyId) throw new Error("Key ID is required.");
      const team = vault.teams.find((t) => t.id === teamId);
      const record = {
        id: crypto.randomUUID(),
        keyId,
        teamId,
        teamName: team?.name || "None",
        p8Base64,
        uploadedAt: new Date().toISOString(),
      };
      vault.pushKeys.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "asc_key") {
      const keyType = body.keyType === "individual" ? "individual" : "team";
      const keyId = String(body.keyId || "").trim().toUpperCase();
      const issuerId = String(body.issuerId || "").trim();
      const name = String(body.name || "").trim() || keyId;
      const teamId = String(body.teamId || "").trim();
      const skipLive = Boolean(body.skipLiveCheck);
      if (!keyId) throw new Error("Key identifier is required.");
      if (keyType === "team" && !issuerId) throw new Error("Issuer identifier is required for Team keys.");
      const res = skipLive
        ? { p8Base64: validateApplePushP8(String(body.p8Content || "")).p8Base64, verifiedAt: undefined }
        : await validateAscP8(String(body.p8Content || ""), keyId, issuerId, keyType);
      const record = {
        id: crypto.randomUUID(),
        name,
        keyType: keyType as "team" | "individual",
        keyId,
        issuerId,
        teamId,
        p8Base64: res.p8Base64,
        verifiedAt: res.verifiedAt,
        uploadedAt: new Date().toISOString(),
      };
      vault.ascKeys.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, verifiedAt: res.verifiedAt, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "mobileprovision") {
      const profileBase64 = String(body.profileBase64 || "");
      const expectedBundleId = body.expectedBundleId ? String(body.expectedBundleId) : undefined;
      const certId = body.certificateId ? String(body.certificateId) : undefined;
      const cert = certId ? vault.certificates.find((c) => c.id === certId) : undefined;
      const meta = validateMobileProvision(profileBase64, expectedBundleId, cert?.sha1);
      ensureTeam(meta.teamId, "");
      const record = {
        id: crypto.randomUUID(),
        ...meta,
        profileBase64,
        uploadedAt: new Date().toISOString(),
      };
      vault.profiles.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "android_keystore") {
      const keystoreBase64 = String(body.keystoreBase64 || "");
      const storePassword = String(body.storePassword || "");
      const alias = String(body.alias || "");
      const keyPassword = String(body.keyPassword || storePassword);
      const name = String(body.name || "").trim() || alias;
      const meta = validateAndroidKeystore(keystoreBase64, storePassword, alias, keyPassword);
      const record = {
        id: crypto.randomUUID(),
        name,
        alias,
        ...meta,
        keystoreBase64,
        storePassword,
        keyPassword,
        uploadedAt: new Date().toISOString(),
      };
      vault.androidKeystores.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "google_sa") {
      const jsonRaw = String(body.jsonRaw || "");
      const packageName = String(body.packageName || vault.androidPackage.packageName || "");
      const skipLive = Boolean(body.skipLiveCheck);
      let meta;
      if (skipLive) {
        const parsed = JSON.parse(jsonRaw) as { project_id: string; private_key_id?: string; client_email: string };
        meta = { projectId: parsed.project_id, privateKeyId: parsed.private_key_id || "", clientEmail: parsed.client_email, verifiedTracks: {} };
      } else {
        meta = await validatePlayServiceAccount(jsonRaw, packageName);
      }
      const record = {
        id: crypto.randomUUID(),
        ...meta,
        jsonRaw,
        uploadedAt: new Date().toISOString(),
      };
      vault.serviceAccounts.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "firebase") {
      const platform = body.platform === "android" ? "android" : "ios";
      const meta = validateFirebaseConfig(platform, String(body.rawContent || ""));
      const record = {
        id: crypto.randomUUID(),
        platform: platform as "ios" | "android",
        ...meta,
        uploadedAt: new Date().toISOString(),
      };
      vault.firebaseConfigs.unshift(record);
      writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "ios_bundle_binding") {
      const bundleId = String(body.bundleId || "").trim();
      const role = body.role === "extension" ? "extension" : "main";
      const dist = (body.distributionType || "app_store") as DistributionType;
      if (!bundleId) throw new Error("Bundle identifier is required.");
      let bundle = vault.iosBundles.find((b) => b.bundleId === bundleId);
      if (!bundle) {
        bundle = {
          id: crypto.randomUUID(),
          bundleId,
          role,
          parentBundleId: body.parentBundleId ? String(body.parentBundleId) : undefined,
          slots: {},
          updatedAt: new Date().toISOString(),
        };
        vault.iosBundles.push(bundle);
      }
      bundle.role = role;
      if (body.parentBundleId !== undefined) bundle.parentBundleId = String(body.parentBundleId) || undefined;
      if (body.pushKeyId !== undefined) bundle.pushKeyId = String(body.pushKeyId) || undefined;
      if (body.ascKeyId !== undefined) bundle.ascKeyId = String(body.ascKeyId) || undefined;
      if (body.firebaseConfigId !== undefined) bundle.firebaseConfigId = String(body.firebaseConfigId) || undefined;
      bundle.slots[dist] = {
        certificateId: body.certificateId ? String(body.certificateId) : bundle.slots[dist]?.certificateId,
        profileId: body.profileId ? String(body.profileId) : bundle.slots[dist]?.profileId,
      };
      bundle.updatedAt = new Date().toISOString();
      writeVault(vault);
      return NextResponse.json({ ok: true, bundle, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "android_package_binding") {
      vault.androidPackage = {
        packageName: String(body.packageName || vault.androidPackage.packageName).trim(),
        keystoreId: body.keystoreId ? String(body.keystoreId) : vault.androidPackage.keystoreId,
        serviceAccountId: body.serviceAccountId ? String(body.serviceAccountId) : vault.androidPackage.serviceAccountId,
        firebaseConfigId: body.firebaseConfigId ? String(body.firebaseConfigId) : vault.androidPackage.firebaseConfigId,
        defaultTrack: (body.defaultTrack || vault.androidPackage.defaultTrack || "internal") as PlayTrack,
        updatedAt: new Date().toISOString(),
      };
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    return NextResponse.json({ error: `Unsupported credential type '${type}'` }, { status: 400 });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}

export async function DELETE(req: Request) {
  try {
    const { searchParams } = new URL(req.url);
    const kind = searchParams.get("kind") || "";
    const id = searchParams.get("id") || "";
    const vault = readVault();
    if (kind === "team") vault.teams = vault.teams.filter((x) => x.id !== id);
    else if (kind === "cert") vault.certificates = vault.certificates.filter((x) => x.id !== id);
    else if (kind === "push") vault.pushKeys = vault.pushKeys.filter((x) => x.id !== id);
    else if (kind === "asc") vault.ascKeys = vault.ascKeys.filter((x) => x.id !== id);
    else if (kind === "profile") vault.profiles = vault.profiles.filter((x) => x.id !== id);
    else if (kind === "keystore") vault.androidKeystores = vault.androidKeystores.filter((x) => x.id !== id);
    else if (kind === "sa") vault.serviceAccounts = vault.serviceAccounts.filter((x) => x.id !== id);
    else if (kind === "firebase") vault.firebaseConfigs = vault.firebaseConfigs.filter((x) => x.id !== id);
    else if (kind === "bundle") vault.iosBundles = vault.iosBundles.filter((x) => x.id !== id);
    else return NextResponse.json({ error: "Unknown kind" }, { status: 400 });
    writeVault(vault);
    return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
