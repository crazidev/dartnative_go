"use client";

import React, { useState } from "react";
import { CheckCircle2, Copy, Plus, Trash2, Upload } from "lucide-react";
import { Badge, Button, Input, Modal, PillFileInput, RadioCard, Switch, fileToBase64 } from "./ui";
import { authFetch } from "@/lib/firebase-client";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function CredentialsView({ vault, onRefresh }: { vault: any; onRefresh: () => Promise<void> }) {
  const [modal, setModal] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  const [certRole, setCertRole] = useState<"distribution" | "development">("distribution");
  const [certFile, setCertFile] = useState<{ name: string; b64: string } | null>(null);
  const [certPass, setCertPass] = useState("");
  const [certTeam, setCertTeam] = useState("");
  const [certPem, setCertPem] = useState("");

  const [pushFile, setPushFile] = useState<{ name: string; text: string } | null>(null);
  const [pushKeyId, setPushKeyId] = useState("");
  const [pushTeam, setPushTeam] = useState("");

  const [ascType, setAscType] = useState<"team" | "individual">("team");
  const [ascFile, setAscFile] = useState<{ name: string; text: string } | null>(null);
  const [ascKeyId, setAscKeyId] = useState("");
  const [ascIssuerId, setAscIssuerId] = useState("");
  const [ascName, setAscName] = useState("");
  const [ascTeam, setAscTeam] = useState("");
  const [ascSkipLive, setAscSkipLive] = useState(false);

  const [teamId, setTeamId] = useState("");
  const [teamName, setTeamName] = useState("");

  const [ksFile, setKsFile] = useState<{ name: string; b64: string } | null>(null);
  const [ksAlias, setKsAlias] = useState("");
  const [ksStorePass, setKsStorePass] = useState("");
  const [ksKeyPass, setKsKeyPass] = useState("");

  const [saFile, setSaFile] = useState<{ name: string; text: string } | null>(null);
  const [saSkipLive, setSaSkipLive] = useState(false);

  const [fbPlatform, setFbPlatform] = useState<"ios" | "android">("ios");
  const [fbFile, setFbFile] = useState<{ name: string; text: string } | null>(null);

  const submitCred = async (payload: Record<string, unknown>) => {
    setBusy(true);
    setErr("");
    try {
      const res = await authFetch("/api/credentials", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || "Upload failed");
      await onRefresh();
      setModal(null);
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  const deleteCred = async (kind: string, id: string) => {
    await authFetch(`/api/credentials?kind=${kind}&id=${encodeURIComponent(id)}`, { method: "DELETE" });
    await onRefresh();
  };

  const toggleProtect = async (next: boolean) => {
    await authFetch("/api/vault", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "toggle_protect", protectCredentials: next }),
    });
    await onRefresh();
  };

  const openModal = (name: string) => {
    setErr("");
    setModal(name);
  };

  return (
    <div className="space-y-8">
      <div>
        <h2 className="text-xl font-semibold text-zinc-950">Android &amp; iOS credentials</h2>
        <div className="mt-4 rounded-2xl border border-zinc-200 bg-white p-4 flex items-center justify-between gap-4">
          <div>
            <div className="text-sm font-semibold text-zinc-950">Protect credentials</div>
            <p className="text-xs text-zinc-500 mt-0.5">
              Require explicit unlock before viewing, syncing, or modifying signing and store credentials.
            </p>
          </div>
          <Switch checked={Boolean(vault.protectCredentials)} onChange={toggleProtect} />
        </div>
      </div>

      {/* Apple Certificates */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">Apple Signing Certificates</h3>
          <Button size="sm" onClick={() => openModal("cert")}>
            <Upload className="w-3.5 h-3.5" /> Upload
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr>
                <th className="py-3 px-4 font-medium">Serial / Common Name</th>
                <th className="py-3 px-4 font-medium">Type</th>
                <th className="py-3 px-4 font-medium">Team</th>
                <th className="py-3 px-4 font-medium">Status</th>
                <th className="py-3 px-4 font-medium text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.certificates.length === 0 ? (
                <tr><td colSpan={5} className="py-6 px-4 text-xs text-zinc-400 text-center">No Apple .p12 certificates uploaded yet.</td></tr>
              ) : vault.certificates.map((c: Record<string, string | boolean>) => (
                <tr key={String(c.id)}>
                  <td className="py-3 px-4">
                    <div className="font-mono text-xs font-medium text-zinc-900">{String(c.serialNumber).slice(0, 20)}...</div>
                    <div className="text-xs text-zinc-500">{String(c.commonName)} · exp {String(c.expiresAt).slice(0, 10)}</div>
                  </td>
                  <td className="py-3 px-4"><Badge>{c.role === "development" ? "Development" : "Distribution"}</Badge></td>
                  <td className="py-3 px-4 text-xs text-zinc-700">{String(c.teamId || "None")}</td>
                  <td className="py-3 px-4">
                    <Badge tone={c.valid ? "success" : "error"}>
                      <CheckCircle2 className="w-3 h-3" /> {c.valid ? "Valid" : "Expired"}
                    </Badge>
                  </td>
                  <td className="py-3 px-4 text-right">
                    <button onClick={() => deleteCred("cert", String(c.id))} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 hover:bg-red-50 cursor-pointer"><Trash2 className="w-4 h-4" /></button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Apple Push Keys */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">Apple Push Keys</h3>
          <Button size="sm" onClick={() => openModal("push")}>
            <Upload className="w-3.5 h-3.5" /> Upload
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr>
                <th className="py-3 px-4 font-medium">Key ID</th>
                <th className="py-3 px-4 font-medium">Team</th>
                <th className="py-3 px-4 font-medium">Uploaded</th>
                <th className="py-3 px-4 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.pushKeys.length === 0 ? (
                <tr><td colSpan={4} className="py-5 px-4 text-xs text-zinc-400 text-center">No Apple Push .p8 keys uploaded.</td></tr>
              ) : vault.pushKeys.map((k: Record<string, string>) => (
                <tr key={k.id}>
                  <td className="py-3 px-4 font-mono text-xs font-medium">{k.keyId}</td>
                  <td className="py-3 px-4 text-xs text-zinc-700">{k.teamName} {k.teamId ? `(${k.teamId})` : ""}</td>
                  <td className="py-3 px-4 text-xs text-zinc-500">{k.uploadedAt.slice(0, 10)}</td>
                  <td className="py-3 px-4 text-right"><button onClick={() => deleteCred("push", k.id)} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-4 h-4" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* App Store Connect API Keys */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">App Store Connect API Keys</h3>
          <Button size="sm" onClick={() => openModal("asc")}>
            <Upload className="w-3.5 h-3.5" /> Upload
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr>
                <th className="py-3 px-4 font-medium">Identifier</th>
                <th className="py-3 px-4 font-medium">Key ID</th>
                <th className="py-3 px-4 font-medium">Team</th>
                <th className="py-3 px-4 font-medium">Status</th>
                <th className="py-3 px-4 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.ascKeys.length === 0 ? (
                <tr><td colSpan={5} className="py-5 px-4 text-xs text-zinc-400 text-center">No App Store Connect API keys configured.</td></tr>
              ) : vault.ascKeys.map((k: Record<string, string>) => (
                <tr key={k.id}>
                  <td className="py-3 px-4">
                    <div className="font-medium text-zinc-900 text-sm">{k.name}</div>
                    <div className="text-xs text-zinc-500">Issuer ID: {k.issuerId || "Individual key"}</div>
                  </td>
                  <td className="py-3 px-4 font-mono text-xs">{k.keyId}</td>
                  <td className="py-3 px-4 text-xs text-zinc-600">{k.teamId || "None"}</td>
                  <td className="py-3 px-4"><Badge tone={k.verifiedAt ? "success" : "neutral"}>{k.verifiedAt ? "API Verified" : "Saved"}</Badge></td>
                  <td className="py-3 px-4 text-right"><button onClick={() => deleteCred("asc", k.id)} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-4 h-4" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Apple Teams */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">Apple Teams</h3>
          <Button size="sm" variant="outline" onClick={() => openModal("team")}>
            <Plus className="w-3.5 h-3.5" /> Add Team
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr><th className="py-3 px-4 font-medium">ID</th><th className="py-3 px-4 font-medium">Name</th><th className="py-3 px-4 text-right font-medium">Actions</th></tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.teams.length === 0 ? (
                <tr><td colSpan={3} className="py-5 px-4 text-xs text-zinc-400 text-center">Teams auto-populate when uploading .p12 or .mobileprovision files.</td></tr>
              ) : vault.teams.map((t: Record<string, string>) => (
                <tr key={t.id}>
                  <td className="py-3 px-4 font-mono text-xs font-medium">{t.id}</td>
                  <td className="py-3 px-4 text-sm text-zinc-700">{t.name}</td>
                  <td className="py-3 px-4 text-right"><button onClick={() => deleteCred("team", t.id)} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-4 h-4" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Android Keystores */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">Android Signing Keystores</h3>
          <Button size="sm" onClick={() => openModal("keystore")}>
            <Upload className="w-3.5 h-3.5" /> Upload
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr>
                <th className="py-3 px-4 font-medium">Alias</th>
                <th className="py-3 px-4 font-medium">SHA-1 / SHA-256</th>
                <th className="py-3 px-4 font-medium">Expires</th>
                <th className="py-3 px-4 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.androidKeystores.length === 0 ? (
                <tr><td colSpan={4} className="py-5 px-4 text-xs text-zinc-400 text-center">No Android .jks upload keystore configured.</td></tr>
              ) : vault.androidKeystores.map((k: Record<string, string>) => (
                <tr key={k.id}>
                  <td className="py-3 px-4 font-mono text-xs font-medium">{k.alias}</td>
                  <td className="py-3 px-4">
                    <div className="flex items-center gap-1.5 font-mono text-[11px] text-zinc-700">
                      <span>SHA1: {k.sha1.slice(0, 23)}...</span>
                      <button onClick={() => navigator.clipboard.writeText(k.sha1)} className="text-zinc-400 hover:text-zinc-900 cursor-pointer"><Copy className="w-3 h-3" /></button>
                    </div>
                  </td>
                  <td className="py-3 px-4 text-xs text-zinc-500">{k.expiresAt.slice(0, 10)}</td>
                  <td className="py-3 px-4 text-right"><button onClick={() => deleteCred("keystore", k.id)} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-4 h-4" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Google Service Accounts */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">Google Service Account Keys (Play API)</h3>
          <Button size="sm" onClick={() => openModal("sa")}>
            <Upload className="w-3.5 h-3.5" /> Upload
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr>
                <th className="py-3 px-4 font-medium">Project ID</th>
                <th className="py-3 px-4 font-medium">Private Key ID / Email</th>
                <th className="py-3 px-4 font-medium">Play Tracks</th>
                <th className="py-3 px-4 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.serviceAccounts.length === 0 ? (
                <tr><td colSpan={4} className="py-5 px-4 text-xs text-zinc-400 text-center">No Google Play service account JSON uploaded.</td></tr>
              ) : vault.serviceAccounts.map((s: Record<string, unknown>) => (
                <tr key={String(s.id)}>
                  <td className="py-3 px-4 font-mono text-xs">{String(s.projectId)}</td>
                  <td className="py-3 px-4">
                    <div className="font-mono text-xs text-zinc-800">{String(s.privateKeyId).slice(0, 18)}...</div>
                    <div className="text-xs text-zinc-500">{String(s.clientEmail)}</div>
                  </td>
                  <td className="py-3 px-4 text-xs text-zinc-600">{Object.keys((s.verifiedTracks as Record<string, unknown>) || {}).join(", ") || "Saved"}</td>
                  <td className="py-3 px-4 text-right"><button onClick={() => deleteCred("sa", String(s.id))} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-4 h-4" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Firebase Configs */}
      <section className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-base font-semibold text-zinc-950">Firebase Configuration Files</h3>
          <Button size="sm" onClick={() => openModal("firebase")}>
            <Upload className="w-3.5 h-3.5" /> Upload
          </Button>
        </div>
        <div className="rounded-2xl border border-zinc-200 bg-white overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-zinc-100 text-xs text-zinc-500">
              <tr>
                <th className="py-3 px-4 font-medium">Platform</th>
                <th className="py-3 px-4 font-medium">Firebase Project</th>
                <th className="py-3 px-4 font-medium">Bundle / Package ID</th>
                <th className="py-3 px-4 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {vault.firebaseConfigs.length === 0 ? (
                <tr><td colSpan={4} className="py-5 px-4 text-xs text-zinc-400 text-center">Upload GoogleService-Info.plist (iOS) and google-services.json (Android).</td></tr>
              ) : vault.firebaseConfigs.map((f: Record<string, string>) => (
                <tr key={f.id}>
                  <td className="py-3 px-4"><Badge>{f.platform.toUpperCase()}</Badge></td>
                  <td className="py-3 px-4 font-mono text-xs">{f.projectId}</td>
                  <td className="py-3 px-4 font-mono text-xs text-zinc-600">{f.bundleOrPackage}</td>
                  <td className="py-3 px-4 text-right"><button onClick={() => deleteCred("firebase", f.id)} className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-4 h-4" /></button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Modals */}
      <Modal open={modal === "cert"} onClose={() => setModal(null)} title="Upload an Apple certificate" description="Upload a .p12 file for Distribution or Development signing. Verified via OpenSSL before saving.">
        <div className="space-y-3">
          <div className="grid grid-cols-2 gap-2">
            <RadioCard selected={certRole === "distribution"} onClick={() => setCertRole("distribution")} title="Distribution" />
            <RadioCard selected={certRole === "development"} onClick={() => setCertRole("development")} title="Development" />
          </div>
          <PillFileInput placeholder="DistributionCertificate.p12" fileName={certFile?.name} accept=".p12,.pfx" onSelectFile={async (f) => setCertFile({ name: f.name, b64: await fileToBase64(f) })} />
          {vault.teams.length > 0 && (
            <div className="space-y-1.5">
              <div className="text-xs font-medium text-zinc-700">Apple Developer Team (auto-detected if omitted)</div>
              {vault.teams.map((t: Record<string, string>) => (
                <RadioCard key={t.id} selected={certTeam === t.id} onClick={() => setCertTeam(t.id)} title={t.name !== "None" ? t.name : t.id} subtitle={`ID: ${t.id}`} />
              ))}
            </div>
          )}
          <div>
            <label className="text-xs font-medium text-zinc-700 block mb-1">Certificate Password *</label>
            <Input type="password" placeholder="Enter .p12 password" value={certPass} onChange={(e) => setCertPass(e.target.value)} />
          </div>
          <div>
            <label className="text-xs font-medium text-zinc-700 block mb-1">Optional Private Signing Key (PEM)</label>
            <textarea rows={2} value={certPem} onChange={(e) => setCertPem(e.target.value)} placeholder="-----BEGIN RSA PRIVATE KEY-----" className="w-full p-3 rounded-2xl border border-zinc-200 text-xs font-mono" />
          </div>
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !certFile} onClick={() => submitCred({ type: "apple_cert", role: certRole, p12Base64: certFile?.b64, password: certPass, teamId: certTeam, privateKeyPem: certPem })}>
              {busy ? "Validating..." : "Upload"}
            </Button>
          </div>
        </div>
      </Modal>

      <Modal open={modal === "push"} onClose={() => setModal(null)} title="Upload an Apple push key" description="Upload a .p8 key for APNs push notifications.">
        <div className="space-y-3">
          <PillFileInput placeholder="AuthKey_XXXXXXXXXX.p8" fileName={pushFile?.name} accept=".p8" onSelectFile={async (f) => {
            const text = await f.text();
            setPushFile({ name: f.name, text });
            const m = f.name.match(/AuthKey_([A-Z0-9]{10})/i);
            if (m && !pushKeyId) setPushKeyId(m[1].toUpperCase());
          }} />
          <Input placeholder="Key ID (e.g. HFB3Q53V6T)" value={pushKeyId} onChange={(e) => setPushKeyId(e.target.value)} />
          {vault.teams.length > 0 && (
            <div className="space-y-1.5">
              <div className="text-xs font-medium text-zinc-700">Select Apple Developer Team</div>
              {vault.teams.map((t: Record<string, string>) => (
                <RadioCard key={t.id} selected={pushTeam === t.id} onClick={() => setPushTeam(t.id)} title={t.name !== "None" ? t.name : t.id} subtitle={`ID: ${t.id}`} />
              ))}
            </div>
          )}
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !pushFile || !pushKeyId} onClick={() => submitCred({ type: "apple_push_key", p8Content: pushFile?.text, keyId: pushKeyId, teamId: pushTeam })}>
              {busy ? "Saving..." : "Upload"}
            </Button>
          </div>
        </div>
      </Modal>

      <Modal open={modal === "asc"} onClose={() => setModal(null)} title="Upload App Store Connect API Key" description="Validates EC P-256 key and verifies live JWT access against App Store Connect.">
        <div className="space-y-3">
          <div className="space-y-2">
            <RadioCard selected={ascType === "team"} onClick={() => setAscType("team")} title="Team key (recommended)" subtitle="Created for an App Store Connect team. Has an Issuer ID." />
            <RadioCard selected={ascType === "individual"} onClick={() => setAscType("individual")} title="Individual key" subtitle="Tied to a single user. Has no Issuer ID." />
          </div>
          <PillFileInput placeholder="AuthKey_XXXXXXXXXX.p8" fileName={ascFile?.name} accept=".p8" onSelectFile={async (f) => {
            const text = await f.text();
            setAscFile({ name: f.name, text });
            const m = f.name.match(/AuthKey_([A-Z0-9]{10})/i);
            if (m && !ascKeyId) setAscKeyId(m[1].toUpperCase());
          }} />
          <Input placeholder="Key identifier" value={ascKeyId} onChange={(e) => setAscKeyId(e.target.value)} />
          {ascType === "team" && <Input placeholder="Issuer identifier (UUID)" value={ascIssuerId} onChange={(e) => setAscIssuerId(e.target.value)} />}
          <Input placeholder="Apple Team ID (optional)" value={ascTeam} onChange={(e) => setAscTeam(e.target.value)} />
          <Input placeholder="Display name" value={ascName} onChange={(e) => setAscName(e.target.value)} />
          <label className="flex items-center gap-2 text-xs text-zinc-600">
            <input type="checkbox" checked={ascSkipLive} onChange={(e) => setAscSkipLive(e.target.checked)} />
            Skip live Apple API verification (offline save)
          </label>
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !ascFile || !ascKeyId} onClick={() => submitCred({ type: "asc_key", keyType: ascType, p8Content: ascFile?.text, keyId: ascKeyId, issuerId: ascIssuerId, name: ascName, teamId: ascTeam, skipLiveCheck: ascSkipLive })}>
              {busy ? "Verifying..." : "Save"}
            </Button>
          </div>
        </div>
      </Modal>

      <Modal open={modal === "team"} onClose={() => setModal(null)} title="Add Apple Developer Team">
        <div className="space-y-3">
          <Input placeholder="Team ID (10 chars, e.g. 27LSZPF3J7)" value={teamId} onChange={(e) => setTeamId(e.target.value)} />
          <Input placeholder="Organization Name" value={teamName} onChange={(e) => setTeamName(e.target.value)} />
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !teamId} onClick={() => submitCred({ type: "team", id: teamId, name: teamName })}>Save</Button>
          </div>
        </div>
      </Modal>

      <Modal open={modal === "keystore"} onClose={() => setModal(null)} title="Upload Android Signing Keystore" description="Verified with keytool; extracts SHA-1 & SHA-256 fingerprints.">
        <div className="space-y-3">
          <PillFileInput placeholder="dngo-release.jks" fileName={ksFile?.name} accept=".jks,.keystore" onSelectFile={async (f) => setKsFile({ name: f.name, b64: await fileToBase64(f) })} />
          <Input placeholder="Key alias" value={ksAlias} onChange={(e) => setKsAlias(e.target.value)} />
          <Input type="password" placeholder="Keystore password" value={ksStorePass} onChange={(e) => setKsStorePass(e.target.value)} />
          <Input type="password" placeholder="Key password (blank = same as store)" value={ksKeyPass} onChange={(e) => setKsKeyPass(e.target.value)} />
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !ksFile || !ksAlias || !ksStorePass} onClick={() => submitCred({ type: "android_keystore", keystoreBase64: ksFile?.b64, alias: ksAlias, storePassword: ksStorePass, keyPassword: ksKeyPass || ksStorePass })}>
              {busy ? "Verifying..." : "Save"}
            </Button>
          </div>
        </div>
      </Modal>

      <Modal open={modal === "sa"} onClose={() => setModal(null)} title="Upload Google Service Account Key" description="Used to upload AABs to Google Play channels (internal, alpha, beta, production).">
        <div className="space-y-3">
          <PillFileInput placeholder="google-service-account-key.json" fileName={saFile?.name} accept=".json" onSelectFile={async (f) => setSaFile({ name: f.name, text: await f.text() })} />
          <label className="flex items-center gap-2 text-xs text-zinc-600">
            <input type="checkbox" checked={saSkipLive} onChange={(e) => setSaSkipLive(e.target.checked)} />
            Skip live Google Play API dry-run verification
          </label>
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !saFile} onClick={() => submitCred({ type: "google_sa", jsonRaw: saFile?.text, skipLiveCheck: saSkipLive })}>
              {busy ? "Verifying..." : "Save"}
            </Button>
          </div>
        </div>
      </Modal>

      <Modal open={modal === "firebase"} onClose={() => setModal(null)} title="Upload Firebase Config" description="Validates required Firebase project keys and bundle/package ID.">
        <div className="space-y-3">
          <div className="grid grid-cols-2 gap-2">
            <RadioCard selected={fbPlatform === "ios"} onClick={() => setFbPlatform("ios")} title="iOS (.plist)" />
            <RadioCard selected={fbPlatform === "android"} onClick={() => setFbPlatform("android")} title="Android (.json)" />
          </div>
          <PillFileInput placeholder={fbPlatform === "ios" ? "GoogleService-Info.plist" : "google-services.json"} fileName={fbFile?.name} accept={fbPlatform === "ios" ? ".plist" : ".json"} onSelectFile={async (f) => setFbFile({ name: f.name, text: await f.text() })} />
          {err && <p className="text-xs text-red-600">{err}</p>}
          <div className="grid grid-cols-2 gap-2 pt-2">
            <Button variant="secondary" onClick={() => setModal(null)}>Cancel</Button>
            <Button disabled={busy || !fbFile} onClick={() => submitCred({ type: "firebase", platform: fbPlatform, rawContent: fbFile?.text })}>Save</Button>
          </div>
        </div>
      </Modal>
    </div>
  );
}
