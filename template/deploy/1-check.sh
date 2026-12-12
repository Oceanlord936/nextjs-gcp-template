#!/usr/bin/env bash
# Dry run. Reads deploy.env, asks Google what already exists and what your account may do,
# and reports what 2-setup.sh … 5-hosting.sh WOULD do.
# Changes nothing.   Run: bash deploy/1-check.sh

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
init
show_settings

say "Sign-in"
require_gcloud
item ok "Signed in as $ACCOUNT, project $PROJECT_ID is open"

say "What 2-setup.sh would do"
APIS_ALL_ON=no
if apis="$(missing_apis)"; then
  if [[ -z "$apis" ]]; then item ok "APIs: all on"; APIS_ALL_ON=yes; else item new "Turn on: $(echo $apis)"; fi
else
  item unknown "APIs: can't list them (2-setup.sh will assume they're on)"
fi
if repo_exists; then item ok "Image repository $REPOSITORY: exists"; else item new "Image repository $REPOSITORY: create it (Docker, $REGION)"; fi
if sa_exists; then
  item ok "App account $SA_EMAIL: exists"
  if missing="$(missing_roles)"; then
    if [[ -z "$missing" ]]; then
      item ok "Its roles: $([[ ${#ROLES[@]} -gt 0 ]] && echo "all ${#ROLES[@]} granted" || echo "none needed")"
    else
      while IFS= read -r role; do item new "Grant $role (needs Project IAM Admin; otherwise 2-setup.sh prints the command for an admin)"; done <<<"$missing"
    fi
  else
    item unknown "Its roles: can't read the project's roles from your account"
  fi
else
  item new "App account $SA_EMAIL: create it$([[ ${#ROLES[@]} -gt 0 ]] && echo ", then grant ${ROLES[*]}")"
fi

say "What 3-build.sh would do"
if [[ "$BUILD_WITH" == cloud ]]; then
  item new "Upload web/ to Cloud Build, build the image, store it in $REPOSITORY"
elif ! command -v docker >/dev/null; then
  item warn "BUILD_WITH=local but docker isn't installed here"
elif ! docker info >/dev/null 2>&1; then
  item warn "BUILD_WITH=local but docker isn't running: start Docker Desktop"
else
  item new "Build the image with docker here, push it to $REPOSITORY"
fi

say "What 4-release.sh would do"
if service_exists; then
  current="$(gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" \
    --format='value(spec.template.spec.containers[0].image)')"
  runs_as="$(gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" \
    --format='value(spec.template.spec.serviceAccountName)')"
  url="$(gcloud run services describe "$SERVICE" --region "$REGION" --project "$PROJECT_ID" --format='value(status.url)')"
  item ok "Cloud Run service $SERVICE: exists, $url"
  info "  live now: ${current##*/}, runs as ${runs_as:-default}"
  item new "Put the new image live as $SA_EMAIL, with every setting and env var from deploy.env"
else
  item new "Cloud Run service $SERVICE: create it in $REGION"
fi

say "What 5-hosting.sh would do"
if [[ -z "$HOSTING_SITE" ]]; then
  item ok "Nothing: HOSTING_SITE is empty, the site is only on its run.app address"
elif ! command -v firebase >/dev/null; then
  item warn "Firebase CLI not installed here (Cloud Shell has it): npm install -g firebase-tools"
elif ! firebase_ready; then
  item warn "Firebase CLI can't reach $PROJECT_ID: $FIREBASE_ERROR"
  info "  If it's about the login: firebase login --reauth --no-localhost (and check firebase login:list)"
else
  if hosting_site_exists; then item ok "Firebase site $HOSTING_SITE: exists"; else item new "Firebase site $HOSTING_SITE: create it"; fi
  item new "Publish $HOSTING_URL -> Cloud Run $SERVICE (also clears Firebase's cache of old pages)"
fi

say "Your permissions"
if missing="$(missing_permissions)"; then
  # Turning APIs on is only needed when one is off
  if [[ "$APIS_ALL_ON" == yes ]]; then missing="$(grep -v '^serviceusage.services.enable|' <<<"$missing" || true)"; fi
  if [[ -z "$missing" ]]; then
    item ok "Everything the scripts need"
  else
    while IFS= read -r entry; do item warn "Missing ${entry%%|*}  (${entry#*|})"; done <<<"$missing"
    info "First-time steps (create ...) only need theirs once."
  fi
else
  item unknown "Couldn't check your permissions"
fi

say "Dry run done: nothing was changed"
