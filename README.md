# Next.js on Google Cloud: project template

The standard way to ship a Next.js app to Google Cloud: one repository with the app, the deploy scripts and the docs in their own folders, deployed from Cloud Shell with one command. It runs on **Cloud Run** behind **Firebase Hosting**, as its own least-privilege service account, with a dry run first and a one-command rollback.

Distilled from three apps deployed this way in December 2026 (a website monitor on Firestore + Cloud Scheduler, a marketplace on Cloud SQL + Cloud Storage, a cost portal on BigQuery + OpenAI).

- [`template/`](template/): copy this into a new project
- [`skill/nextjs-gcp-deploy/SKILL.md`](skill/nextjs-gcp-deploy/SKILL.md): the same process as a Claude skill

---

## 1. The layout

```
<repo>/                         one private repository per app
├─ web/                         the Next.js app, and only the app
│   ├─ Dockerfile               3 stages: deps → build → small runtime image (port 8080, non-root)
│   ├─ .dockerignore
│   ├─ next.config.ts           output: "standalone" + Server Actions origins (merge into the app's)
│   └─ src/, public/, package.json …
├─ deploy/
│   ├─ deploy.env               EVERY setting and app env var, in one file
│   ├─ lib.sh                   shared helpers: reads deploy.env (parsed, never executed), read-only checks
│   ├─ 1-check.sh               dry run: what exists, what's missing, your permissions; changes nothing
│   ├─ 2-setup.sh               APIs, image repository, the app's own service account + its roles
│   ├─ 3-build.sh               Docker image → Artifact Registry, tagged <git commit>-<UTC time>
│   ├─ 4-release.sh [tag]       Cloud Run deploy with every setting; health check; a tag = roll back
│   ├─ 5-hosting.sh             Firebase Hosting → Cloud Run; clears Firebase's cache
│   └─ deploy.sh                1 → 5, one question after the dry run
├─ docs/TECHNICAL.md            for the next developer: architecture, code map, data, config, limits
├─ README.md                    short: deploy commands, script table, roll back, accounts, permissions, fixes
├─ .gitignore                   anchored paths
└─ .gitattributes               *.sh stay LF (Cloud Shell is Linux)
```

Personal notes (progress logs, plans, AI handover files) never go in the repository. Summarize what the next developer needs into `docs/TECHNICAL.md`.

## 2. How a deploy works

```
laptop ── git push ──► GitHub (private) ── git pull ──► Cloud Shell
                                                          bash deploy/deploy.sh
                                                            1 dry run (nothing changes) → "Go ahead? (y/n)"
                                                            2 setup   → APIs, repository, service account, roles
                                                            3 build   → image <commit>-<time> in Artifact Registry
                                                            4 release → Cloud Run, settings from deploy.env, health check
                                                            5 hosting → Firebase release (also clears its cache)

visitor ──► https://<site>.web.app (Firebase Hosting) ──► Cloud Run <service> ──► the app's data
```

**Principles**

- **One file of settings.** `deploy/deploy.env` holds deploy settings (fixed names) and the app's env vars (every other line). Each release *replaces* the service's env vars with the file's, so the live service always matches the repository. Never edit settings in the console.
- **Dry run first.** `1-check.sh` reads everything and changes nothing; it also lists the permissions your account lacks.
- **Small numbered scripts.** Each does one thing, can run on its own, and stops with a plain reason instead of half-finishing.
- **Own service account, least privilege.** `<app>-web-runner`, created by `2-setup.sh`, with only `SA_ROLES`. Never the default compute account. The scripts grant what your account may; for the rest they print the exact command for an admin and stop.
- **Every image traceable and kept.** Tag = git commit + UTC time (`-modified` if the tree was dirty). The 5 newest are kept, so `4-release.sh <tag>` rolls back in seconds without a rebuild.
- **Nothing secret printed.** Names containing KEY, SECRET, TOKEN or PASSWORD, and passwords inside URLs, are masked in all output.

## 3. Start a new project

1. **Make the folder** named after the GitHub repository. Copy `template/` into it.
2. **Put the app in `web/`**: copy it without `node_modules .next .git .env* *.tsbuildinfo next-env.d.ts` and personal notes. Merge `template/web/next.config.ts` into the app's config. Keep the template's `Dockerfile` and `.dockerignore`.
3. **Find what the app reads**: `grep -rho "process.env\.[A-Z_]*" web/src | sort -u`. Each becomes a line in `deploy.env`. If the build imports code that refuses to load without a variable, add a placeholder in the Dockerfile's build line (not the real value).
4. **Fill `deploy/deploy.env`**: project, region, `SERVICE`, `REPOSITORY`, `SERVICE_ACCOUNT=<app>-web-runner`, `SA_ROLES`, `HOSTING_SITE`, `HEALTH_PATH`, then the app's env vars.
5. **Test the image on the laptop** (optional but catches most problems):
   `docker build -t test web && docker run -p 8080:8080 --env-file <a test env> test`
6. **Dry run from the laptop** (Git Bash works): `bash deploy/1-check.sh`. Fix until every line is ✓ or +.
7. **Fill the README and `docs/TECHNICAL.md`** from the templates.
8. **Check nothing real is ignored**: `git status --ignored --short`; for a surprise, `git check-ignore -v <file>`.
9. **Push** to a private repository.
10. **Cloud Shell**: `gh auth login`, `gh repo clone <owner>/<repo>`, `firebase login --reauth --no-localhost`, then `bash deploy/deploy.sh`.
11. **Admin step if needed**: when `2-setup.sh` stops with "Ask an admin to run …", forward that command, then run `bash deploy/deploy.sh` again.

## 4. `deploy.env` reference

| Setting | Example | Meaning |
|---|---|---|
| `PROJECT_ID` | `my-project` | Google Cloud project |
| `REGION` | `northamerica-northeast1` | Cloud Run, images and Cloud SQL region (Montréal) |
| `SERVICE` | `my-app` | Cloud Run service name |
| `REPOSITORY` | `my-app` | Artifact Registry repository (created if missing) |
| `SERVICE_ACCOUNT` | `my-app-web-runner` | The app's own account (created if missing) |
| `SA_ROLES` | `roles/datastore.user` | Project roles it needs, space-separated |
| `PUBLIC_ACCESS` | `yes` | `yes` = anyone with the URL; `no` = Google sign-in + Invoker role |
| `BUILD_WITH` | `local` | `local` = docker in Cloud Shell; `cloud` = Cloud Build |
| `HOSTING_SITE` | `my-app` | Firebase site → `https://my-app.web.app`; empty = run.app only |
| `MAX_INSTANCES` | `1` | Keep 1 while the app keeps state in memory |
| `TIMEOUT` | `60` | Seconds per request (raise for long jobs) |
| `CPU`, `MEMORY` | `1`, `512Mi` | Container size |
| `HEALTH_PATH` | `/api/health` | Must answer 200; checked after each release |
| `CLOUDSQL_INSTANCE` | `proj:region:inst` | Optional; adds the connection + Cloud SQL Client role |
| anything else | `OPENAI_API_KEY=…` | Sent to the app as an env var |

## 5. Add-ons (what the three apps needed)

| App needs | Add |
|---|---|
| **Firestore** | `SA_ROLES=roles/datastore.user`. Composite indexes: `gcloud firestore indexes composite create --database=<db> --collection-group=<c> --field-config=field-path=<f>,order=ascending …`. Never create the database from a script by accident: check it exists, create only on an explicit setting. |
| **BigQuery** | `SA_ROLES=roles/bigquery.jobUser`, plus read on the dataset only: `bq add-iam-policy-binding --member=serviceAccount:<sa> --role=roles/bigquery.dataViewer <project>:<dataset>`. Query named views, not tables; cap bytes per query. |
| **Cloud Storage bucket** | Grant on the bucket, not the project: `gcloud storage buckets add-iam-policy-binding gs://<bucket> --member=serviceAccount:<sa> --role=roles/storage.objectAdmin`. |
| **Cloud SQL** | `CLOUDSQL_INSTANCE=<connection name>`; `DATABASE_URL=postgresql://USER:PASS@/DB?host=/cloudsql/<connection name>`. |
| **Scheduled job (Cloud Scheduler)** | The app exposes `POST /api/cron/<job>` that accepts only a Google-signed OIDC token for its own URL from its own account. Create the job with `--oidc-service-account-email=<sa> --oidc-token-audience=<run.app URL + path>`; the run.app URL is `https://<service>-<project number>.<region>.run.app`. Keep the audience in one place so the job and the app can't drift (a doubled `https://` once slipped in). |
| **AI API (OpenAI etc.)** | Key only on the server (env var), never in the browser. Hard per-visitor and site-wide token caps; counters in memory mean `MAX_INSTANCES=1` until they move to Firestore/Redis. |

## 6. Gotchas we hit (all handled by the template)

| Problem | Fix |
|---|---|
| Organisation policy blocks `allUsers`, so the service stays private | Public = `--no-invoker-iam-check` (4-release.sh) |
| Server Actions fail behind Firebase Hosting | `experimental.serverActions.allowedOrigins` = `<site>.web.app`, baked in at build time |
| Firebase serves old HTML after a release (Next sends `s-maxage=31536000`) | A Firebase release clears its cache: run `5-hosting.sh` after every release |
| Firebase CLI: "credentials are no longer valid" | `firebase login --reauth --no-localhost` |
| Cloud Build not allowed for your account | `BUILD_WITH=local` (Cloud Shell has docker) |
| Untagged "provenance" records next to every image | `docker build --provenance=false` |
| `images describe` needs vulnerability-scan rights | List with `images list` |
| Permission check answers 429 (shared quota) | Header `x-goog-user-project: <project>` |
| Docker build fails fetching a Google font | Retry; if it repeats, `next build --webpack` |
| Unanchored `.gitignore` (`uploads/`) hid `app/api/uploads/` → 404 live | Anchor paths: `/web/uploads/` |
| `$'\r': command not found` in Cloud Shell | LF line endings (`.gitattributes`) |
| A brand-new service account can't be granted roles yet | Retry for ~30 s (2-setup.sh does) |
| Typing `yes` at a y/n prompt | Accept y / yes in any capitals |
| A typo in a database name creates an empty database | Check it exists; create only with an explicit setting |

## 7. Permissions

**The person deploying** (on the project): Artifact Registry Administrator (first time; Writer after), Cloud Run Admin, Service Account Admin (first time) and Service Account User, Firebase Hosting Admin, Service Usage Consumer. Project IAM Admin only to grant `SA_ROLES` yourself; otherwise an admin runs the printed commands once. Cloud Build Editor only with `BUILD_WITH=cloud`. Service Usage Admin only if an API is off.

**The app's account**: exactly `SA_ROLES` (plus dataset- or bucket-level grants). No key files: Cloud Run supplies credentials.
