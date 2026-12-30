"use client";

import React, { useCallback, useEffect, useState } from "react";
import { Boxes, KeyRound, PackageCheck, Play, Shield } from "lucide-react";
import { ArtifactsView } from "@/components/ArtifactsView";
import { BundlesView } from "@/components/BundlesView";
import { CredentialsView } from "@/components/CredentialsView";
import { EnvVaultView } from "@/components/EnvVaultView";
import { WorkflowsView } from "@/components/WorkflowsView";

const TABS = [
  { id: "credentials", label: "Credentials", icon: Shield },
  { id: "bundles", label: "App Bundles", icon: Boxes },
  { id: "env", label: "Env & Sync", icon: KeyRound },
  { id: "workflows", label: "Workflows", icon: Play },
  { id: "artifacts", label: "IPAs & OTA", icon: PackageCheck },
] as const;

export default function DashboardPage() {
  const [tab, setTab] = useState<(typeof TABS)[number]["id"]>("credentials");
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [state, setState] = useState<{ vault: any; manifest: any } | null>(null);

  const load = useCallback(async () => {
    const res = await fetch("/api/vault", { cache: "no-store" });
    if (res.ok) setState(await res.json());
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  return (
    <div className="min-h-screen bg-zinc-50">
      <header className="sticky top-0 z-30 bg-white/90 backdrop-blur border-b border-zinc-200">
        <div className="max-w-5xl mx-auto px-4 py-3 flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-2.5">
            <div className="w-8 h-8 rounded-xl bg-zinc-950 text-white font-bold text-sm flex items-center justify-center">D</div>
            <div>
              <div className="text-sm font-semibold text-zinc-950 leading-tight">DartNative Go</div>
              <div className="text-xs text-zinc-500">CI/CD Control Plane &amp; Secret Broker</div>
            </div>
          </div>

          <nav className="flex items-center gap-1 overflow-x-auto pb-0.5">
            {TABS.map((t) => {
              const Icon = t.icon;
              const active = tab === t.id;
              return (
                <button
                  key={t.id}
                  onClick={() => setTab(t.id)}
                  className={`inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-full text-xs font-medium whitespace-nowrap transition-colors cursor-pointer ${
                    active ? "bg-zinc-950 text-white" : "text-zinc-600 hover:bg-zinc-100"
                  }`}
                >
                  <Icon className="w-3.5 h-3.5" />
                  {t.label}
                </button>
              );
            })}
          </nav>
        </div>
      </header>

      <main className="max-w-5xl mx-auto px-4 py-6">
        {!state ? (
          <div className="py-16 text-center text-sm text-zinc-400">Loading encrypted vault...</div>
        ) : (
          <>
            {tab === "credentials" && <CredentialsView vault={state.vault} onRefresh={load} />}
            {tab === "bundles" && <BundlesView vault={state.vault} onRefresh={load} />}
            {tab === "env" && <EnvVaultView vault={state.vault} manifest={state.manifest} onRefresh={load} />}
            {tab === "workflows" && <WorkflowsView />}
            {tab === "artifacts" && <ArtifactsView />}
          </>
        )}
      </main>
    </div>
  );
}
