import { NextResponse } from "next/server";
import { readVault } from "@/lib/vault";

export async function GET(_req: Request, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  const vault = readVault();
  const rec = vault.otaRecords.find((r) => r.id === id);
  if (!rec) {
    return new NextResponse("OTA manifest not found", { status: 404 });
  }
  const esc = (s: string) =>
    s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  const xml = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key>
          <string>software-package</string>
          <key>url</key>
          <string>${esc(rec.ipaUrl)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key>
        <string>${esc(rec.bundleId)}</string>
        <key>bundle-version</key>
        <string>${esc(rec.version)}</string>
        <key>kind</key>
        <string>software</string>
        <key>title</key>
        <string>${esc(rec.title)}</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>`;
  return new NextResponse(xml, {
    headers: { "Content-Type": "application/xml; charset=utf-8", "Cache-Control": "no-store" },
  });
}
