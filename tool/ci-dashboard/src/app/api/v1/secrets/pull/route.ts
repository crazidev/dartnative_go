import { NextResponse } from "next/server";
import { readVault, resolveSecretsForScope, verifyPullToken, writeVault } from "@/lib/vault";

export async function POST(req: Request) {
  try {
    const auth = req.headers.get("authorization") || "";
    const bearer = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
    if (!bearer) {
      return NextResponse.json({ error: "Missing Bearer token" }, { status: 401 });
    }

    const vault = readVault();
    const token = verifyPullToken(vault, bearer);
    if (!token) {
      return NextResponse.json({ error: "Invalid or revoked CI_VAULT_TOKEN" }, { status: 403 });
    }

    const body = (await req.json()) as {
      scope?: string;
      platform?: string;
      ref?: string;
      runId?: string;
    };
    const scope = (body.scope || "").trim();
    if (!scope) {
      return NextResponse.json({ error: "scope is required" }, { status: 400 });
    }
    if (!token.scopes.includes("*") && !token.scopes.includes(scope)) {
      return NextResponse.json(
        { error: `Token '${token.name}' is not authorized for scope '${scope}'` },
        { status: 403 },
      );
    }

    const secrets = resolveSecretsForScope(vault, scope);
    token.lastUsedAt = new Date().toISOString();
    vault.pullAudit.unshift({
      timestamp: token.lastUsedAt,
      tokenName: token.name,
      scope,
      platform: body.platform || "unknown",
      ref: body.ref || "",
      runId: body.runId || "",
      keysDelivered: Object.keys(secrets).length,
    });
    vault.pullAudit = vault.pullAudit.slice(0, 100);
    writeVault(vault);

    return NextResponse.json(
      { scope, secrets },
      { headers: { "Cache-Control": "no-store" } },
    );
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
