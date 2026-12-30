import { execFile } from "child_process";
import { createRequire } from "module";
import { promisify } from "util";
import type { ProviderConnections } from "./types";

const execFileAsync = promisify(execFile);
const cjsRequire = createRequire(import.meta.url);

async function ghFetch(conn: ProviderConnections, apiPath: string, init?: RequestInit) {
  if (!conn.githubToken) throw new Error("GitHub API token is not configured.");
  const res = await fetch(`https://api.github.com${apiPath}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${conn.githubToken}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      ...(init?.headers || {}),
    },
  });
  if (!res.ok) {
    const txt = await res.text();
    throw new Error(`GitHub ${apiPath} failed (${res.status}): ${txt.slice(0, 200)}`);
  }
  if (res.status === 204) return null;
  return res.json();
}

export async function githubListEnvKeys(conn: ProviderConnections) {
  const [sec, vars] = await Promise.all([
    ghFetch(conn, `/repos/${conn.githubRepo}/actions/secrets?per_page=100`) as Promise<{ secrets?: Array<{ name: string }> }>,
    ghFetch(conn, `/repos/${conn.githubRepo}/actions/variables?per_page=100`) as Promise<{ variables?: Array<{ name: string }> }>,
  ]);
  return {
    secrets: (sec?.secrets || []).map((s) => s.name),
    variables: (vars?.variables || []).map((v) => v.name),
  };
}

export async function githubUpsertSecret(conn: ProviderConnections, name: string, value: string) {
  const sodium = cjsRequire("libsodium-wrappers") as typeof import("libsodium-wrappers");
  await sodium.ready;
  const pub = (await ghFetch(conn, `/repos/${conn.githubRepo}/actions/secrets/public-key`)) as {
    key_id: string;
    key: string;
  };
  const binKey = sodium.from_base64(pub.key, sodium.base64_variants.ORIGINAL);
  const encrypted = sodium.to_base64(
    sodium.crypto_box_seal(sodium.from_string(value), binKey),
    sodium.base64_variants.ORIGINAL,
  );
  await ghFetch(conn, `/repos/${conn.githubRepo}/actions/secrets/${encodeURIComponent(name)}`, {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ encrypted_value: encrypted, key_id: pub.key_id }),
  });
}

export async function githubUpsertVariable(conn: ProviderConnections, name: string, value: string) {
  try {
    await ghFetch(conn, `/repos/${conn.githubRepo}/actions/variables/${encodeURIComponent(name)}`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name, value }),
    });
  } catch {
    await ghFetch(conn, `/repos/${conn.githubRepo}/actions/variables`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name, value }),
    });
  }
}

export async function githubDispatchWorkflow(
  conn: ProviderConnections,
  workflowFile: string,
  ref: string,
  inputs: Record<string, string>,
) {
  await ghFetch(conn, `/repos/${conn.githubRepo}/actions/workflows/${encodeURIComponent(workflowFile)}/dispatches`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ ref, inputs }),
  });
}

export async function githubListRuns(conn: ProviderConnections) {
  const data = (await ghFetch(conn, `/repos/${conn.githubRepo}/actions/runs?per_page=20`)) as {
    workflow_runs?: Array<{
      id: number;
      name: string;
      status: string;
      conclusion: string | null;
      head_branch: string;
      html_url: string;
      created_at: string;
      path: string;
    }>;
  };
  return (data.workflow_runs || []).map((r) => ({
    provider: "github" as const,
    id: String(r.id),
    name: r.name,
    workflow: r.path.split("/").pop() || r.name,
    branch: r.head_branch,
    status: r.conclusion || r.status,
    url: r.html_url,
    createdAt: r.created_at,
  }));
}

export async function githubListArtifacts(conn: ProviderConnections) {
  const data = (await ghFetch(conn, `/repos/${conn.githubRepo}/actions/artifacts?per_page=30`)) as {
    artifacts?: Array<{
      id: number;
      name: string;
      size_in_bytes: number;
      expired: boolean;
      created_at: string;
      workflow_run?: { id: number; head_branch: string };
    }>;
  };
  return (data.artifacts || [])
    .filter((a) => !a.expired)
    .map((a) => ({
      provider: "github" as const,
      id: String(a.id),
      name: a.name,
      sizeBytes: a.size_in_bytes,
      runId: a.workflow_run ? String(a.workflow_run.id) : "",
      branch: a.workflow_run?.head_branch || "",
      createdAt: a.created_at,
    }));
}

export async function codemagicFetch(conn: ProviderConnections, apiPath: string, init?: RequestInit) {
  if (!conn.codemagicToken) throw new Error("CodeMagic API token is not configured.");
  const res = await fetch(`https://api.codemagic.io${apiPath}`, {
    ...init,
    headers: {
      "x-auth-token": conn.codemagicToken,
      ...(init?.headers || {}),
    },
  });
  if (!res.ok) {
    const txt = await res.text();
    throw new Error(`CodeMagic ${apiPath} failed (${res.status}): ${txt.slice(0, 200)}`);
  }
  return res.json();
}

export async function codemagicUpsertVar(
  conn: ProviderConnections,
  key: string,
  value: string,
  group: string,
  secure: boolean,
) {
  if (!conn.codemagicAppId) throw new Error("CodeMagic App ID is not configured.");
  await codemagicFetch(conn, `/apps/${conn.codemagicAppId}/variables`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ key, value, group, secure }),
  });
}

export async function codemagicTriggerBuild(
  conn: ProviderConnections,
  workflowId: string,
  branch: string,
  envVars: Record<string, string> = {},
) {
  if (!conn.codemagicAppId) throw new Error("CodeMagic App ID is not configured.");
  return codemagicFetch(conn, "/builds", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      appId: conn.codemagicAppId,
      workflowId,
      branch,
      environment: { variables: envVars },
    }),
  });
}

export async function codemagicListBuilds(conn: ProviderConnections) {
  if (!conn.codemagicAppId) return [];
  const data = (await codemagicFetch(conn, `/builds?appId=${encodeURIComponent(conn.codemagicAppId)}`)) as {
    builds?: Array<{
      _id: string;
      fileWorkflowId?: string;
      branch?: string;
      status: string;
      startedAt?: string;
      artefacts?: Array<{ name: string; url: string; size?: number; type?: string }>;
    }>;
  };
  return (data.builds || []).slice(0, 15).map((b) => ({
    provider: "codemagic" as const,
    id: b._id,
    name: b.fileWorkflowId || "Codemagic build",
    workflow: b.fileWorkflowId || "",
    branch: b.branch || "",
    status: b.status,
    url: `https://codemagic.io/app/${conn.codemagicAppId}/build/${b._id}`,
    createdAt: b.startedAt || "",
    artifacts: b.artefacts || [],
  }));
}

export async function expoDispatchWorkflow(
  conn: ProviderConnections,
  workflowFile: string,
  ref: string,
  inputs: Record<string, string>,
) {
  if (!conn.expoToken) throw new Error("Expo API token is not configured.");
  const res = await fetch("https://api.expo.dev/v2/workflows/dispatch", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${conn.expoToken}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      projectId: conn.expoProjectId || undefined,
      workflow: workflowFile,
      ref,
      inputs,
    }),
  });
  if (!res.ok) {
    const txt = await res.text();
    throw new Error(`Expo workflow dispatch failed (${res.status}): ${txt.slice(0, 200)}`);
  }
  return res.json();
}

export async function expoUpsertEnv(
  conn: ProviderConnections,
  key: string,
  value: string,
  environments: string[],
  visibility: string,
) {
  if (!conn.expoToken) throw new Error("Expo API token is not configured.");
  for (const envName of environments) {
    await execFileAsync(
      "eas",
      [
        "env:create",
        "--name",
        key,
        "--value",
        value,
        "--environment",
        envName,
        "--visibility",
        visibility,
        "--force",
        "--non-interactive",
      ],
      { env: { ...process.env, EXPO_TOKEN: conn.expoToken } },
    );
  }
}
