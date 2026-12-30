import { NextResponse } from "next/server";
import { requireOperatorAuth } from "@/lib/firebase-admin";
import {
  codemagicUpsertVar,
  expoUpsertEnv,
  githubListEnvKeys,
  githubUpsertSecret,
  githubUpsertVariable,
} from "@/lib/providers";
import { buildEffectiveEnvMap, readManifest, readVault } from "@/lib/vault";

export async function POST(req: Request) {
  const auth = await requireOperatorAuth(req);
  if (!auth.ok) return NextResponse.json({ error: auth.error }, { status: auth.status });
  try {
    const body = (await req.json()) as {
      action: "audit" | "sync";
      targets?: Array<"github" | "codemagic" | "eas">;
      mode?: "bootstrap" | "full";
      bootstrapToken?: string;
    };
    const vault = await readVault();
    const manifest = readManifest();
    const effective = buildEffectiveEnvMap(vault);
    if (body.bootstrapToken) effective.CI_VAULT_TOKEN = body.bootstrapToken;

    if (body.action === "audit") {
      let gh = { secrets: [] as string[], variables: [] as string[], error: "" };
      if (vault.connections.githubToken) {
        try {
          gh = { ...(await githubListEnvKeys(vault.connections)), error: "" };
        } catch (e) {
          gh.error = e instanceof Error ? e.message : String(e);
        }
      }
      const rows = manifest.entries.map((e) => ({
        key: e.key,
        kind: e.kind,
        category: e.category,
        description: e.description,
        vault: Boolean(effective[e.key]),
        github: gh.secrets.includes(e.key) || gh.variables.includes(e.key),
      }));
      return NextResponse.json({ ok: true, rows, githubError: gh.error });
    }

    const targets = body.targets || ["github", "codemagic", "eas"];
    const entries =
      body.mode === "bootstrap"
        ? manifest.entries.filter((e) => e.key === "CI_VAULT_URL" || e.key === "CI_VAULT_TOKEN")
        : manifest.entries;

    const results: Array<{ target: string; key: string; status: "synced" | "skipped" | "error"; detail?: string }> = [];

    for (const entry of entries) {
      const val = effective[entry.key];
      if (!val) continue;

      if (targets.includes("github") && entry.github && vault.connections.githubToken) {
        try {
          if (entry.github === "secret") await githubUpsertSecret(vault.connections, entry.key, val);
          else await githubUpsertVariable(vault.connections, entry.key, val);
          results.push({ target: "github", key: entry.key, status: "synced" });
        } catch (e) {
          results.push({ target: "github", key: entry.key, status: "error", detail: e instanceof Error ? e.message : String(e) });
        }
      }
      if (targets.includes("codemagic") && entry.codemagic && vault.connections.codemagicToken && vault.connections.codemagicAppId) {
        try {
          await codemagicUpsertVar(vault.connections, entry.key, val, entry.codemagic.group, entry.codemagic.secure);
          results.push({ target: "codemagic", key: entry.key, status: "synced" });
        } catch (e) {
          results.push({ target: "codemagic", key: entry.key, status: "error", detail: e instanceof Error ? e.message : String(e) });
        }
      }
      if (targets.includes("eas") && entry.eas && vault.connections.expoToken) {
        try {
          await expoUpsertEnv(vault.connections, entry.key, val, entry.eas.environments, entry.eas.visibility);
          results.push({ target: "eas", key: entry.key, status: "synced" });
        } catch (e) {
          results.push({ target: "eas", key: entry.key, status: "error", detail: e instanceof Error ? e.message : String(e) });
        }
      }
    }

    return NextResponse.json({ ok: true, results });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
