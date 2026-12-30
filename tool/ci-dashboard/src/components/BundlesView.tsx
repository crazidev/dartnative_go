"use client";

import React, { useState } from "react";
import { CheckCircle2, Plus, Trash2 } from "lucide-react";
import { Badge, Button, Input, PillFileInput, RadioCard, SegmentedToggle, fileToBase64 } from "./ui";
import { authFetch } from "@/lib/firebase-client";

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function BundlesView({ vault, onRefresh }: { vault: any; onRefresh: () => Promise<void> }) {
  const [wizardOpen, setWizardOpen] = useState(false);
  const [step, setStep] = useState(1);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  const [bundleId, setBundleId] = useState("com.beatcodestudio.dartnativego");
  const [role, setRole] = useState<"main" | "extension">("main");
  const [parentBundleId, setParentBundleId] = useState("com.beatcodestudio.dartnativego");
  const [distType, setDistType] = useState<"app_store" | "ad_hoc" | "development" | "enterprise">("app_store");

  const [certTab, setCertTab] = useState("saved");
  const [certId, setCertId] = useState("");
  const [newCertFile, setNewCertFile] = useState<{ name: string; b64: string } | null>(null);
  const [newCertPass, setNewCertPass] = useState("");

  const [profTab, setProfTab] = useState("upload");
  const [profId, setProfId] = useState("");
  const [newProfFile, setNewProfFile] = useState<{ name: string; b64: string } | null>(null);

  const [pushKeyId, setPushKeyId] = useState("");
  const [ascKeyId, setAscKeyId] = useState("");
  const [fbId, setFbId] = useState("");

  const [andPkg, setAndPkg] = useState(vault.androidPackage?.packageName || "com.beatcodestudio.dngo");
  const [andKs, setAndKs] = useState(vault.androidPackage?.keystoreId || "");
  const [andSa, setAndSa] = useState(vault.androidPackage?.serviceAccountId || "");
  const [andFb, setAndFb] = useState(vault.androidPackage?.firebaseConfigId || "");
  const [andTrack, setAndTrack] = useState(vault.androidPackage?.defaultTrack || "internal");

  const filteredCerts = vault.certificates.filter((c: Record<string, string>) =>
    distType === "development" ? c.role === "development" : c.role === "distribution",
  );
  const filteredProfiles = vault.profiles.filter(
    (p: Record<string, string>) => (!bundleId || p.bundleId === bundleId) && p.distributionType === distType,
  );

  const handleNext = async () => {
    setErr("");
    if (step === 4 && certTab === "upload") {
      if (!newCertFile) return setErr("Select a .p12 certificate file.");
      setBusy(true);
      try {
        const res = await authFetch("/api/credentials", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            type: "apple_cert",
            role: distType === "development" ? "development" : "distribution",
            p12Base64: newCertFile.b64,
            password: newCertPass,
          }),
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error);
        setCertId(data.id);
        setCertTab("saved");
        await onRefresh();
      } catch (e) {
        setBusy(false);
        return setErr(e instanceof Error ? e.message : String(e));
      } finally {
        setBusy(false);
      }
    }

    if (step === 5 && profTab === "upload") {
      if (!newProfFile) return setErr("Select a .mobileprovision file.");
      setBusy(true);
      try {
        const res = await authFetch("/api/credentials", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            type: "mobileprovision",
            profileBase64: newProfFile.b64,
            expectedBundleId: bundleId,
            certificateId: certId || undefined,
          }),
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error);
        setProfId(data.id);
        setProfTab("saved");
        await onRefresh();
      } catch (e) {
        setBusy(false);
        return setErr(e instanceof Error ? e.message : String(e));
      } finally {
        setBusy(false);
      }
    }

    if (step < 8) {
      setStep(step + 1);
      return;
    }

    setBusy(true);
    try {
      const res = await authFetch("/api/credentials", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          type: "ios_bundle_binding",
          bundleId,
          role,
          parentBundleId: role === "extension" ? parentBundleId : "",
          distributionType: distType,
          certificateId: certId,
          profileId: profId,
          pushKeyId,
          ascKeyId,
          firebaseConfigId: fbId,
        }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error);
      await onRefresh();
      setWizardOpen(false);
      setStep(1);
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  const saveAndroid = async () => {
    setBusy(true);
    await authFetch("/api/credentials", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        type: "android_package_binding",
        packageName: andPkg,
        keystoreId: andKs,
        serviceAccountId: andSa,
        firebaseConfigId: andFb,
        defaultTrack: andTrack,
      }),
    });
    await onRefresh();
    setBusy(false);
  };

  return (
    <div className="space-y-8">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-xl font-semibold text-zinc-950">Project credentials &amp; app bundles</h2>
          <p className="text-xs text-zinc-500 mt-0.5">Each bundle binds its own certificate, provisioning profile, push key, ASC key, and Firebase config.</p>
        </div>
        <Button size="sm" onClick={() => { setWizardOpen(true); setStep(1); setErr(""); }}>
          <Plus className="w-3.5 h-3.5" /> New bundle identifier
        </Button>
      </div>

      {wizardOpen && (
        <div className="max-w-lg mx-auto rounded-3xl border border-zinc-200 bg-white overflow-hidden shadow-sm">
          <div className="flex items-center justify-between px-5 py-3.5 border-b border-zinc-100">
            <span className="text-sm font-semibold text-zinc-900">
              {["", "Intro", "Choose bundle identifier", "Choose distribution type", "Choose signing certificate", "Choose provisioning profile", "Apple Push Key (optional)", "App Store Connect API Key (optional)", "Firebase & Save"][step]}
            </span>
            <span className="text-xs text-zinc-500">Step {step} of 8</span>
          </div>

          <div className="p-5 space-y-4">
            {step === 1 && (
              <div className="space-y-3 text-sm text-zinc-700">
                <p>To configure credentials for a bundle identifier, prepare:</p>
                <ul className="list-disc pl-5 space-y-1 text-zinc-600">
                  <li>Bundle identifier (Main app or Widget extension)</li>
                  <li>Distribution type (App Store, Ad-hoc, Development, Enterprise)</li>
                  <li>Signing certificate (.p12) &amp; matching provisioning profile</li>
                  <li>Push Key, App Store Connect API Key &amp; Firebase plist (optional)</li>
                </ul>
              </div>
            )}

            {step === 2 && (
              <div className="space-y-3">
                <p className="text-xs text-zinc-500">Differentiate your app or extension target on Apple devices.</p>
                <Input value={bundleId} onChange={(e) => setBundleId(e.target.value)} placeholder="com.beatcodestudio.dartnativego" />
                <div className="grid grid-cols-2 gap-2">
                  <RadioCard selected={role === "main"} onClick={() => setRole("main")} title="Main App" />
                  <RadioCard selected={role === "extension"} onClick={() => setRole("extension")} title="Extension / Widget" />
                </div>
                {role === "extension" && (
                  <Input value={parentBundleId} onChange={(e) => setParentBundleId(e.target.value)} placeholder="Parent main bundle ID" />
                )}
              </div>
            )}

            {step === 3 && (
              <div className="space-y-2">
                <RadioCard selected={distType === "app_store"} onClick={() => setDistType("app_store")} title="App Store" subtitle="Distribute globally via the Apple App Store & TestFlight." />
                <RadioCard selected={distType === "ad_hoc"} onClick={() => setDistType("ad_hoc")} title="Ad-hoc" subtitle="Distribute to registered Apple devices via direct IPA / OTA." />
                <RadioCard selected={distType === "development"} onClick={() => setDistType("development")} title="Development" subtitle="Install on physical devices for development testing." />
                <RadioCard selected={distType === "enterprise"} onClick={() => setDistType("enterprise")} title="Enterprise" subtitle="Distribute apps internally across an organization." />
              </div>
            )}

            {step === 4 && (
              <div className="space-y-3">
                <SegmentedToggle
                  value={certTab}
                  onChange={setCertTab}
                  options={[
                    { value: "upload", label: "Upload new certificate" },
                    { value: "saved", label: "Choose saved certificate" },
                  ]}
                />
                {certTab === "upload" ? (
                  <div className="space-y-2.5">
                    <PillFileInput placeholder="DistributionCertificate.p12" fileName={newCertFile?.name} accept=".p12,.pfx" onSelectFile={async (f) => setNewCertFile({ name: f.name, b64: await fileToBase64(f) })} />
                    <Input type="password" placeholder="Certificate password" value={newCertPass} onChange={(e) => setNewCertPass(e.target.value)} />
                  </div>
                ) : (
                  <div className="space-y-2">
                    {filteredCerts.length === 0 ? (
                      <p className="text-xs text-zinc-400 py-3 text-center">No matching saved certificates. Switch to Upload new.</p>
                    ) : filteredCerts.map((c: Record<string, string>) => (
                      <RadioCard key={c.id} selected={certId === c.id} onClick={() => setCertId(c.id)} title={c.serialNumber} subtitle={`${c.commonName} · Team ${c.teamId || "None"} · exp ${c.expiresAt.slice(0, 10)}`} />
                    ))}
                  </div>
                )}
              </div>
            )}

            {step === 5 && (
              <div className="space-y-3">
                <SegmentedToggle
                  value={profTab}
                  onChange={setProfTab}
                  options={[
                    { value: "upload", label: "Upload new profile" },
                    { value: "saved", label: "Choose saved profile" },
                  ]}
                />
                {profTab === "upload" ? (
                  <PillFileInput placeholder="ProvisioningProfile.mobileprovision" fileName={newProfFile?.name} accept=".mobileprovision" onSelectFile={async (f) => setNewProfFile({ name: f.name, b64: await fileToBase64(f) })} />
                ) : (
                  <div className="space-y-2">
                    {filteredProfiles.length === 0 ? (
                      <p className="text-xs text-zinc-400 py-3 text-center">No saved profiles match {bundleId} ({distType}).</p>
                    ) : filteredProfiles.map((p: Record<string, unknown>) => (
                      <RadioCard key={String(p.id)} selected={profId === String(p.id)} onClick={() => setProfId(String(p.id))} title={String(p.name)} subtitle={`UUID ${String(p.uuid).slice(0, 12)}... · ${(p.udids as string[]).length} devices`} />
                    ))}
                  </div>
                )}
              </div>
            )}

            {step === 6 && (
              <div className="space-y-2">
                <RadioCard selected={pushKeyId === ""} onClick={() => setPushKeyId("")} title="Skip / None" />
                {vault.pushKeys.map((k: Record<string, string>) => (
                  <RadioCard key={k.id} selected={pushKeyId === k.id} onClick={() => setPushKeyId(k.id)} title={k.keyId} subtitle={`Team: ${k.teamName} (${k.teamId})`} />
                ))}
              </div>
            )}

            {step === 7 && (
              <div className="space-y-2">
                <RadioCard selected={ascKeyId === ""} onClick={() => setAscKeyId("")} title="Skip / None" />
                {vault.ascKeys.map((k: Record<string, string>) => (
                  <RadioCard key={k.id} selected={ascKeyId === k.id} onClick={() => setAscKeyId(k.id)} title={k.name} subtitle={`Key ${k.keyId} · Issuer ${k.issuerId || "Individual"}`} />
                ))}
              </div>
            )}

            {step === 8 && (
              <div className="space-y-2">
                <RadioCard selected={fbId === ""} onClick={() => setFbId("")} title="No Firebase plist bound" />
                {vault.firebaseConfigs.filter((f: Record<string, string>) => f.platform === "ios").map((f: Record<string, string>) => (
                  <RadioCard key={f.id} selected={fbId === f.id} onClick={() => setFbId(f.id)} title={f.projectId} subtitle={`Bundle: ${f.bundleOrPackage}`} />
                ))}
              </div>
            )}

            {err && <p className="text-xs text-red-600">{err}</p>}
          </div>

          <div className="flex items-center justify-between px-5 py-3.5 bg-zinc-50 border-t border-zinc-100">
            <Button variant="ghost" size="sm" onClick={() => (step === 1 ? setWizardOpen(false) : setStep(step - 1))}>
              {step === 1 ? "Cancel" : "Previous"}
            </Button>
            <Button size="sm" disabled={busy} onClick={handleNext}>
              {busy ? "Working..." : step === 8 ? "Save Bundle" : "Next"}
            </Button>
          </div>
        </div>
      )}

      {/* Existing iOS Bundles */}
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
        {vault.iosBundles.map((b: Record<string, unknown>) => {
          const slots = (b.slots || {}) as Record<string, { certificateId?: string; profileId?: string }>;
          return (
            <div key={String(b.id)} className="rounded-2xl border border-zinc-200 bg-white p-4 space-y-3">
              <div className="flex items-start justify-between gap-2">
                <div>
                  <div className="font-mono text-sm font-semibold text-zinc-950">{String(b.bundleId)}</div>
                  <div className="text-xs text-zinc-500 mt-0.5">{b.role === "extension" ? `Extension of ${b.parentBundleId}` : "Main iOS App"}</div>
                </div>
                <button
                  onClick={async () => { await authFetch(`/api/credentials?kind=bundle&id=${b.id}`, { method: "DELETE" }); await onRefresh(); }}
                  className="p-1.5 rounded-full text-zinc-400 hover:text-red-600 cursor-pointer"
                >
                  <Trash2 className="w-4 h-4" />
                </button>
              </div>
              <div className="space-y-1.5">
                {(["app_store", "ad_hoc", "development"] as const).map((dt) => {
                  const s = slots[dt];
                  const ready = Boolean(s?.certificateId && s?.profileId);
                  return (
                    <div key={dt} className="flex items-center justify-between text-xs px-3 py-2 rounded-xl bg-zinc-50">
                      <span className="font-medium capitalize text-zinc-800">{dt.replace("_", " ")}</span>
                      <Badge tone={ready ? "success" : "neutral"}>
                        {ready && <CheckCircle2 className="w-3 h-3" />}
                        {ready ? "Cert + Profile bound" : "Not configured"}
                      </Badge>
                    </div>
                  );
                })}
              </div>
            </div>
          );
        })}
      </div>

      {/* Android Package Binding */}
      <div className="rounded-2xl border border-zinc-200 bg-white p-5 space-y-4">
        <h3 className="text-base font-semibold text-zinc-950">Android Package &amp; Play Store Channels</h3>
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <div>
            <label className="text-xs font-medium text-zinc-600 block mb-1">Application ID</label>
            <Input value={andPkg} onChange={(e) => setAndPkg(e.target.value)} />
          </div>
          <div>
            <label className="text-xs font-medium text-zinc-600 block mb-1">Default Play Channel</label>
            <select value={andTrack} onChange={(e) => setAndTrack(e.target.value)} className="w-full h-11 px-4 rounded-full border border-zinc-200 bg-white text-sm">
              <option value="internal">Internal testing</option>
              <option value="alpha">Closed testing (alpha)</option>
              <option value="beta">Open testing (beta)</option>
              <option value="production">Production</option>
            </select>
          </div>
          <div>
            <label className="text-xs font-medium text-zinc-600 block mb-1">Upload Keystore</label>
            <select value={andKs} onChange={(e) => setAndKs(e.target.value)} className="w-full h-11 px-4 rounded-full border border-zinc-200 bg-white text-sm">
              <option value="">-- Select keystore --</option>
              {vault.androidKeystores.map((k: Record<string, string>) => <option key={k.id} value={k.id}>{k.alias}</option>)}
            </select>
          </div>
          <div>
            <label className="text-xs font-medium text-zinc-600 block mb-1">Google Play Service Account</label>
            <select value={andSa} onChange={(e) => setAndSa(e.target.value)} className="w-full h-11 px-4 rounded-full border border-zinc-200 bg-white text-sm">
              <option value="">-- Select service account --</option>
              {vault.serviceAccounts.map((s: Record<string, string>) => <option key={s.id} value={s.id}>{s.clientEmail}</option>)}
            </select>
          </div>
          <div className="sm:col-span-2">
            <label className="text-xs font-medium text-zinc-600 block mb-1">Firebase Android Config (google-services.json)</label>
            <select value={andFb} onChange={(e) => setAndFb(e.target.value)} className="w-full h-11 px-4 rounded-full border border-zinc-200 bg-white text-sm">
              <option value="">-- Select Firebase config --</option>
              {vault.firebaseConfigs.filter((f: Record<string, string>) => f.platform === "android").map((f: Record<string, string>) => (
                <option key={f.id} value={f.id}>{f.projectId} ({f.bundleOrPackage})</option>
              ))}
            </select>
          </div>
        </div>
        <div className="flex justify-end">
          <Button size="sm" disabled={busy} onClick={saveAndroid}>Save Android Config</Button>
        </div>
      </div>
    </div>
  );
}
