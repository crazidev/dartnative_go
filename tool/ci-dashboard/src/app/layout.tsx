import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "DartNative Go — CI/CD & Credentials",
  description: "Unified credentials vault, secret broker, and multi-platform CI/CD launcher.",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="min-h-screen antialiased">{children}</body>
    </html>
  );
}
