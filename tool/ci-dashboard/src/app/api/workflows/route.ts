import { NextResponse } from "next/server";
import { requireOperatorAuth } from "@/lib/firebase-admin";
import {
  codemagicListBuilds,
  codemagicTriggerBuild,
  expoDispatchWorkflow,
  githubDispatchWorkflow,
  githubListRuns,
} from "@/lib/providers";
import { readVault } from "@/lib/vault";

export async function GET(req: Request) {
  const auth = await requireOperatorAuth(req);
  if (!auth.ok) return NextResponse.json({ error: auth.error }, { status: auth.status });
  const vault = await readVault();
  const runs: Array<Record<string, unknown>> = [];
  const errors: Record<string, string> = {};

  if (vault.connections.githubToken) {
    try { runs.push(...(await githubListRuns(vault.connections))); }
    catch (e) { errors.github = e instanceof Error ? e.message : String(e); }
  }
  if (vault.connections.codemagicToken && vault.connections.codemagicAppId) {
    try { runs.push(...(await codemagicListBuilds(vault.connections))); }
    catch (e) { errors.codemagic = e instanceof Error ? e.message : String(e); }
  }

  runs.sort((a, b) => String(b.createdAt || "").localeCompare(String(a.createdAt || "")));
  return NextResponse.json({ runs, errors });
}

export async function POST(req: Request) {
  const auth = await requireOperatorAuth(req);
  if (!auth.ok) return NextResponse.json({ error: auth.error }, { status: auth.status });
  try {
    const body = (await req.json()) as {
      provider: "github" | "codemagic" | "eas";
      workflow: string;
      ref?: string;
      inputs?: Record<string, string>;
    };
    const vault = await readVault();
    const ref = body.ref || "main";
    const inputs = body.inputs || {};

    if (body.provider === "github") {
      await githubDispatchWorkflow(vault.connections, body.workflow, ref, inputs);
      return NextResponse.json({ ok: true, message: `Dispatched GitHub workflow ${body.workflow} on ${ref}` });
    }
    if (body.provider === "codemagic") {
      const res = await codemagicTriggerBuild(vault.connections, body.workflow, ref, inputs);
      return NextResponse.json({ ok: true, message: `Started CodeMagic workflow ${body.workflow} on ${ref}`, res });
    }
    if (body.provider === "eas") {
      const res = await expoDispatchWorkflow(vault.connections, body.workflow, ref, inputs);
      return NextResponse.json({ ok: true, message: `Dispatched Expo EAS workflow ${body.workflow} on ${ref}`, res });
    }
    return NextResponse.json({ error: "Unknown provider" }, { status: 400 });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
