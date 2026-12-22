#!/bin/bash
set -euo pipefail

# Usage: meet-chat-sources.sh <branch>
# Clones onlyoffice-meet and onlyoffice-chat next to this repository, unless they are there: the given branch, else develop (main is the original project).
# They are only in Gitea, so the address and the credentials are those of this repository's own remote.

BRANCH=${1:?Usage: $0 <branch>}
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
REMOTE=$(git remote get-url origin)

for SERVICE in meet chat; do
  SOURCE_DIR="../onlyoffice-${SERVICE}"
  [ ! -d "$SOURCE_DIR" ] || { echo "[KEPT] ${SERVICE}: $(git -C "$SOURCE_DIR" log -1 --format='%h %s')"; continue; }
  URL="${REMOTE%/*}/onlyoffice-${SERVICE}"
  HEADS=$(git ls-remote "$URL" "refs/heads/${BRANCH}")
  # The chat's repository is a whole other product, its services are in rust/ only
  [ "$SERVICE" = chat ] && SPARSE=(--filter=blob:none --sparse) || SPARSE=()
  git clone -q --depth 1 --branch "$([ -n "$HEADS" ] && echo "$BRANCH" || echo develop)" "${SPARSE[@]}" "$URL" "$SOURCE_DIR"
  [ "$SERVICE" != chat ] || git -C "$SOURCE_DIR" sparse-checkout set rust
  echo "[OK] ${SERVICE}: $(git -C "$SOURCE_DIR" log -1 --format='%h %s')"
done
