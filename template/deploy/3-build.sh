#!/usr/bin/env bash
# Builds the app (web/) into a Docker image and stores it in Artifact Registry.
# BUILD_WITH in deploy.env picks how: cloud = Cloud Build, local = docker in this shell.
# Doesn't touch the live site: 4-release.sh puts an image live.   Run: bash deploy/3-build.sh

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
init
require_gcloud
repo_exists || die "The image repository $REPOSITORY doesn't exist yet. Run: bash deploy/2-setup.sh"

TAG="${IMAGE_TAG:-$(image_tag)}" # deploy.sh passes IMAGE_TAG, so it can release exactly this image
IMAGE="$IMAGE_BASE:$TAG"

# SERVER_ACTION_ORIGINS = the Firebase Hosting address, baked into the build (see web/next.config.ts).
if [[ "$BUILD_WITH" == cloud ]]; then
  say "Building with Cloud Build: upload web/, build, store the image"
  config="$(mktemp)"
  trap 'rm -f "$config"' EXIT
  cat >"$config" <<YAML
steps:
  - name: gcr.io/cloud-builders/docker
    args: ["build", "--build-arg", "SERVER_ACTION_ORIGINS=$SERVER_ACTION_ORIGINS", "--tag", "$IMAGE", "."]
images: ["$IMAGE"]
YAML
  gcloud builds submit "$WEB_DIR" --project "$PROJECT_ID" --config "$config" --quiet \
    || die "Cloud Build failed; the live site is unchanged. If it's a permission error, set BUILD_WITH=local in deploy.env."
else
  say "Building with docker in this shell"
  command -v docker >/dev/null || die "docker isn't installed here. Set BUILD_WITH=cloud in deploy.env."
  gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet
  # --provenance=false: no extra untagged records next to each image in Artifact Registry
  docker build --platform linux/amd64 --provenance=false \
    --build-arg "SERVER_ACTION_ORIGINS=$SERVER_ACTION_ORIGINS" --tag "$IMAGE" "$WEB_DIR" \
    || die "docker build failed; the live site is unchanged. (A Google-font fetch error usually passes on a retry.)"
  docker push "$IMAGE" || die "docker push failed; the live site is unchanged."
fi

say "Built"
info "Image: $IMAGE"
[[ -z "$HOSTING_SITE" ]] || info "Works behind: $HOSTING_URL"
info "To put it live: bash deploy/4-release.sh $TAG"
