#!/bin/bash
set -euo pipefail

# Usage: meet-chat-sources.sh <branch>
# Clones onlyoffice-meet and onlyoffice-chat anew into ../meet-chat-sources: the given branch, else develop (main is the original project).
# They are only in Gitea, so the address and the credentials are those of this repository's own remote.

BRANCH=${1:?Usage: $0 <branch>}
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
REMOTE=$(git remote get-url origin)
SOURCES_DIR="../meet-chat-sources"
CLONES_DIR="${SOURCES_DIR}.part" # Renamed at the end, so an interrupted run leaves nothing to build from

rm -rf "$SOURCES_DIR" "$CLONES_DIR"
for SERVICE in meet chat; do
  URL="${REMOTE%/*}/onlyoffice-${SERVICE}"
  SOURCE_DIR="${CLONES_DIR}/onlyoffice-${SERVICE}"
  HEADS=$(git ls-remote "$URL" "refs/heads/${BRANCH}")
  [ -n "$HEADS" ] && SOURCE_BRANCH=$BRANCH || SOURCE_BRANCH=develop
  if [ "$SERVICE" = chat ]; then
    # The chat's repository is a whole other product, its services are in rust/ only
    git clone -q --depth 1 --branch "$SOURCE_BRANCH" --filter=blob:none --sparse "$URL" "$SOURCE_DIR"
    git -C "$SOURCE_DIR" sparse-checkout set rust
  else
    git clone -q --depth 1 --branch "$SOURCE_BRANCH" "$URL" "$SOURCE_DIR"
  fi
  echo "[OK] ${SERVICE}: $(git -C "$SOURCE_DIR" log -1 --format='%h %s')"
done
mv "$CLONES_DIR" "$SOURCES_DIR"
