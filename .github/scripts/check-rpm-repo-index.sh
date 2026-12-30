#!/bin/bash
# Waits until the RPM repository index lists every built package and fails if any stays missing
# Nexus rebuilds the index about 6 minutes after the last upload, dnf that reads it earlier finds onlyoffice-apps without its dependencies
# Usage: check-rpm-repo-index.sh <packages dir>; REPO_URL and CURL_AUTH_FILE (curl config with the credentials) come from the environment

set -euo pipefail

PACKAGES_DIR="$1"
WAIT_SECONDS=1200
INDEX_LIST=$(mktemp); trap 'rm -f "$INDEX_LIST"' EXIT

# A repeated run builds other files under the same names and the repository keeps the first ones, so the checksums are compared
built=$(find "$PACKAGES_DIR" -name "*.rpm" -exec sha256sum {} + | sort -k2)
[ -n "$built" ] || { echo "::error::No RPM packages in ${PACKAGES_DIR}"; exit 1; }

# No retries here: the loop below reads the index again
fetch() { curl -sS --fail --connect-timeout 20 --max-time 60 -K "$CURL_AUTH_FILE" "${REPO_URL%/}/$1"; }

# Prints the checksums of the packages in the index; fails when a rebuild replaces the list between the two requests
indexed_checksums() {
  local primary
  primary=$(fetch repodata/repomd.xml | grep -oE 'repodata/[^"]+-primary\.xml\.gz') || return 1
  fetch "$primary" | gzip -dc | grep -oE '<checksum [^>]+>[0-9a-f]{64}' | grep -oE '[0-9a-f]{64}$'
}

while true; do
  if indexed_checksums > "$INDEX_LIST"; then
    missing=$(grep -vFf "$INDEX_LIST" <<< "$built" | sed 's|.*/||' | paste -sd' ') || true
    if [ -z "$missing" ]; then
      echo "The repository index lists all built RPM packages"
      exit 0
    fi
  else
    missing="the index could not be read"
  fi
  [ "$SECONDS" -lt "$WAIT_SECONDS" ] || break
  echo "The repository index is not complete after ${SECONDS} of ${WAIT_SECONDS} s: ${missing}"
  sleep 30
done

echo "::error::The repository index is still not complete: ${missing}. A repeated run cannot replace stored packages, start a new one"
exit 1
