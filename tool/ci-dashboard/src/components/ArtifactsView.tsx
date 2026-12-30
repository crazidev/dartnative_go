"use client";

import React, { useEffect, useState } from "react";
import { QrCode, RefreshCw, Smartphone } from "lucide-react";
import { Badge, Button, Input, PillFileInput, fileToBase64 } from "./ui";
import { authFetch } from "@/lib/firebase-client";

export function ArtifactsView() {
  const [artifacts, setArtifacts] = useState<Array<Record<string, unknown>>>([]);
  const [ipaName, setIpaName] = useState("");
  const [ipaInfo, setIpaInfo] = useState<Record<string, unknown> | null>(null);
  const [ipaUrl, setIpaUrl] = useState("");
  const [bundleId, setBundleId] = useState("com.beatcodestudio.dartnativego");
  const [version, setVersion] = useState("1.1.0");
  const [ota, setOta] = useState<{ itmsUrl: string; manifestUrl: string; qrDataUrl: string } | null>(null);
  const [err, setErr] = useState("");

  const load = async () => {
    const res = await authFetch("/api/artifacts");
    const data = await res.json();
    setArtifacts(data.artifacts || []);
  };

  useEffect(() => {
    load().catch(() => {});
  }, []);

  const inspectIpa = async (file: File) => {
    setErr("");
    setIpaName(file.name);
    const ipaBase64 = await fileToBase64(file);
    const res = await authFetch("/api/artifacts", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "inspect_ipa", ipaBase64 }),
    });
    const data = await res.json();
    if (!res.ok) return setErr(data.error);
    setIpaInfo(data.info);
    if (data.info?.bundleId) setBundleId(data.info.bundleId);
    if (data.info?.version) setVersion(data.info.version);
  };

  const generateOta = async () => {
    setErr("");
    const res = await authFetch("/api/artifacts", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        action: "create_ota",
        ipaUrl,
        bundleId,
        version,
        title: "DartNative Go",
        origin: window.location.origin,
      }),
    });
    const data = await res.json();
    if (!res.ok) return setErr(data.error);
    setOta({ itmsUrl: data.itmsUrl, manifestUrl: data.manifestUrl, qrDataUrl: data.qrDataUrl });
  };

  const prov = (ipaInfo?.provision || null) as Record<string, unknown> | null;

  return (
    <div className="space-y-6">
      {/* IPA Inspector */}
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <h2 className="text-base font-semibold text-zinc-950">IPA Inspector</h2>
        <PillFileInput placeholder="Drop or select a .ipa file to inspect Info.plist & provisioned UDIDs" fileName={ipaName} accept=".ipa" onSelectFile={inspectIpa} />
        {err && <p className="text-xs text-red-600">{err}</p>}
        {ipaInfo && (
          <div className="rounded-2xl bg-zinc-50 border border-zinc-200 p-4 space-y-2 text-xs">
            <div className="flex flex-wrap items-center gap-2">
              <span className="font-semibold text-sm text-zinc-950">{String(ipaInfo.displayName)}</span>
              <Badge tone={ipaInfo.signed ? "success" : "warning"}>{ipaInfo.signed ? "Signed" : "Unsigned"}</Badge>
              <Badge>{String(ipaInfo.bundleId)}</Badge>
              <Badge>v{String(ipaInfo.version)} ({String(ipaInfo.buildNumber)})</Badge>
            </div>
            {prov && (
              <div className="pt-2 border-t border-zinc-200 space-y-1">
                <div>Profile: <span className="font-medium">{String(prov.name)}</span> ({String(prov.distributionType)}) · Expires {String(prov.expiresAt).slice(0, 10)}</div>
                <div>Registered UDIDs ({(prov.udids as string[]).length}): <span className="font-mono text-zinc-600">{(prov.udids as string[]).join(", ") || "None (App Store)"}</span></div>
              </div>
            )}
          </div>
        )}
      </section>

      {/* Ad Hoc OTA Installer */}
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <div className="flex items-center gap-2">
          <QrCode className="w-4 h-4 text-zinc-900" />
          <h3 className="text-base font-semibold text-zinc-950">One-Tap Ad Hoc OTA Installer (iPhone)</h3>
        </div>
        <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
          <div className="md:col-span-3">
            <Input value={ipaUrl} onChange={(e) => setIpaUrl(e.target.value)} placeholder="Direct HTTPS URL to signed Ad Hoc .ipa (CodeMagic / EAS / Release asset)" />
          </div>
          <Input value={bundleId} onChange={(e) => setBundleId(e.target.value)} placeholder="Bundle ID" />
          <Input value={version} onChange={(e) => setVersion(e.target.value)} placeholder="Version" />
          <Button size="md" disabled={!ipaUrl} onClick={generateOta}><Smartphone className="w-4 h-4" /> Generate Install QR</Button>
        </div>
        {ota && (
          <div className="flex flex-col sm:flex-row items-center gap-5 p-4 rounded-2xl bg-zinc-50 border border-zinc-200">
            <img src={ota.qrDataUrl} alt="Ad Hoc Install QR" className="w-40 h-40 rounded-xl border border-zinc-200 bg-white p-1" />
            <div className="space-y-2 text-xs min-w-0">
              <div className="font-semibold text-zinc-900">Scan on registered iPhone or tap Install directly:</div>
              <a href={ota.itmsUrl} className="inline-flex items-center gap-1.5 px-4 py-2 rounded-full bg-zinc-950 text-white font-medium">
                <Smartphone className="w-3.5 h-3.5" /> Install Ad Hoc Build
              </a>
              <div className="font-mono text-zinc-500 break-all">Manifest: {ota.manifestUrl}</div>
            </div>
          </div>
        )}
      </section>

      {/* Artifacts Table */}
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-3">
        <div className="flex items-center justify-between">
          <h3 className="text-base font-semibold text-zinc-950">Created Artifacts (GitHub &amp; CodeMagic)</h3>
          <Button size="sm" variant="outline" onClick={load}><RefreshCw className="w-3.5 h-3.5" /> Refresh</Button>
        </div>
        <div className="divide-y divide-zinc-100">
          {artifacts.length === 0 ? (
            <p className="py-5 text-xs text-zinc-400 text-center">No active artifacts found yet.</p>
          ) : artifacts.map((a) => (
            <div key={`${a.provider}-${a.id}`} className="py-2.5 flex items-center justify-between gap-3 text-xs">
              <div>
                <div className="flex items-center gap-2">
                  <Badge>{String(a.provider)}</Badge>
                  <span className="font-mono font-medium text-zinc-900">{String(a.name)}</span>
                </div>
                <div className="text-zinc-500 mt-0.5">
                  Run #{String(a.runId)} · {Math.round(Number(a.sizeBytes || 0) / 1048576)} MB · {String(a.createdAt || "").slice(0, 10)}
                </div>
              </div>
              {Boolean(a.url) && (
                <Button size="sm" variant="outline" onClick={() => setIpaUrl(String(a.url))}>Use for OTA</Button>
              )}
            </div>
          ))}
        </div>
      </section>
    </div>
  );
}
