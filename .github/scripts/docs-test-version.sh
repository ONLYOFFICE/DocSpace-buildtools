#!/bin/bash
# Prints the newest Docs version in development that has DEB and RPM builds, or nothing: then the released Docs is installed
# A new release or hotfix branch has no repositories until its first package build; 99.99.99 holds the builds of develop
# Usage: docs-test-version.sh <URL of the document-server-package repository>

set -euo pipefail

REPO_URL="https://s3.eu-west-1.amazonaws.com/repo-doc-onlyoffice-com/repo"
ANSWER=$(mktemp)
trap 'rm -f "${ANSWER}"' EXIT

# <file> <pattern>: whether the file is there and has such a line; S3 answers 403 for a missing file, any other error stops the script
repo_has() {
  local CODE MATCHES
  CODE=$(curl -sSL --retry 3 --retry-all-errors --max-time 120 -o "${ANSWER}" -w '%{http_code}' "${REPO_URL}/$1") || CODE="000"
  case "${CODE}" in
    # Not zgrep -q: it stops at the first match, and gzip then fails where SIGPIPE is ignored, as on the GitHub runners
    200) MATCHES=$(zgrep -c "$2" "${ANSWER}") && [ "${MATCHES}" -gt 0 ] ;;
    403 | 404) return 1 ;;
    *) echo "::error::The Docs test repositories do not answer: $1" >&2; exit 1 ;;
  esac
}

# The desktop editors share these repositories, so an index alone does not prove that Docs is in it
has_docs() {
  repo_has "centos/onlyoffice-dev-$1.repo" '^baseurl=' \
    && repo_has "centos/7/$1/repodata/primary.xml.gz" 'onlyoffice-documentserver-[0-9][^/"]*\.x86_64\.rpm"' \
    && repo_has "centos/7/$1/repodata/primary.xml.gz" 'onlyoffice-documentserver-[0-9][^/"]*\.aarch64\.rpm"' \
    && repo_has "debian/dists/stable/$1/binary-amd64/Packages" '^Package: onlyoffice-documentserver$' \
    && repo_has "debian/dists/stable/$1/binary-arm64/Packages" '^Package: onlyoffice-documentserver$'
}

VERSIONS=$(git ls-remote --heads "$1" 'refs/heads/release/v*' 'refs/heads/hotfix/v*' | sed 's|.*/v||' | sort -Vru)

for VERSION in ${VERSIONS} 99.99.99; do
  if has_docs "${VERSION}"; then
    echo "Docs ${VERSION} from the test repositories is used" >&2
    echo "${VERSION}"
    exit 0
  fi
  echo "::warning::No test packages of Docs ${VERSION} yet" >&2
done

echo "::warning::The released Docs is installed" >&2
