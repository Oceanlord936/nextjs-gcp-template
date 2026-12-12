import type { NextConfig } from "next";

// Merge these two settings into the app's own next.config.ts (keep its other options).

// Behind Firebase Hosting the browser is on <site>.web.app, but Cloud Run sees its own run.app host.
// Server Actions (every button that saves something) reject that mismatch unless the browser's host is
// trusted here. Read at BUILD time: deploy/3-build.sh passes it from HOSTING_SITE in deploy/deploy.env.
const serverActionOrigins = (process.env.SERVER_ACTION_ORIGINS ?? "")
  .split(",")
  .map((host) => host.trim())
  .filter(Boolean);

const nextConfig: NextConfig = {
  // Self-contained server in .next/standalone, for the Docker image (see Dockerfile)
  output: "standalone",
  experimental: {
    serverActions: { allowedOrigins: serverActionOrigins },
  },
};

export default nextConfig;
