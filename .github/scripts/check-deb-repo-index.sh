#!/bin/bash
# Checks that the DEB repository index lists every built package, uploads the missing ones again and fails if any stays missing
# Parallel uploads to the Nexus APT repository can store a package file without adding it to the index (Apps 4.1.0.874 lost files-worker)
# Usage: check-deb-repo-index.sh <packages dir>; REPO_URL and CURL_AUTH_FILE (curl config with the credentials) come from the environment

set -euo pipefail
shopt -s inherit_errexit

PACKAGES_DIR="$1"
INDEX_URL="${REPO_URL%/}/dists/stable/main/binary-all/Packages"
CHECK_ROUNDS=4
INDEX_LIST=$(mktemp); trap 'rm -f "$INDEX_LIST"' EXIT

# Prints the file names of a newline-separated list of paths on one line
file_names() { xargs -n1 basename <<< "$1" | paste -sd' '; }

# Prints the built packages whose name and version the repository index does not list
missing_packages() {
  local deb name version
  curl -sS --fail --retry 5 --retry-delay 10 --connect-timeout 60 --max-time 180 -K "$CURL_AUTH_FILE" "$INDEX_URL" \
    | awk '/^Package:/ {name = $2} /^Version:/ {print name " " $2}' > "$INDEX_LIST"
  find "$PACKAGES_DIR" -name "*.deb" | sort | while read -r deb; do
    # Plain assignments, so a failing dpkg-deb stops the script instead of reporting the package as missing
    name=$(dpkg-deb -f "$deb" Package)
    version=$(dpkg-deb -f "$deb" Version)
    grep -qxF "${name} ${version}" "$INDEX_LIST" || echo "$deb"
  done
}

for round in $(seq "$CHECK_ROUNDS"); do
  missing=$(missing_packages)
  if [ -z "$missing" ]; then
    echo "The repository index lists all built DEB packages"
    exit 0
  fi
  [ "$round" -lt "$CHECK_ROUNDS" ] || break
  echo "Not in the repository index (check ${round} of ${CHECK_ROUNDS}): $(file_names "$missing")"
  # The first round only waits, as the index can lag behind the last upload; later rounds upload the missing packages one by one
  # This repairs a package whose file was never stored; if Nexus refuses to replace a stored file, the step fails with the list
  if [ "$round" -gt 1 ]; then
    while read -r deb; do
      # The body of an error answer tells why the repository refused the package
      if curl -sS --fail-with-body --retry 3 --retry-delay 10 --connect-timeout 60 --max-time 180 -K "$CURL_AUTH_FILE" \
        -H "Content-Type: multipart/form-data" --data-binary "@${deb}" "$REPO_URL"; then
        echo "Uploaded again: $(basename "$deb")"
      else
        echo "::warning::Upload failed again: $(basename "$deb")"
      fi
    done <<< "$missing"
  fi
  sleep 30
done

echo "::error::The repository index does not list: $(file_names "$missing")"
exit 1
