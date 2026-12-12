#!/usr/bin/env bash
# Puts an image from Artifact Registry live on Cloud Run, with every setting and env var
# from deploy.env, then checks that the site answers.
# Run: bash deploy/4-release.sh          the newest image (normally the one 3-build.sh just made)
#      bash deploy/4-release.sh <tag>    a given image, for example an older one to undo a bad release

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
init
require_gcloud
(($# <= 1)) || die "Give at most one image tag."
sa_exists || die "The app account $SA_EMAIL doesn't exist yet. Run: bash deploy/2-setup.sh"

# Which image
all_tags="$(image_tags | cut -f1)" || die "Couldn't list the images in $REPOSITORY."
if [[ -n "${1:-}" ]]; then
  TAG="$1"
  [[ "$TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || die "Not a valid image tag: $TAG"
  if ! grep -qxF "$TAG" <<<"$all_tags"; then
    warn "No image tagged $TAG. The newest ones:"
    list_images 10
    exit 1
  fi
else
  TAG="$(head -n 1 <<<"$all_tags")"
  [[ -n "$TAG" ]] || die "No images in $REPOSITORY yet. Run: bash deploy/3-build.sh"
fi
IMAGE="$IMAGE_BASE:$TAG"

# Deploy. Every setting is given on every run, so the service always matches this repo.
# The env vars file REPLACES the service's env vars: change them in deploy.env, not in the console.
say "Putting $TAG live on $SERVICE"
env_yaml="$(mktemp)"
trap 'rm -f "$env_yaml"' EXIT
chmod 600 "$env_yaml"
q="'"
for v in "${APP_NAMES[@]}"; do
  value="${APP[$v]}"
  [[ -n "$value" ]] || continue
  printf "%s: '%s'\n" "$v" "${value//$q/$q$q}" >>"$env_yaml" # YAML single quotes: ' is written ''
done
[[ -s "$env_yaml" ]] || echo "DEPLOYED_BY: 'deploy.sh'" >>"$env_yaml" # an env vars file can't be empty
# Public = Cloud Run's sign-in check off. Not "allUsers": many organisations only allow company accounts in IAM.
if [[ "$PUBLIC_ACCESS" == yes ]]; then access=--no-invoker-iam-check; else access=--invoker-iam-check; fi
extra=()
[[ -z "$CLOUDSQL_INSTANCE" ]] || extra+=(--set-cloudsql-instances "$CLOUDSQL_INSTANCE")
gcloud run deploy "$SERVICE" --project "$PROJECT_ID" --region "$REGION" \
  --image "$IMAGE" --service-account "$SA_EMAIL" \
  --port 8080 --cpu "$CPU" --memory "$MEMORY" --min-instances 0 --max-instances "$MAX_INSTANCES" \
  --concurrency 80 --timeout "$TIMEOUT" --cpu-boost \
  --env-vars-file "$env_yaml" "$access" "${extra[@]}" --quiet \
  || die "Cloud Run deploy failed; the previous version is still live."
URL="$(gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" --format='value(status.url)')"

# Check
say "Checking the site"
auth=()
if [[ "$PUBLIC_ACCESS" == no ]]; then auth=(-H "Authorization: Bearer $(gcloud auth print-identity-token)"); fi
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 60 "${auth[@]}" "$URL$HEALTH_PATH")" || code=000
case "$code" in
  200) item ok "$HEALTH_PATH answers 200" ;;
  403)
    if [[ "$PUBLIC_ACCESS" == yes ]]; then
      item warn "403: the service isn't public. In the console: Cloud Run > $SERVICE > Security > Allow public access."
    else
      item warn "403: your account needs the Cloud Run Invoker role on $SERVICE to open it."
    fi
    ;;
  *)
    item warn "$HEALTH_PATH answered $code. Last log lines:"
    gcloud run services logs read "$SERVICE" --project "$PROJECT_ID" --region "$REGION" --limit 30 || true
    ;;
esac

say "Released"
info "URL:    $URL"
[[ -z "$HOSTING_SITE" ]] || info "        $HOSTING_URL after bash deploy/5-hosting.sh (deploy.sh runs it for you)"
info "Image:  $TAG"
info "Logs:   gcloud run services logs read $SERVICE --region $REGION --project $PROJECT_ID --limit 50"
info "Undo:   bash deploy/4-release.sh <older tag>   (newest images below)"
list_images 5
