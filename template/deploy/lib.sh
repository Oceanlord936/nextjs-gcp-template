#!/usr/bin/env bash
# Shared code for the deploy scripts. Not run on its own: each script loads it with `source`.
# Reads and checks deploy.env, and holds the small read-only checks the scripts share.
# Bash + gcloud only: gcloud filters and formats its own answers, so no JSON reader is needed.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  echo "lib.sh is used by the other scripts. Run: bash deploy/deploy.sh" >&2
  exit 1
fi

set -euo pipefail

DEPLOY_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$DEPLOY_DIR/.." && pwd)"
WEB_DIR="$ROOT_DIR/web"
ENV_FILE="$DEPLOY_DIR/deploy.env"

# Deploy settings in deploy.env. They configure the deploy and are NOT sent to the app.
SETTINGS=(PROJECT_ID REGION SERVICE REPOSITORY SERVICE_ACCOUNT SA_ROLES PUBLIC_ACCESS BUILD_WITH HOSTING_SITE
  MAX_INSTANCES TIMEOUT CPU MEMORY HEALTH_PATH CLOUDSQL_INSTANCE)
REQUIRED=(PROJECT_ID REGION SERVICE REPOSITORY SERVICE_ACCOUNT PUBLIC_ACCESS BUILD_WITH) # the others may be empty
# Every OTHER line in deploy.env is an env var for the app. Cloud Run sets these names itself:
RESERVED=(PORT K_SERVICE K_REVISION K_CONFIGURATION)
# Google APIs the deploy uses (check_env adds Firebase Hosting and Cloud SQL when they're used).
APIS=(run.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com iam.googleapis.com)
# What your account needs, and which script needs it.
PERMS=(
  "serviceusage.services.enable|2-setup.sh: turn on an API that is off"
  "artifactregistry.repositories.create|2-setup.sh: create the image repository (first time)"
  "iam.serviceAccounts.create|2-setup.sh: create the app's account (first time)"
  "resourcemanager.projects.setIamPolicy|2-setup.sh: grant SA_ROLES (else an admin runs the printed commands)"
  "cloudbuild.builds.create|3-build.sh: build with Cloud Build"
  "serviceusage.services.use|3-build.sh: use Cloud Build"
  "artifactregistry.repositories.uploadArtifacts|3-build.sh: store the image"
  "run.services.create|4-release.sh: create the Cloud Run service (first time)"
  "run.services.update|4-release.sh: put a new image live"
  "iam.serviceAccounts.actAs|4-release.sh: run the service as the app's account"
)

APP_NAMES=()   # the app's env var names, in file order
declare -A APP # name -> value
ROLES=()       # SA_ROLES as a list

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33mWarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mStopped:\033[0m %s\n' "$*" >&2; exit 1; }
# true for y / yes in any capitals (spaces around are fine)
is_yes() { local a="${1,,}"; a="${a// /}"; [[ "$a" == y || "$a" == yes ]]; }
# item ok|new|warn|unknown "text": one line of a report
item() {
  local mark
  case "$1" in ok) mark='\033[32m✓\033[0m' ;; new) mark='\033[36m+\033[0m' ;; warn) mark='\033[33m!\033[0m' ;; *) mark='\033[33m?\033[0m' ;; esac
  printf "    $mark %s\n" "$2"
}

# ---------------------------------------------------------------------------
# deploy.env: parsed line by line, never run, so a value can never execute anything
# ---------------------------------------------------------------------------
load_env() {
  [[ -f "$ENV_FILE" ]] || die "$ENV_FILE not found. Copy deploy.env from the template and fill it in."
  local settings=" ${SETTINGS[*]} " reserved=" ${RESERVED[*]} " line name value n=0
  for name in "${SETTINGS[@]}"; do printf -v "$name" '%s' ""; done
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    line="${line%$'\r'}" # tolerate Windows line endings
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || die "deploy.env line $n is not NAME=value."
    name="${BASH_REMATCH[1]}"
    value="${BASH_REMATCH[2]}"
    [[ "$reserved" != *" $name "* ]] || die "deploy.env line $n: $name is set by Cloud Run itself; remove it."
    value="${value#"${value%%[![:space:]]*}"}" # trim leading spaces
    value="${value%"${value##*[![:space:]]}"}" # trim trailing spaces
    if [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]]; then value="${BASH_REMATCH[1]}"; fi
    if [[ "$settings" == *" $name "* ]]; then
      printf -v "$name" '%s' "$value" # a deploy setting
    else
      [[ -n "${APP[$name]+set}" ]] || APP_NAMES+=("$name") # an app env var (if listed twice, the last one wins)
      APP[$name]="$value"
    fi
  done <"$ENV_FILE"
}

check_env() {
  local name role
  for name in "${REQUIRED[@]}"; do
    [[ -n "${!name}" ]] || die "$name is empty in deploy.env."
  done
  [[ "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || die "PROJECT_ID doesn't look like a project ID: $PROJECT_ID"
  for name in REGION SERVICE REPOSITORY; do
    [[ "${!name}" =~ ^[a-z][a-z0-9-]*$ ]] || die "$name may only use lowercase letters, digits and '-': ${!name}"
  done
  [[ "$PUBLIC_ACCESS" == yes || "$PUBLIC_ACCESS" == no ]] || die "PUBLIC_ACCESS must be yes or no."
  [[ "$BUILD_WITH" == cloud || "$BUILD_WITH" == local ]] || die "BUILD_WITH must be cloud or local."

  # The app's own account
  if [[ "$SERVICE_ACCOUNT" == *@* ]]; then
    SA_EMAIL="$SERVICE_ACCOUNT"
  else
    [[ "$SERVICE_ACCOUNT" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || die "SERVICE_ACCOUNT name must be 6-30 lowercase letters, digits or '-'."
    SA_EMAIL="$SERVICE_ACCOUNT@$PROJECT_ID.iam.gserviceaccount.com"
  fi
  read -ra ROLES <<<"${SA_ROLES//,/ }"
  for role in "${ROLES[@]}"; do
    [[ "$role" =~ ^roles/[A-Za-z0-9_.]+$ ]] || die "SA_ROLES: '$role' is not a role name like roles/datastore.user"
  done

  # Firebase Hosting in front (optional)
  SERVER_ACTION_ORIGINS=""
  HOSTING_URL=""
  if [[ -n "$HOSTING_SITE" ]]; then
    [[ "$HOSTING_SITE" =~ ^[a-z0-9][a-z0-9-]{4,28}[a-z0-9]$ ]] || die "HOSTING_SITE must be 6-30 lowercase letters, digits or '-'."
    [[ "$PUBLIC_ACCESS" == yes ]] || die "Firebase Hosting needs PUBLIC_ACCESS=yes (it forwards visitors without a Google sign-in)."
    HOSTING_URL="https://$HOSTING_SITE.web.app"
    # The browser's host behind Firebase; baked into the build so Server Actions (every save button) work there.
    SERVER_ACTION_ORIGINS="$HOSTING_SITE.web.app,$HOSTING_SITE.firebaseapp.com"
    APIS+=(firebasehosting.googleapis.com)
    PERMS+=("firebasehosting.sites.create|5-hosting.sh: create the Firebase Hosting site (first time)"
      "firebasehosting.sites.update|5-hosting.sh: publish the Firebase Hosting site")
  fi

  # Cloud SQL (optional): the instance connection name project:region:instance
  if [[ -n "$CLOUDSQL_INSTANCE" ]]; then
    [[ "$CLOUDSQL_INSTANCE" =~ ^[a-z0-9-]+:[a-z0-9-]+:[a-z0-9-]+$ ]] || die "CLOUDSQL_INSTANCE must be project:region:instance"
    APIS+=(sqladmin.googleapis.com)
    [[ " ${ROLES[*]} " == *" roles/cloudsql.client "* ]] || ROLES+=(roles/cloudsql.client)
  fi

  # Cloud Run size
  MAX_INSTANCES="${MAX_INSTANCES:-1}"
  [[ "$MAX_INSTANCES" =~ ^[1-9][0-9]?$ ]] || die "MAX_INSTANCES must be a number from 1 to 99."
  TIMEOUT="${TIMEOUT:-60}"
  [[ "$TIMEOUT" =~ ^[1-9][0-9]{0,3}$ ]] || die "TIMEOUT must be a number of seconds (1-3600)."
  CPU="${CPU:-1}"
  [[ "$CPU" =~ ^[1248]$ ]] || die "CPU must be 1, 2, 4 or 8."
  MEMORY="${MEMORY:-512Mi}"
  [[ "$MEMORY" =~ ^[0-9]+(Mi|Gi)$ ]] || die "MEMORY must look like 512Mi or 1Gi."
  HEALTH_PATH="${HEALTH_PATH:-/}"
  [[ "$HEALTH_PATH" == /* ]] || die "HEALTH_PATH must start with /"

  IMAGE_BASE="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY/$SERVICE"
  [[ -f "$WEB_DIR/Dockerfile" ]] || die "No web/Dockerfile next to the deploy folder."
}

# Every script starts with this.
init() {
  load_env
  check_env
}

show_settings() {
  say "Settings (deploy/deploy.env)"
  info "Project:      $PROJECT_ID"
  info "Region:       $REGION"
  info "Cloud Run:    $SERVICE ($([[ $PUBLIC_ACCESS == yes ]] && echo "public URL" || echo "sign-in required")), ${CPU} vCPU, $MEMORY, 0 to $MAX_INSTANCES instances, timeout ${TIMEOUT} s"
  info "Runs as:      $SA_EMAIL"
  info "Its roles:    $([[ ${#ROLES[@]} -gt 0 ]] && echo "${ROLES[*]}" || echo "none (SA_ROLES empty)")"
  info "Images in:    $IMAGE_BASE"
  info "Build with:   $([[ $BUILD_WITH == cloud ]] && echo "Cloud Build" || echo "docker in this shell")"
  info "Firebase:     $([[ -n $HOSTING_SITE ]] && echo "$HOSTING_URL in front of Cloud Run" || echo "not used (HOSTING_SITE empty)")"
  info "Cloud SQL:    $([[ -n $CLOUDSQL_INSTANCE ]] && echo "$CLOUDSQL_INSTANCE" || echo "not used")"
  info "Health check: GET $HEALTH_PATH must answer 200"
  info "App env vars:"
  local v
  for v in "${APP_NAMES[@]}"; do
    if [[ -z "${APP[$v]}" ]]; then
      info "  $v = (empty: not sent)"
    elif [[ "$v" =~ (KEY|SECRET|TOKEN|PASSWORD) ]]; then
      info "  $v = (hidden, ${#APP[$v]} characters)" # never print secrets
    elif [[ "${APP[$v]}" =~ ^([a-z+]+://[^:/@]+:)[^@]*(@.*)$ ]]; then
      info "  $v = ${BASH_REMATCH[1]}***${BASH_REMATCH[2]}" # a URL with a password: hide the password
    else
      info "  $v = ${APP[$v]}"
    fi
  done
}

# gcloud is there, signed in, and can open the project.
require_gcloud() {
  command -v gcloud >/dev/null || die "gcloud not found. Run this in Cloud Shell, or install the Google Cloud CLI."
  ACCOUNT="$(gcloud config get-value account 2>/dev/null || true)"
  [[ -n "$ACCOUNT" ]] || die "Not signed in. Run: gcloud auth login"
  gcloud projects describe "$PROJECT_ID" --format='value(projectId)' >/dev/null 2>&1 \
    || die "Can't open project $PROJECT_ID as $ACCOUNT (wrong ID, or no access)."
}

# Image tag: the git commit, so every image can be traced back to the code, plus the time.
image_tag() {
  local stamp tag
  stamp="$(date -u +%Y%m%d-%H%M%S)"
  if tag="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null)"; then
    [[ -z "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null)" ]] || tag="$tag-modified"
    echo "$tag-$stamp"
  else
    echo "$stamp"
  fi
}

# ---------------------------------------------------------------------------
# Read-only questions to Google
# ---------------------------------------------------------------------------
# gcloud on Windows (Git Bash) ends lines with \r: strip it so the answers compare the same everywhere.
gc() { gcloud "$@" | tr -d '\r'; }

repo_exists()    { gcloud artifacts repositories describe "$REPOSITORY" --location "$REGION" --project "$PROJECT_ID" >/dev/null 2>&1; }
sa_exists()      { gcloud iam service-accounts describe "$SA_EMAIL" --project "$PROJECT_ID" >/dev/null 2>&1; }
service_exists() { gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" >/dev/null 2>&1; }

# Prints the APIs that are off (nothing = all on). Fails if the list can't be read.
missing_apis() {
  local enabled api
  enabled="$(gc services list --enabled --project "$PROJECT_ID" --format='value(config.name)' 2>/dev/null)" || return 1
  for api in "${APIS[@]}"; do grep -qx "$api" <<<"$enabled" || echo "$api"; done
}

# Prints the PERMS lines your account lacks (nothing = all there). Fails if it can't check.
missing_permissions() {
  local list="" body granted entry
  for entry in "${PERMS[@]}"; do list+="\"${entry%%|*}\","; done
  body="{\"permissions\":[${list%,}]}"
  # x-goog-user-project: bill the check to this project, not a shared quota that answers 429
  granted="$(curl -sSf -X POST \
    -H "Authorization: Bearer $(gcloud auth print-access-token)" -H 'Content-Type: application/json' \
    -H "x-goog-user-project: $PROJECT_ID" \
    "https://cloudresourcemanager.googleapis.com/v1/projects/$PROJECT_ID:testIamPermissions" -d "$body" 2>/dev/null)" || return 1
  for entry in "${PERMS[@]}"; do
    [[ "$BUILD_WITH" == local && "$entry" == cloudbuild.* ]] && continue # not needed for a docker build
    [[ "$granted" == *"\"${entry%%|*}\""* ]] || echo "$entry" # the answer lists only the permissions you have
  done
}

# The app's account's roles on the project, one per line. Fails if the project's roles can't be read.
sa_project_roles() {
  gc projects get-iam-policy "$PROJECT_ID" --flatten="bindings[].members" \
    --filter="bindings.members=serviceAccount:$SA_EMAIL" --format="value(bindings.role)" 2>/dev/null
}

# Prints the ROLES the app's account doesn't have yet (nothing = all there). Fails if it can't check.
missing_roles() {
  local have role
  ((${#ROLES[@]})) || return 0
  have="$(sa_project_roles)" || return 1
  for role in "${ROLES[@]}"; do grep -qxF "$role" <<<"$have" || echo "$role"; done
}

# Firebase CLI present and able to reach this project's Hosting (it has its own login, separate from gcloud).
# When not, FIREBASE_ERROR holds Firebase's own message, so the reason is shown instead of guessed.
firebase_ready() {
  local out
  FIREBASE_ERROR=""
  if out="$(firebase hosting:sites:list --project "$PROJECT_ID" --non-interactive 2>&1)"; then return 0; fi
  FIREBASE_ERROR="$(grep -m1 -iE 'error|denied|permission|credential|login|auth' <<<"$out" || true)"
  [[ -n "$FIREBASE_ERROR" ]] || FIREBASE_ERROR="$(grep -m1 . <<<"$out" || echo "no message")"
  return 1
}
hosting_site_exists() { firebase hosting:sites:get "$HOSTING_SITE" --project "$PROJECT_ID" >/dev/null 2>&1; }

# Tagged images, newest first, one per line: "TAG<tab>BUILT". Untagged entries (docker's extra records) are skipped.
# Uses the plain list on purpose: `images describe` also asks for vulnerability scans, which your account may not read.
image_tags() {
  local rows built tags tag
  rows="$(gc artifacts docker images list "$IMAGE_BASE" --include-tags --format="value(updateTime,tags)" 2>/dev/null)" || return 1
  sort -r <<<"$rows" | while IFS=$'\t' read -r built tags; do
    [[ -n "$tags" ]] || continue
    for tag in ${tags//,/ }; do printf '%s\t%s\n' "$tag" "${built:0:16}"; done
  done | sed 's/T\([0-9][0-9]:\)/ \1/'
}

# The newest images, for picking one to release.
list_images() {
  local rows tag built
  rows="$(image_tags)" || { info "(couldn't list the images)"; return 0; }
  [[ -n "$rows" ]] || { info "(no images yet)"; return 0; }
  printf '    %-45s %s\n' TAG "BUILT (UTC)"
  while IFS=$'\t' read -r tag built; do printf '    %-45s %s\n' "$tag" "$built"; done < <(head -n "${1:-10}" <<<"$rows")
}
