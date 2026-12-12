#!/usr/bin/env bash
# Puts Firebase Hosting (https://<HOSTING_SITE>.web.app) in front of the Cloud Run service:
# creates the site the first time, then publishes a release that sends every request to Cloud Run.
# Each release also clears Firebase's cache of old pages, so run it after every release (deploy.sh does).
# Skips itself when HOSTING_SITE is empty.   Run: bash deploy/5-hosting.sh

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
init

if [[ -z "$HOSTING_SITE" ]]; then
  say "Firebase Hosting: not used (HOSTING_SITE is empty in deploy.env)"
  exit 0
fi

require_gcloud
command -v firebase >/dev/null || die "Firebase CLI not found (Cloud Shell has it). Install: npm install -g firebase-tools"
firebase_ready || die "The Firebase CLI can't reach $PROJECT_ID: $FIREBASE_ERROR
  If it's about the login: firebase login --reauth --no-localhost (and check firebase login:list)"
service_exists || die "Cloud Run service $SERVICE doesn't exist yet. Run: bash deploy/4-release.sh"

say "Firebase Hosting site $HOSTING_SITE"
if hosting_site_exists; then
  item ok "Exists"
else
  firebase hosting:sites:create "$HOSTING_SITE" --project "$PROJECT_ID" --non-interactive \
    || die "Couldn't create the site. If the name is taken, change HOSTING_SITE in deploy.env (then a new build is needed)."
  item ok "Created"
fi

# Firebase serves only public/ itself; every other request goes to Cloud Run.
# public/ holds just robots.txt (keeps an internal tool out of search engines; delete that line for a public site).
# No index.html: it would hide the app.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/public"
printf 'User-agent: *\nDisallow: /\n' >"$work/public/robots.txt"
cat >"$work/firebase.json" <<JSON
{
  "hosting": {
    "site": "$HOSTING_SITE",
    "public": "public",
    "ignore": ["firebase.json", "**/.*"],
    "rewrites": [
      { "source": "**", "run": { "serviceId": "$SERVICE", "region": "$REGION" } }
    ]
  }
}
JSON

live="$(gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" \
  --format='value(spec.template.spec.containers[0].image)')"
say "Publishing $HOSTING_URL -> Cloud Run $SERVICE"
(cd "$work" && firebase deploy --only "hosting:$HOSTING_SITE" --project "$PROJECT_ID" --non-interactive \
  -m "Cloud Run $SERVICE, image ${live##*:}") \
  || die "Firebase deploy failed. The site on its run.app address is not affected."

say "Checking $HOSTING_URL"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 60 "$HOSTING_URL$HEALTH_PATH")" || code=000
case "$code" in
  200) item ok "$HEALTH_PATH answers 200" ;;
  403) item warn "403: Cloud Run refuses Firebase. The service must be public (see 4-release.sh's output)." ;;
  *) item warn "$HEALTH_PATH answered $code. A brand-new site can take a minute; try the URL again shortly." ;;
esac

say "Hosting done"
info "URL:    $HOSTING_URL"
info "Check:  open the site there and press one button that saves something (Server Actions must work behind Firebase)."
