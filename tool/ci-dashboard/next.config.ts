import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  serverExternalPackages: ["adm-zip", "libsodium-wrappers", "plist", "qrcode"],
};

export default nextConfig;
