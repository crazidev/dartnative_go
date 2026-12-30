"use client";

import React, { useCallback, useEffect, useState } from "react";
import { onAuthStateChanged, type User } from "firebase/auth";
import { Boxes, KeyRound, LogIn, LogOut, PackageCheck, Play, Shield } from "lucide-react";
import { ArtifactsView } from "@/components/ArtifactsView";
import { BundlesView } from "@/components/BundlesView";
import { CredentialsView } from "@/components/CredentialsView";
import { EnvVaultView } from "@/components/EnvVaultView";
import { WorkflowsView } from "@/components/WorkflowsView";
import { Button } from "@/components/ui";
import { auth, authFetch, signInWithGoogle, signOutUser } from "@/lib/firebase-client";

const TABS = [
  { id: "credentials", label: "Credentials", icon: Shield },
  { id: "bundles", label: "App Bundles", icon: Boxes },
  { id: "env", label: "Env & Sync", icon: KeyRound },
  { id: "workflows", label: "Workflows", icon: Play },
  { id: "artifacts", label: "IPAs & OTA", icon: PackageCheck },
] as const;

export default function DashboardPage() {
  const [tab, setTab] = useState<(typeof TABS)[number]["id"]>("credentials");
  const [user, setUser] = useState<User | null>(null);
  const [authReady, setAuthReady] = useState(false);
  const [authErr, setAuthErr] = useState("");
  const [needsSignIn, setNeedsSignIn] = useState(false);
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [state, setState] = useState<{ vault: any; manifest: any } | null>(null);

  const load = useCallback(async () => {
    const res = await authFetch("/api/vault", { cache: "no-store" });
    if (res.status === 401 || res.status === 403) {
      const data = await res.json().catch(() => ({}));
      setNeedsSignIn(true);
      setAuthErr(data.error || "Sign in with Google to continue.");
      setState(null);
      return;
    }
    if (res.ok) {
      setNeedsSignIn(false);
      setAuthErr("");
      setState(await res.json());
    }
  }, []);

  useEffect(() => {
    return onAuthStateChanged(auth, (u) => {
      setUser(u);
      setAuthReady(true);
      load();
    });
  }, [load]);

  const handleSignIn = async () => {
    setAuthErr("");
    try {
      await signInWithGoogle();
      await load();
    } catch (e) {
      setAuthErr(e instanceof Error ? e.message : String(e));
    }
  };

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

          <div className="flex items-center gap-2 overflow-x-auto pb-0.5">
            <nav className="flex items-center gap-1">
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

            {authReady && (
              user ? (
                <Button size="sm" variant="outline" onClick={signOutUser}>
                  <LogOut className="w-3.5 h-3.5" /> Sign out
                </Button>
              ) : (
                <Button size="sm" onClick={handleSignIn}>
                  <LogIn className="w-3.5 h-3.5" /> Sign in
                </Button>
              )
            )}
          </div>
        </div>
      </header>

      <main className="max-w-5xl mx-auto px-4 py-6">
        {needsSignIn ? (
          <div className="max-w-md mx-auto my-12 rounded-3xl border border-zinc-200 bg-white p-6 text-center space-y-4">
            <div className="w-11 h-11 rounded-2xl bg-zinc-950 text-white font-bold flex items-center justify-center mx-auto">D</div>
            <h1 className="text-lg font-semibold text-zinc-950">Sign in to DartNative Go CI/CD</h1>
            <p className="text-xs text-zinc-500">
              Sign in with your verified Google account to manage Apple/Android signing credentials, sync secrets, and trigger builds.
            </p>
            {authErr && <p className="text-xs text-red-600">{authErr}</p>}
            <div className="flex flex-col gap-2">
              <Button onClick={handleSignIn}><LogIn className="w-4 h-4" /> Continue with Google</Button>
              {typeof window !== "undefined" && window.self !== window.top && (
                <a href={window.location.href} target="_blank" rel="noopener noreferrer" className="text-xs text-blue-600 underline">
                  Open in Browser to Sign In
                </a>
              )}
            </div>
          </div>
        ) : !state ? (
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
