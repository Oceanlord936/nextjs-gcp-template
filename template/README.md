# <App name>

<One sentence: what the app does and who uses it.> It runs on **Cloud Run** (<region>) behind **Firebase Hosting** at https://<site>.web.app.

- `web/`: the Next.js app and its Dockerfile
- `deploy/`: the deploy scripts and `deploy.env` (all settings)
- `docs/TECHNICAL.md`: how it works, for the next developer

## Deploy (Cloud Shell)

```bash
gh auth login                               # first time: access to this private repo
gh repo clone <owner>/<repo>                # first time
firebase login --reauth --no-localhost      # first time, or when Firebase says "credentials are no longer valid"

cd ~/<repo> && git pull
bash deploy/deploy.sh                       # dry run, one question, then everything below
```

| Script | Does | Changes |
|---|---|---|
| `1-check.sh` | Dry run: what exists, what's missing, your permissions | nothing |
| `2-setup.sh` | Turns on APIs, creates the image repository and the app's account with its roles | only what's missing |
| `3-build.sh` | Builds the image, stores it in Artifact Registry | adds an image |
| `4-release.sh` | Puts the newest image live on Cloud Run | the live site |
| `4-release.sh <tag>` | Puts an older image back (undo) | the live site |
| `5-hosting.sh` | Firebase in front of Cloud Run; clears Firebase's cache | the Firebase site |
| `deploy.sh` | Runs 1 → 5 | all of the above |

Settings change in `deploy/deploy.env` only, never in the Cloud Run console. If only `deploy.env` changed, run `4-release.sh` and then `5-hosting.sh`; no new build is needed.

## Roll back

```bash
bash deploy/4-release.sh nope            # a wrong tag lists the real ones, newest first
bash deploy/4-release.sh <older tag>     # that image goes live in seconds
bash deploy/5-hosting.sh                 # so Firebase stops serving cached pages of the bad version
```

## Service account

| Account | Used for | Roles | Created by |
|---|---|---|---|
| `<app>-web-runner@<project>.iam.gserviceaccount.com` | The website runs as it | `<SA_ROLES>` | `2-setup.sh` (an admin grants roles if you can't) |

## Permissions (the person deploying)

Artifact Registry Administrator (first time; Writer after), Cloud Run Admin, Service Account Admin (first time) + Service Account User, Firebase Hosting Admin, Service Usage Consumer. Project IAM Admin only to grant the app's roles yourself. Cloud Build Editor only with `BUILD_WITH=cloud`.

## When something goes wrong

| You see | Do |
|---|---|
| Firebase: "credentials are no longer valid" | `firebase login --reauth --no-localhost` |
| The site answers 403 | Cloud Run → `<service>` → Security → Allow public access |
| Build: Cloud Build permission denied | `BUILD_WITH=local` in `deploy.env` |
| `$'\r': command not found` | the script got Windows line endings: `sed -i 's/\r$//' deploy/*.sh` |
| Anything else | `gcloud run services logs read <service> --region <region> --limit 50` |
