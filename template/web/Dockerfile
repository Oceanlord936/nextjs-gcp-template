# Production image for Cloud Run. Built by deploy/3-build.sh.
# Runtime settings come from Cloud Run env vars (deploy/deploy.env); nothing secret is baked in.
# Needs `output: "standalone"` in next.config.ts.

# 1. Dependencies
FROM node:24-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

# 2. Build
FROM node:24-alpine AS builder
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
# Hosts trusted for Server Actions (the Firebase Hosting address), passed in by 3-build.sh. See next.config.ts.
ARG SERVER_ACTION_ORIGINS=""
COPY --from=deps /app/node_modules ./node_modules
COPY . .
# If a module refuses to load without an env var at build time, give it a placeholder here, e.g.:
#   RUN DATABASE_URL=build-placeholder npm run build
# The real value comes from Cloud Run at runtime.
RUN npm run build

# 3. Runtime: only the standalone server, the static files and public/
FROM node:24-alpine AS runner
WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    PORT=8080 \
    HOSTNAME=0.0.0.0
COPY --from=builder --chown=node:node /app/.next/standalone ./
COPY --from=builder --chown=node:node /app/.next/static ./.next/static
COPY --from=builder --chown=node:node /app/public ./public
USER node
EXPOSE 8080
CMD ["node", "server.js"]
