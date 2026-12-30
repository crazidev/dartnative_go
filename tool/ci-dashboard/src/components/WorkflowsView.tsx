"use client";

import React, { useEffect, useState } from "react";
import { ExternalLink, Play, RefreshCw } from "lucide-react";
import { Badge, Button, Input } from "./ui";
import { authFetch } from "@/lib/firebase-client";

const PRESETS = {
  github: [
    { id: "ios-build-unsigned.yml", label: "iOS Build (Unsigned IPA)" },
    { id: "ios-publish-appdrop.yml", label: "iOS Publish → AppDrop" },
    { id: "ios-resign.yml", label: "iOS Re-sign & Upload (Ad Hoc / App Store)" },
    { id: "android-build.yml", label: "Android Build (AAB + Universal APK)" },
    { id: "android-publish-play.yml", label: "Android Publish → Google Play" },
    { id: "code-push.yml", label: "CodePush OTA Patch" },
    { id: "cli.yml", label: "CLI Binaries + dartpub.dev" },
    { id: "release.yml", label: "Unified Release (v*)" },
    { id: "test.yml", label: "Analyze & Host Tests" },
  ],
  codemagic: [
    { id: "ios-appstore", label: "iOS App Store (CodePush Release)" },
    { id: "ios-adhoc", label: "iOS Ad Hoc IPA" },
    { id: "ios-patch", label: "iOS CodePush Patch" },
    { id: "android-release", label: "Android Release (AAB + APK)" },
  ],
  eas: [
    { id: "ios-build-and-distribute.yml", label: "iOS Build & Distribute (EAS)" },
    { id: "android-build.yml", label: "Android Build (EAS)" },
    { id: "code-push.yml", label: "CodePush Patch (EAS)" },
  ],
};

export function WorkflowsView() {
  const [provider, setProvider] = useState<"github" | "codemagic" | "eas">("github");
  const [workflow, setWorkflow] = useState(PRESETS.github[0].id);
  const [ref, setRef] = useState("main");
  const [extraJson, setExtraJson] = useState("{}");
  const [runs, setRuns] = useState<Array<Record<string, string>>>([]);
  const [status, setStatus] = useState("");
  const [busy, setBusy] = useState(false);

  const loadRuns = async () => {
    const res = await authFetch("/api/workflows");
    const data = await res.json();
    setRuns(data.runs || []);
  };

  useEffect(() => {
    loadRuns().catch(() => {});
  }, []);

  const trigger = async (p: "github" | "codemagic" | "eas", wf: string, inputs: Record<string, string> = {}) => {
    setBusy(true);
    setStatus("");
    try {
      const res = await authFetch("/api/workflows", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ provider: p, workflow: wf, ref, inputs }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      setStatus(data.message || "Triggered");
      await loadRuns();
    } catch (e) {
      setStatus(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-6">
      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <h2 className="text-base font-semibold text-zinc-950">Trigger Workflow on Any Platform</h2>
        <div className="flex gap-2">
          {(["github", "codemagic", "eas"] as const).map((p) => (
            <Button
              key={p}
              size="sm"
              variant={provider === p ? "primary" : "outline"}
              onClick={() => { setProvider(p); setWorkflow(PRESETS[p][0].id); }}
            >
              {p === "github" ? "GitHub Actions" : p === "codemagic" ? "CodeMagic" : "Expo EAS"}
            </Button>
          ))}
        </div>
        <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
          <select value={workflow} onChange={(e) => setWorkflow(e.target.value)} className="h-11 px-4 rounded-full border border-zinc-200 bg-white text-sm">
            {PRESETS[provider].map((w) => <option key={w.id} value={w.id}>{w.label}</option>)}
          </select>
          <Input value={ref} onChange={(e) => setRef(e.target.value)} placeholder="Branch or tag (main)" />
          <Input value={extraJson} onChange={(e) => setExtraJson(e.target.value)} placeholder='Inputs JSON e.g. {"mode":"ad_hoc"}' />
        </div>
        <div className="flex items-center justify-between gap-2">
          <span className="text-xs text-zinc-600">{status}</span>
          <Button
            size="sm"
            disabled={busy}
            onClick={() => {
              let parsed: Record<string, string> = {};
              try { parsed = JSON.parse(extraJson || "{}"); } catch {}
              trigger(provider, workflow, parsed);
            }}
          >
            <Play className="w-3.5 h-3.5" /> Run Workflow
          </Button>
        </div>
      </section>

      <section className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <div className="flex items-center justify-between">
          <h3 className="text-base font-semibold text-zinc-950">Recent Runs &amp; Smart Chain Actions</h3>
          <Button size="sm" variant="outline" onClick={loadRuns}><RefreshCw className="w-3.5 h-3.5" /> Refresh</Button>
        </div>
        <div className="divide-y divide-zinc-100">
          {runs.length === 0 ? (
            <p className="py-6 text-xs text-zinc-400 text-center">Connect GitHub or CodeMagic API tokens in Env &amp; Sync to view live runs.</p>
          ) : runs.map((r) => (
            <div key={`${r.provider}-${r.id}`} className="py-3 flex flex-wrap items-center justify-between gap-3">
              <div>
                <div className="flex items-center gap-2">
                  <Badge>{r.provider}</Badge>
                  <span className="text-sm font-medium text-zinc-900">{r.name}</span>
                  <Badge tone={r.status === "success" || r.status === "finished" ? "success" : r.status === "failure" || r.status === "failed" ? "error" : "warning"}>
                    {r.status}
                  </Badge>
                </div>
                <div className="text-xs text-zinc-500 mt-0.5">
                  Run #{r.id} · branch <code className="font-mono">{r.branch}</code> · {r.createdAt.slice(0, 19).replace("T", " ")}
                </div>
              </div>
              <div className="flex flex-wrap items-center gap-1.5">
                {r.provider === "github" && r.workflow === "ios-build-unsigned.yml" && r.status === "success" && (
                  <>
                    <Button size="sm" variant="outline" onClick={() => trigger("github", "ios-publish-appdrop.yml", { run_id: r.id })}>
                      → AppDrop
                    </Button>
                    <Button size="sm" variant="outline" onClick={() => trigger("github", "ios-resign.yml", { source: "artifact", run_id: r.id, mode: "ad_hoc" })}>
                      → Re-sign Ad Hoc
                    </Button>
                    <Button size="sm" variant="outline" onClick={() => trigger("github", "ios-resign.yml", { source: "artifact", run_id: r.id, mode: "app_store" })}>
                      → TestFlight
                    </Button>
                  </>
                )}
                {r.provider === "github" && r.workflow === "android-build.yml" && r.status === "success" && (
                  <Button size="sm" variant="outline" onClick={() => trigger("github", "android-publish-play.yml", { run_id: r.id, play_track: "internal" })}>
                    → Play Internal
                  </Button>
                )}
                {r.url && (
                  <a href={r.url} target="_blank" rel="noreferrer" className="p-2 rounded-full text-zinc-400 hover:text-zinc-900">
                    <ExternalLink className="w-4 h-4" />
                  </a>
                )}
              </div>
            </div>
          ))}
        </div>
      </section>
    </div>
  );
}
