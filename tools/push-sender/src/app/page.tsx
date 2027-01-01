"use client";

import { useState } from "react";
import type { FormEvent } from "react";

export default function HomePage() {
  const [goPushToken, setGoPushToken] = useState("");
  const [title, setTitle] = useState("DartNative Go Test");
  const [body, setBody] = useState("Hello from Vercel Next.js push sender");
  const [dataText, setDataText] = useState("");
  const [validateOnly, setValidateOnly] = useState(true);
  const [loading, setLoading] = useState(false);
  const [result, setResult] = useState<string | null>(null);
  const [isError, setIsError] = useState(false);

  async function onSubmit(event: FormEvent) {
    event.preventDefault();
    setLoading(true);
    setResult(null);
    setIsError(false);

    let data: Record<string, string> | undefined;
    if (dataText.trim() !== "") {
      try {
        data = JSON.parse(dataText) as Record<string, string>;
      } catch {
        setIsError(true);
        setResult("Extra data must be valid JSON (e.g. {\"key\":\"value\"}).");
        setLoading(false);
        return;
      }
    }

    try {
      const resp = await fetch("/api/send-push", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          goPushToken: goPushToken.trim(),
          title,
          body,
          ...(data ? { data } : {}),
          validateOnly,
        }),
      });
      const json = await resp.json();
      setIsError(!resp.ok);
      setResult(JSON.stringify(json, null, 2));
    } catch (error) {
      setIsError(true);
      setResult(error instanceof Error ? error.message : String(error));
    } finally {
      setLoading(false);
    }
  }

  return (
    <main
      style={{
        maxWidth: 560,
        margin: "48px auto",
        padding: "0 20px",
      }}
    >
      <h1 style={{ fontSize: 24, marginBottom: 6 }}>DartNative Go Push Sender</h1>
      <p style={{ color: "#a3a3a3", fontSize: 14, marginTop: 0, marginBottom: 24 }}>
        Resolves a <code>dgo_*</code> token from Firestore <code>push_devices</code> and
        sends via FCM HTTP v1.
      </p>

      <form onSubmit={onSubmit} style={{ display: "grid", gap: 14 }}>
        <label style={{ display: "grid", gap: 6, fontSize: 14 }}>
          <span>Go Push Token</span>
          <input
            type="text"
            required
            placeholder="dgo_..."
            value={goPushToken}
            onChange={(e) => setGoPushToken(e.target.value)}
            style={inputStyle}
          />
        </label>

        <label style={{ display: "grid", gap: 6, fontSize: 14 }}>
          <span>Title</span>
          <input
            type="text"
            required
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            style={inputStyle}
          />
        </label>

        <label style={{ display: "grid", gap: 6, fontSize: 14 }}>
          <span>Body</span>
          <textarea
            rows={3}
            required
            value={body}
            onChange={(e) => setBody(e.target.value)}
            style={inputStyle}
          />
        </label>

        <label style={{ display: "grid", gap: 6, fontSize: 14 }}>
          <span>Data JSON (optional)</span>
          <textarea
            rows={2}
            placeholder='{"screen":"home"}'
            value={dataText}
            onChange={(e) => setDataText(e.target.value)}
            style={{ ...inputStyle, fontFamily: "ui-monospace, SFMono-Regular, monospace" }}
          />
        </label>

        <label style={{ display: "flex", alignItems: "center", gap: 8, fontSize: 14 }}>
          <input
            type="checkbox"
            checked={validateOnly}
            onChange={(e) => setValidateOnly(e.target.checked)}
          />
          <span>Dry run (<code>validate_only: true</code>)</span>
        </label>

        <button
          type="submit"
          disabled={loading}
          style={{
            padding: "10px 16px",
            borderRadius: 8,
            border: "none",
            background: loading ? "#404040" : "#f5f5f5",
            color: loading ? "#a3a3a3" : "#0a0a0a",
            fontWeight: 600,
            fontSize: 14,
            cursor: loading ? "default" : "pointer",
          }}
        >
          {loading ? "Sending..." : validateOnly ? "Validate Push" : "Send Live Push"}
        </button>
      </form>

      {result && (
        <pre
          style={{
            marginTop: 20,
            padding: 14,
            borderRadius: 8,
            background: "#171717",
            border: `1px solid ${isError ? "#7f1d1d" : "#262626"}`,
            color: isError ? "#fca5a5" : "#d4d4d4",
            fontSize: 13,
            overflowX: "auto",
          }}
        >
          {result}
        </pre>
      )}
    </main>
  );
}

const inputStyle = {
  padding: "10px 12px",
  borderRadius: 8,
  border: "1px solid #333",
  background: "#171717",
  color: "#f5f5f5",
  fontSize: 14,
  outline: "none",
} as const;
