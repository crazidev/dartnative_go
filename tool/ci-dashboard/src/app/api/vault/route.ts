import { NextResponse } from "next/server";
import { createPullToken, readManifest, readVault, sanitizeVaultForClient, writeVault } from "@/lib/vault";

export async function GET() {
  const vault = readVault();
  const manifest = readManifest();
  return NextResponse.json({
    vault: sanitizeVaultForClient(vault),
    manifest,
  });
}

export async function POST(req: Request) {
  try {
    const body = (await req.json()) as {
      action:
        | "toggle_protect"
        | "save_connections"
        | "set_env"
        | "delete_env"
        | "create_token"
        | "revoke_token";
      protectCredentials?: boolean;
      connections?: {
        githubToken?: string;
        githubRepo?: string;
        codemagicToken?: string;
        codemagicAppId?: string;
        expoToken?: string;
        expoProjectId?: string;
        vaultPublicUrl?: string;
      };
      key?: string;
      value?: string;
      name?: string;
      scopes?: string[];
      tokenId?: string;
    };

    const vault = readVault();

    if (body.action === "toggle_protect") {
      vault.protectCredentials = Boolean(body.protectCredentials);
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    if (body.action === "save_connections" && body.connections) {
      const c = body.connections;
      if (c.githubRepo !== undefined) vault.connections.githubRepo = c.githubRepo.trim();
      if (c.githubToken) vault.connections.githubToken = c.githubToken.trim();
      if (c.codemagicToken) vault.connections.codemagicToken = c.codemagicToken.trim();
      if (c.codemagicAppId !== undefined) vault.connections.codemagicAppId = c.codemagicAppId.trim();
      if (c.expoToken) vault.connections.expoToken = c.expoToken.trim();
      if (c.expoProjectId !== undefined) vault.connections.expoProjectId = c.expoProjectId.trim();
      if (c.vaultPublicUrl !== undefined) vault.connections.vaultPublicUrl = c.vaultPublicUrl.trim();
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    if (body.action === "set_env" && body.key) {
      vault.envs[body.key.trim()] = body.value ?? "";
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    if (body.action === "delete_env" && body.key) {
      delete vault.envs[body.key.trim()];
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    if (body.action === "create_token") {
      const scopes = body.scopes?.length ? body.scopes : ["test"];
      const { plainToken, record } = createPullToken(vault, body.name || "CI Pull Token", scopes);
      return NextResponse.json({
        ok: true,
        plainToken,
        token: { id: record.id, name: record.name, prefix: record.prefix, scopes: record.scopes },
        vault: sanitizeVaultForClient(vault),
      });
    }

    if (body.action === "revoke_token" && body.tokenId) {
      const tok = vault.pullTokens.find((t) => t.id === body.tokenId);
      if (tok) tok.revoked = true;
      writeVault(vault);
      return NextResponse.json({ ok: true, vault: sanitizeVaultForClient(vault) });
    }

    return NextResponse.json({ error: "Unknown action" }, { status: 400 });
  } catch (err) {
    return NextResponse.json({ error: err instanceof Error ? err.message : String(err) }, { status: 400 });
  }
}
