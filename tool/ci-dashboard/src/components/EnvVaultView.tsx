"use client";

import React, { useState } from "react";
import { CheckCircle2, Copy, KeyRound, RefreshCw, ShieldCheck, Trash2 } from "lucide-react";
import { Badge, Button, Input } from "./ui";
import { authFetch } from "@/lib/firebase-client";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function EnvVaultView({ vault, manifest, onRefresh }: { vault: any; manifest: any; onRefresh: () => Promise<void> }) {
  const [ghRepo, setGhRepo] = useState(vault.connections.githubRepo || "crazidev/dartnative_go");
  const [ghToken, setGhToken] = useState("");
  const [cmAppId, setCmAppId] = useState(vault.connections.codemagicAppId || "");
  const [cmToken, setCmToken] = useState("");
  const [expoProj, setExpoProj] = useState(vault.connections.expoProjectId || "");
  const [expoToken, setExpoToken] = useState("");
  const [vaultUrl, setVaultUrl] = useState(vault.connections.vaultPublicUrl || "");

  const [envKey, setEnvKey] = useState("");
  const [envVal, setEnvVal] = useState("");
  const [tokName, setTokName] = useState("GitHub + CodeMagic + EAS");
  const [tokScopes, setTokScopes] = useState<string[]>(["*"]);
  const [createdToken, setCreatedToken] = useState("");

  const [auditRows, setAuditRows] = useState<Array<{ key: string; kind: string; vault: boolean; github: boolean }>>([]);
  const [syncLog, setSyncLog] = useState<Array<{ target: string; key: string; status: string; detail?: string }>>([]);
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState(false);

  const saveConnections = async () => {
    setBusy(true);
    setMsg("");
    await authFetch("/api/vault", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        action: "save_connections",
        connections: {
          githubRepo: ghRepo,
          githubToken: ghToken || undefined,
          codemagicAppId: cmAppId,
          codemagicToken: cmToken || undefined,
          expoProjectId: expoProj,
          expoToken: expoToken || undefined,
          vaultPublicUrl: vaultUrl,
        },
      }),
    });
    setGhToken(""); setCmToken(""); setExpoToken("");
    await onRefresh();
    setMsg("Provider connections saved.");
    setBusy(false);
  };

  const saveEnv = async () => {
    if (!envKey.trim()) return;
    setBusy(true);
    await authFetch("/api/vault", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "set_env", key: envKey.trim(), value: envVal }),
    });
    setEnvKey(""); setEnvVal("");
    await onRefresh();
    setBusy(false);
  };

  const issueToken = async () => {
    setBusy(true);
    const res = await authFetch("/api/vault", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "create_token", name: tokName, scopes: tokScopes }),
    });
    const data = await res.json();
    if (data.plainToken) setCreatedToken(data.plainToken);
    await onRefresh();
    setBusy(false);
  };

  const runAudit = async () => {
    setBusy(true);
    const res = await authFetch("/api/sync", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "audit" }),
    });
    const data = await res.json();
    if (data.rows) setAuditRows(data.rows);
    setBusy(false);
  };

  const runSync = async (mode: "bootstrap" | "full") => {
    setBusy(true);
    setSyncLog([]);
    const res = await authFetch("/api/sync", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action: "sync", mode, bootstrapToken: createdToken || undefined }),
    });
    const data = await res.json();
    setSyncLog(data.results || []);
    setBusy(false);
  };

  const allScopes = ["*", ...Object.keys(manifest.scopes || {})];

  return (
    <div className="space-y-8">
      {/* Provider Connections */}
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-base font-semibold text-zinc-950">Provider API Connections &amp; Broker URL</h2>
          <div className="flex gap-1.5">
            <Badge tone={vault.connections.githubConnected ? "success" : "neutral"}>GitHub {vault.connections.githubConnected ? "Connected" : "Off"}</Badge>
            <Badge tone={vault.connections.codemagicConnected ? "success" : "neutral"}>CodeMagic {vault.connections.codemagicConnected ? "Connected" : "Off"}</Badge>
            <Badge tone={vault.connections.expoConnected ? "success" : "neutral"}>Expo {vault.connections.expoConnected ? "Connected" : "Off"}</Badge>
          </div>
        </div>
        <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
          <Input placeholder="GitHub repo (owner/repo)" value={ghRepo} onChange={(e) => setGhRepo(e.target.value)} />
          <Input type="password" placeholder="GitHub PAT (repo + workflow)" value={ghToken} onChange={(e) => setGhToken(e.target.value)} />
          <Input placeholder="CodeMagic App ID" value={cmAppId} onChange={(e) => setCmAppId(e.target.value)} />
          <Input type="password" placeholder="CodeMagic API Token" value={cmToken} onChange={(e) => setCmToken(e.target.value)} />
          <Input placeholder="Expo Project ID" value={expoProj} onChange={(e) => setExpoProj(e.target.value)} />
          <Input type="password" placeholder="Expo Robot / Access Token" value={expoToken} onChange={(e) => setExpoToken(e.target.value)} />
          <div className="md:col-span-2">
            <Input placeholder="Public HTTPS Broker URL (e.g. https://ci.yourdomain.com)" value={vaultUrl} onChange={(e) => setVaultUrl(e.target.value)} />
          </div>
        </div>
        <div className="flex items-center justify-between">
          <span className="text-xs text-emerald-700">{msg}</span>
          <Button size="sm" disabled={busy} onClick={saveConnections}>Save Connections</Button>
        </div>
      </section>

      {/* Scoped CI_VAULT_TOKEN Broker */}
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <div className="flex items-center gap-2">
          <ShieldCheck className="w-4 h-4 text-zinc-900" />
          <h3 className="text-base font-semibold text-zinc-950">Scoped Runtime Pull Tokens (CI_VAULT_TOKEN)</h3>
        </div>
        <p className="text-xs text-zinc-500">
          CI jobs call <code className="font-mono text-zinc-800">./tool/ci.sh pull-env --scope &lt;scope&gt;</code> against <code className="font-mono text-zinc-800">POST /api/v1/secrets/pull</code>. Secrets are masked and wiped on exit.
        </p>
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <Input placeholder="Token label" value={tokName} onChange={(e) => setTokName(e.target.value)} />
          <div className="flex flex-wrap gap-1.5 items-center">
            {allScopes.map((s) => {
              const active = tokScopes.includes(s);
              return (
                <button
                  key={s}
                  type="button"
                  onClick={() => setTokScopes(active ? tokScopes.filter((x) => x !== s) : [...tokScopes, s])}
                  className={`px-2.5 py-1 rounded-full text-xs border cursor-pointer ${active ? "bg-zinc-950 text-white border-zinc-950" : "bg-white text-zinc-600 border-zinc-200"}`}
                >
                  {s}
                </button>
              );
            })}
          </div>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button size="sm" disabled={busy} onClick={issueToken}><KeyRound className="w-3.5 h-3.5" /> Generate Token</Button>
          {createdToken && (
            <Button size="sm" variant="outline" disabled={busy} onClick={() => runSync("bootstrap")}>
              Sync Bootstrap (URL + Token) to All Platforms
            </Button>
          )}
        </div>
        {createdToken && (
          <div className="p-3 rounded-2xl bg-amber-50 border border-amber-200 flex items-center justify-between gap-2">
            <code className="text-xs font-mono text-amber-950 break-all">{createdToken}</code>
            <Button size="sm" variant="outline" onClick={() => navigator.clipboard.writeText(createdToken)}><Copy className="w-3.5 h-3.5" /> Copy</Button>
          </div>
        )}
        {vault.pullTokens.length > 0 && (
          <div className="divide-y divide-zinc-100 border border-zinc-100 rounded-xl">
            {vault.pullTokens.map((t: Record<string, unknown>) => (
              <div key={String(t.id)} className="px-3.5 py-2.5 flex items-center justify-between text-xs">
                <div>
                  <span className="font-medium text-zinc-900">{String(t.name)}</span>{" "}
                  <span className="font-mono text-zinc-500">({String(t.prefix)}...)</span>
                  <div className="text-zinc-500">Scopes: {(t.scopes as string[]).join(", ")}</div>
                </div>
                {t.revoked ? (
                  <Badge tone="error">Revoked</Badge>
                ) : (
                  <Button size="sm" variant="ghost" onClick={async () => {
                    await authFetch("/api/vault", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ action: "revoke_token", tokenId: t.id }) });
                    await onRefresh();
                  }}>Revoke</Button>
                )}
              </div>
            ))}
          </div>
        )}
      </section>

      {/* Env Editor + Multi-Platform Sync */}
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="text-base font-semibold text-zinc-950">Environment Variables &amp; Multi-Platform Sync</h3>
          <div className="flex gap-2">
            <Button size="sm" variant="outline" disabled={busy} onClick={runAudit}><RefreshCw className="w-3.5 h-3.5" /> Check Drift</Button>
            <Button size="sm" disabled={busy} onClick={() => runSync("full")}>Sync All to GitHub · CodeMagic · EAS</Button>
          </div>
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-3 gap-2">
          <Input list="manifest-keys" placeholder="KEY (e.g. DN_LICENSE_KEY)" value={envKey} onChange={(e) => setEnvKey(e.target.value)} />
          <datalist id="manifest-keys">
            {manifest.entries.map((e: { key: string }) => <option key={e.key} value={e.key} />)}
          </datalist>
          <Input type="password" placeholder="Value" value={envVal} onChange={(e) => setEnvVal(e.target.value)} />
          <Button size="md" disabled={busy || !envKey} onClick={saveEnv}>Save Env / Secret</Button>
        </div>

        <div className="rounded-2xl border border-zinc-100 overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="border-b border-zinc-100 text-zinc-500">
              <tr>
                <th className="py-2.5 px-3 font-medium">Key</th>
                <th className="py-2.5 px-3 font-medium">Vault</th>
                <th className="py-2.5 px-3 font-medium">GitHub</th>
                <th className="py-2.5 px-3 text-right font-medium">Remove</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-zinc-100">
              {(auditRows.length > 0 ? auditRows : manifest.entries.map((e: { key: string; kind: string }) => ({
                key: e.key,
                kind: e.kind,
                vault: vault.envKeysSet.includes(e.key),
                github: false,
              }))).map((r: { key: string; kind: string; vault: boolean; github: boolean }) => (
                <tr key={r.key}>
                  <td className="py-2.5 px-3 font-mono text-zinc-900">{r.key}</td>
                  <td className="py-2.5 px-3"><Badge tone={r.vault ? "success" : "neutral"}>{r.vault ? <><CheckCircle2 className="w-3 h-3" /> Set</> : "Empty"}</Badge></td>
                  <td className="py-2.5 px-3"><Badge tone={r.github ? "success" : "neutral"}>{auditRows.length ? (r.github ? "Synced" : "Missing") : "Click Check Drift"}</Badge></td>
                  <td className="py-2.5 px-3 text-right">
                    <button onClick={async () => {
                      await authFetch("/api/vault", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ action: "delete_env", key: r.key }) });
                      await onRefresh();
                    }} className="text-zinc-400 hover:text-red-600 cursor-pointer"><Trash2 className="w-3.5 h-3.5" /></button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>

        {syncLog.length > 0 && (
          <div className="p-3 rounded-xl bg-zinc-50 border border-zinc-200 text-xs font-mono space-y-1 max-h-48 overflow-y-auto">
            {syncLog.map((s, idx) => (
              <div key={idx} className={s.status === "error" ? "text-red-600" : "text-emerald-700"}>
                [{s.target}] {s.key}: {s.status} {s.detail || ""}
              </div>
            ))}
          </div>
        )}
      </section>
    </div>
  );
}
