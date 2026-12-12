# <App name>: Technical Guide

For the next developer. Deployment and permissions: [`../README.md`](../README.md).

## Architecture

```
Browser ──► Firebase Hosting (<site>.web.app) ──► Cloud Run "<service>" (Next.js, <region>)
                                                    └──► <data store: Firestore / Cloud SQL / BigQuery / bucket>
```

The app runs as `<app>-web-runner` with only `<roles>`. No key files: Cloud Run provides the credentials.

## Code map (`web/src/`)

| Path | What |
|---|---|
| `app/` | Pages and Server Actions |
| `lib/` | Data access and business rules |

## Data

| Collection / table | Holds | Notes |
|---|---|---|

## Configuration

| Variable | Purpose |
|---|---|

Laptop: `web/.env.local` (never committed). Cloud Run: `deploy/deploy.env`, applied on every release.

## Run locally

```bash
cd web
npm install
npm run dev        # http://localhost:3000
```

## Limits and decisions

- <What it doesn't do, and why. Anything kept in memory (so MAX_INSTANCES=1). Known shortcuts.>
