import crypto from "crypto";
import { NextResponse } from "next/server";
import QRCode from "qrcode";
import { codemagicListBuilds, githubListArtifacts } from "@/lib/providers";
import { inspectIpaBuffer } from "@/lib/validators";
import { readVault, writeVault } from "@/lib/vault";

export async function GET() {
  const vault = readVault();
  const artifacts: Array<Record<string, unknown>> = [];

  if (vault.connections.githubToken) {
    try {
      artifacts.push(...(await githubListArtifacts(vault.connections)));
    } catch {}
  }
  if (vault.connections.codemagicToken && vault.connections.codemagicAppId) {
    try {
      const builds = await codemagicListBuilds(vault.connections);
      for (const b of builds) {
        for (const a of b.artifacts || []) {
          artifacts.push({
            provider: "codemagic",
            id: `${b.id}:${a.name}`,
            name: a.name,
            sizeBytes: a.size || 0,
            runId: b.id,
            branch: b.branch,
            url: a.url,
            createdAt: b.createdAt,
          });
        }
      }
    } catch {}
  }

  return NextResponse.json({ artifacts, otaRecords: vault.otaRecords });
}

export async function POST(req: Request) {
  try {
    const body = (await req.json()) as {
      action: "inspect_ipa" | "create_ota";
      ipaBase64?: string;
      ipaUrl?: string;
      bundleId?: string;
      version?: string;
      title?: string;
      origin?: string;
    };

    if (body.action === "inspect_ipa" && body.ipaBase64) {
      const buf = Buffer.from(body.ipaBase64.replace(/\s+/g, ""), "base64");
      const info = inspectIpaBuffer(buf);
      return NextResponse.json({ ok: true, info });
    }

    if (body.action === "create_ota" && body.ipaUrl) {
      const vault = readVault();
      const record = {
        id: crypto.randomUUID(),
        ipaUrl: body.ipaUrl.trim(),
        bundleId: (body.bundleId || "com.beatcodestudio.dartnativego").trim(),
        version: (body.version || "1.1.0").trim(),
        title: (body.title || "DartNative Go").trim(),
        createdAt: new Date().toISOString(),
      };
      vault.otaRecords.unshift(record);
      vault.otaRecords = vault.otaRecords.slice(0, 20);
      writeVault(vault);

      const base = (vault.connections.vaultPublicUrl || body.origin || "https://localhost:3333").replace(/\/$/, "");
      const manifestUrl = `${base}/api/ota/${record.id}/manifest.plist`;
      const itmsUrl = `itms-services://?action=download-manifest&url=${encodeURIComponent(manifestUrl)}`;
      const qrDataUrl = await QRCode.toDataURL(itmsUrl, { width: 220, margin: 1 });
      return NextResponse.json({ ok: true, record, manifestUrl, itmsUrl, qrDataUrl });
    }

    return NextResponse.json({ error: "Invalid action" }, { status: 400 });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
