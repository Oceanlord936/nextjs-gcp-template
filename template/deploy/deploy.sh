#!/usr/bin/env bash
# The normal way to deploy: a dry run, one question, then setup, build, release and hosting.
# Run from Cloud Shell: bash deploy/deploy.sh
# Each step is also its own script in this folder: 1-check.sh … 5-hosting.sh.
# Run with bash, not source: a stop then ends only the script, not the Cloud Shell terminal.

source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

bash "$DEPLOY_DIR/1-check.sh"

read -r -p $'\nGo ahead with setup, build, release and hosting? (y/n) ' answer
is_yes "$answer" || die "You answered '$answer', so nothing was changed. Run it again and type y to go ahead."

IMAGE_TAG="$(image_tag)"
export IMAGE_TAG # 3-build.sh uses it, so 4-release.sh puts exactly this image live
bash "$DEPLOY_DIR/2-setup.sh"
bash "$DEPLOY_DIR/3-build.sh"
bash "$DEPLOY_DIR/4-release.sh" "$IMAGE_TAG"
bash "$DEPLOY_DIR/5-hosting.sh" # skips itself when HOSTING_SITE is empty; also clears Firebase's cache of old pages
