#!/usr/bin/env bash
# Creates what's missing and keeps what exists: the Google APIs, the image repository,
# and the app's OWN service account with exactly the roles in SA_ROLES.
# Grants what your account may; prints the rest for an admin and stops.   Safe to run any time.
# Run: bash deploy/2-setup.sh

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
init
require_gcloud

enable_apis() {
  say "Google APIs"
  local apis
  if ! apis="$(missing_apis)"; then
    item unknown "Can't list them; assuming they're on"
    return
  fi
  if [[ -z "$apis" ]]; then
    item ok "All on"
    return
  fi
  info "Turning on: $(echo $apis)"
  # shellcheck disable=SC2086 # one API per word
  gcloud services enable $apis --project "$PROJECT_ID" \
    || die "Couldn't turn the APIs on (needs Service Usage Admin). Ask an admin: gcloud services enable $(echo $apis) --project $PROJECT_ID"
  item ok "Turned on"
}

ensure_repository() {
  say "Image repository $REPOSITORY ($REGION)"
  if repo_exists; then
    item ok "Exists"
    return
  fi
  gcloud artifacts repositories create "$REPOSITORY" --location "$REGION" --project "$PROJECT_ID" \
    --repository-format=docker --description="Docker images for $SERVICE" --quiet
  item ok "Created"
  # Keep the 5 newest images and delete older ones after a week, so storage doesn't grow forever.
  local policy
  policy="$(mktemp)"
  cat >"$policy" <<'JSON'
[
  {"name": "keep-newest-5", "action": {"type": "Keep"}, "mostRecentVersions": {"keepCount": 5}},
  {"name": "delete-old", "action": {"type": "Delete"}, "condition": {"tagState": "any", "olderThan": "7d"}}
]
JSON
  if gcloud artifacts repositories set-cleanup-policies "$REPOSITORY" --location "$REGION" --project "$PROJECT_ID" \
    --policy="$policy" --quiet >/dev/null; then
    item ok "Cleanup rule: keep the 5 newest images"
  else
    item warn "Couldn't set the cleanup rule; delete old images now and then"
  fi
  rm -f "$policy"
}

# The app runs as its OWN account, never the default compute account, with only the roles it needs.
ensure_service_account() {
  say "App account $SA_EMAIL"
  if sa_exists; then
    item ok "Exists"
    return
  fi
  [[ "$SA_EMAIL" == *"@$PROJECT_ID.iam.gserviceaccount.com" ]] \
    || die "$SA_EMAIL doesn't exist (or you can't see it), and it belongs to another project, so it can't be created here."
  gcloud iam service-accounts create "${SA_EMAIL%%@*}" --project "$PROJECT_ID" \
    --display-name="$SERVICE (Cloud Run)" \
    --description="Runs the $SERVICE website on Cloud Run. Roles: ${ROLES[*]:-none}." --quiet
  item ok "Created"
}

grant_role() {
  local try
  for try in 1 2 3; do # a brand-new account can take a few seconds before it can be granted anything
    gcloud projects add-iam-policy-binding "$PROJECT_ID" --member="serviceAccount:$SA_EMAIL" \
      --role="$1" --condition=None --quiet >/dev/null 2>&1 && return 0
    ((try < 3)) && sleep 10
  done
  return 1
}

ensure_roles() {
  say "Its roles (SA_ROLES)"
  if ((${#ROLES[@]} == 0)); then
    item ok "None needed"
    return
  fi
  local missing role failed=()
  missing="$(missing_roles)" || missing="$(printf '%s\n' "${ROLES[@]}")" # can't read them: try to grant all
  for role in "${ROLES[@]}"; do
    if ! grep -qxF "$role" <<<"$missing"; then item ok "$role"; continue; fi
    if grant_role "$role"; then item ok "$role: granted"; else failed+=("$role"); fi
  done
  if ((${#failed[@]})); then
    item warn "Your account can't grant ${failed[*]} (needs Project IAM Admin)"
    info "Ask an admin to run (once), then run this script again:"
    for role in "${failed[@]}"; do
      info "  gcloud projects add-iam-policy-binding $PROJECT_ID --member=serviceAccount:$SA_EMAIL --role=$role --condition=None"
    done
    die "The app account is missing roles; nothing was built or released, the live site is unchanged."
  fi
}

enable_apis
ensure_repository
ensure_service_account
ensure_roles
say "Setup done"
