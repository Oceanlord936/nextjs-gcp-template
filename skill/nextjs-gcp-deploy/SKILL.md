---
name: nextjs-gcp-deploy
description: Prepare a Next.js app for Google Cloud the standard way — web/ (app + Dockerfile), deploy/ (numbered bash scripts + deploy.env), docs/ — and deploy it to Cloud Run behind Firebase Hosting from Cloud Shell, with its own service account, a dry run first and one-command rollback. Use when asked to deploy, containerize, or "make deployable" a Next.js project on GCP/Cloud Run/Firebase, to set up a new project's repo layout, or to fix one of these deploy scripts.
---

# Next.js → Cloud Run + Firebase Hosting

The full guide and the files to copy are in this repository: `README.md` (how it works, deploy.env reference, add-ons, gotchas) and `template/` (deploy scripts, Dockerfile, next.config, README and docs templates). Read `README.md` first; copy from `template/`, never rewrite the scripts from memory.

## The result

```
<repo>/  web/ (the app only)  ·  deploy/ (lib.sh, 1-check … 5-hosting, deploy.sh, deploy.env)  ·  docs/TECHNICAL.md  ·  README.md  ·  .gitignore  ·  .gitattributes
```

## Steps

1. **Read before changing.** If the app is already live, read the current setup read-only (`gcloud run services describe <svc> --region <r> --format=json`: image, service account, env vars, Cloud SQL, max instances; `firebase hosting:sites:list`). Never print secret values; copy them into `deploy.env` with a script.
2. **Read the app.** Env vars it reads (`grep -rho "process.env\.[A-Z_]*" src | sort -u`), whether it uses Server Actions (`"use server"`), what it keeps in memory (then `MAX_INSTANCES=1`), a health route.
3. **New folder named after the repo.** Copy `template/`. Copy the app into `web/` without `node_modules .next .git .env* *.tsbuildinfo next-env.d.ts` and without personal notes (progress logs, plans, CLAUDE.md/AGENTS.md). Merge `template/web/next.config.ts` into the app's config (`output: "standalone"` + `serverActions.allowedOrigins` from `SERVER_ACTION_ORIGINS`).
4. **Fill `deploy/deploy.env`.** `SERVICE_ACCOUNT=<app>-web-runner`; `SA_ROLES` = only what the app needs; app env vars below the line. Add-ons (Firestore, BigQuery dataset, bucket, Cloud SQL, Cloud Scheduler, AI API): README section 5.
5. **Verify.** `bash -n deploy/*.sh`; build and run the image locally if Docker is available; `bash deploy/1-check.sh` (read-only) until every line is ✓ or +; check every gcloud flag you add against `gcloud <cmd> --help`.
6. **Docs.** Fill `README.md` (deploy commands, script table, roll back, service accounts, permissions, fixes) and `docs/TECHNICAL.md` (architecture, code map, data, config, limits) from the templates. Short, for the next developer.
7. **Before pushing:** `git status --ignored --short` (nothing real ignored; anchored paths), scan for secrets, show the user the file list. The user pushes or approves the push.
8. **Deploy** from Cloud Shell: `gh repo clone`, `firebase login --reauth --no-localhost`, `bash deploy/deploy.sh`. If `2-setup.sh` prints an admin command, the user forwards it, then reruns.

## Rules

- One settings file; every release replaces Cloud Run's env vars with `deploy.env`. Never tell the user to edit settings in the console.
- `deploy.env` is parsed line by line (NAME=value), never `source`d or `eval`ed.
- The app's own service account with least privilege; grant at the narrowest level (dataset, bucket) when possible. The scripts check and grant; they never escalate, and they print admin commands instead of failing silently.
- Public access = `--no-invoker-iam-check` (organisation policies often block `allUsers`).
- Never print secrets (mask KEY/SECRET/TOKEN/PASSWORD names and URL passwords).
- A data store is never created by accident: check it exists; create only on an explicit setting.
- Scripts are bash and run in Cloud Shell (Linux): LF line endings; don't spend effort on Windows-only paths beyond Git Bash basics.
- Small numbered scripts, a dry run first, one y/n question (accept y/yes), clear stop messages that say the live site is unchanged.
- Rollback = `bash deploy/4-release.sh <older tag>`, then `5-hosting.sh` to clear Firebase's cache.
