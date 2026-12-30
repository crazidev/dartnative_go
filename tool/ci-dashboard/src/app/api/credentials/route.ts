import crypto from "crypto";
import { NextResponse } from "next/server";
import { requireOperatorAuth } from "@/lib/firebase-admin";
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
  const auth = await requireOperatorAuth(req);
  if (!auth.ok) return NextResponse.json({ error: auth.error }, { status: auth.status });
  try {
    const body = (await req.json()) as Record<string, unknown>;
    const type = String(body.type || "");
    const vault = await readVault();

    const ensureTeam = (teamId: string, teamName: string) => {
      if (!teamId) return;
      const existing = vault.teams.find((t) => t.id === teamId);
      if (!existing) vault.teams.push({ id: teamId, name: teamName || "None", createdAt: new Date().toISOString() });
      else if (teamName && (existing.name === "None" || !existing.name)) existing.name = teamName;
    };

    if (type === "team") {
      const id = String(body.id || "").trim().toUpperCase();
      if (!id) throw new Error("Apple Team ID is required.");
      ensureTeam(id, String(body.name || "").trim() || "None");
      await writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "apple_cert") {
      const role = (body.role === "development" ? "development" : "distribution") as CertRole;
      const p12Base64 = String(body.p12Base64 || "");
      const password = String(body.password || "");
      const meta = validateAppleP12(p12Base64, password, role);
      const teamId = meta.teamId || String(body.teamId || "");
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
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "apple_push_key") {
      const keyId = String(body.keyId || "").trim().toUpperCase();
      const teamId = String(body.teamId || "").trim();
      const { p8Base64 } = validateApplePushP8(String(body.p8Content || ""));
      if (!keyId) throw new Error("Key ID is required.");
      const team = vault.teams.find((t) => t.id === teamId);
      const record = { id: crypto.randomUUID(), keyId, teamId, teamName: team?.name || "None", p8Base64, uploadedAt: new Date().toISOString() };
      vault.pushKeys.unshift(record);
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "asc_key") {
      const keyType = body.keyType === "individual" ? "individual" : "team";
      const keyId = String(body.keyId || "").trim().toUpperCase();
      const issuerId = String(body.issuerId || "").trim();
      if (!keyId) throw new Error("Key identifier is required.");
      if (keyType === "team" && !issuerId) throw new Error("Issuer identifier is required for Team keys.");
      const res = Boolean(body.skipLiveCheck)
        ? { p8Base64: validateApplePushP8(String(body.p8Content || "")).p8Base64, verifiedAt: undefined }
        : await validateAscP8(String(body.p8Content || ""), keyId, issuerId, keyType);
      const record = {
        id: crypto.randomUUID(),
        name: String(body.name || "").trim() || keyId,
        keyType: keyType as "team" | "individual",
        keyId,
        issuerId,
        teamId: String(body.teamId || "").trim(),
        p8Base64: res.p8Base64,
        verifiedAt: res.verifiedAt,
        uploadedAt: new Date().toISOString(),
      };
      vault.ascKeys.unshift(record);
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, verifiedAt: res.verifiedAt, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "mobileprovision") {
      const profileBase64 = String(body.profileBase64 || "");
      const cert = body.certificateId ? vault.certificates.find((c) => c.id === String(body.certificateId)) : undefined;
      const meta = validateMobileProvision(profileBase64, body.expectedBundleId ? String(body.expectedBundleId) : undefined, cert?.sha1);
      ensureTeam(meta.teamId, "");
      const record = { id: crypto.randomUUID(), ...meta, profileBase64, uploadedAt: new Date().toISOString() };
      vault.profiles.unshift(record);
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "android_keystore") {
      const keystoreBase64 = String(body.keystoreBase64 || "");
      const storePassword = String(body.storePassword || "");
      const alias = String(body.alias || "");
      const keyPassword = String(body.keyPassword || storePassword);
      const meta = validateAndroidKeystore(keystoreBase64, storePassword, alias, keyPassword);
      const record = {
        id: crypto.randomUUID(),
        name: String(body.name || "").trim() || alias,
        alias,
        ...meta,
        keystoreBase64,
        storePassword,
        keyPassword,
        uploadedAt: new Date().toISOString(),
      };
      vault.androidKeystores.unshift(record);
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "google_sa") {
      const jsonRaw = String(body.jsonRaw || "");
      const packageName = String(body.packageName || vault.androidPackage.packageName || "");
      const meta = Boolean(body.skipLiveCheck)
        ? (() => {
            const p = JSON.parse(jsonRaw) as { project_id: string; private_key_id?: string; client_email: string };
            return { projectId: p.project_id, privateKeyId: p.private_key_id || "", clientEmail: p.client_email, verifiedTracks: {} };
          })()
        : await validatePlayServiceAccount(jsonRaw, packageName);
      const record = { id: crypto.randomUUID(), ...meta, jsonRaw, uploadedAt: new Date().toISOString() };
      vault.serviceAccounts.unshift(record);
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "firebase") {
      const platform = body.platform === "android" ? "android" : "ios";
      const meta = validateFirebaseConfig(platform, String(body.rawContent || ""));
      const record = { id: crypto.randomUUID(), platform: platform as "ios" | "android", ...meta, uploadedAt: new Date().toISOString() };
      vault.firebaseConfigs.unshift(record);
      await writeVault(vault);
      return NextResponse.json({ ok: true, id: record.id, meta, vault: sanitizeVaultForClient(vault) });
    }

    if (type === "ios_bundle_binding") {
      const bundleId = String(body.bundleId || "").trim();
      const role = body.role === "extension" ? "extension" : "main";
      const dist = (body.distributionType || "app_store") as DistributionType;
      if (!bundleId) throw new Error("Bundle identifier is required.");
      let bundle = vault.iosBundles.find((b) => b.bundleId === bundleId);
      if (!bundle) {
        bundle = { id: crypto.randomUUID(), bundleId, role, parentBundleId: body.parentBundleId ? String(body.parentBundleId) : undefined, slots: {}, updatedAt: new Date().toISOString() };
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
      await writeVault(vault);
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
      await writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    return NextResponse.json({ error: `Unsupported credential type '${type}'` }, { status: 400 });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}

export async function DELETE(req: Request) {
  const auth = await requireOperatorAuth(req);
  if (!auth.ok) return NextResponse.json({ error: auth.error }, { status: auth.status });
  try {
    const { searchParams } = new URL(req.url);
    const kind = searchParams.get("kind") || "";
    const id = searchParams.get("id") || "";
    const vault = await readVault();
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
    await writeVault(vault);
    return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
