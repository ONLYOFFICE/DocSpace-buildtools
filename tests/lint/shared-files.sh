#!/bin/bash
# Compares the files that OneClickInstall-Docs (docs), OneClickInstall-Workspace (workspace) and DocSpace-buildtools (apps) share with their copies in the other repositories.
# Usage: bash tests/lint/shared-files.sh docs|workspace|apps. The exit code is 1 when a copy differs; in a pull request only the files that it changes count (all of them when it changes this script), the rest are warnings.
# A copy must be equal in the branch of the same name or in develop of the other repository: push a change to all the repositories in branches with the same name.

set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

# The shared files and the products that have them
SHARED_FILES=(
    ".shellcheckrc docs workspace apps"
    ".github/scripts/install-virtualbox.sh docs workspace apps"
    "common/containers.sh docs workspace"
    "common/deb.sh docs workspace apps"
    "common/deb-repos.sh workspace apps"
    "common/docker.sh docs workspace apps"
    "common/docs-db.sh docs workspace apps"
    "common/lib.sh docs workspace apps"
    "common/logging.sh docs workspace apps"
    "common/rpm.sh docs workspace apps"
    "common/swap.sh workspace apps"
    "tests/lint/shared-files.sh docs workspace apps"
    "tests/docker-args/check.sh docs workspace"
    "tests/fake-bin/docker docs workspace"
)

declare -A REPOSITORIES=([docs]=OneClickInstall-Docs [workspace]=OneClickInstall-Workspace [apps]=DocSpace-buildtools)

PRODUCT="${1:-}"
[ -n "$PRODUCT" ] && [ -n "${REPOSITORIES[$PRODUCT]:-}" ] || { echo "Usage: $0 docs|workspace|apps" >&2; exit 2; }

# Prints the path of a shared file in the repository of a product: DocSpace-buildtools keeps its installer in a subfolder
path_in() {
    case "$1 $2" in
        "apps common/"* ) echo "install/OneClickInstall/$2" ;;
        * ) echo "$2" ;;
    esac
}

# Prints a file without the license header, which OneClickInstall-Workspace does not have
without_license() {
    sed '/^ #/d' "$1" | cat -s
}

# GITHUB_HEAD_REF and GITHUB_BASE_REF are set only in a pull request
BRANCH="${GITHUB_HEAD_REF:-$(git branch --show-current)}"
if [ -n "${GITHUB_BASE_REF:-}" ]; then
    CHANGED_FILES=$(git diff --no-renames --name-only "origin/$GITHUB_BASE_REF...HEAD") || exit 2
fi

# Prints the commits and names of the branches to compare with: raw.githubusercontent.com caches a file of a branch for minutes, but not of a commit
find_versions() {
    git ls-remote --exit-code "https://github.com/ONLYOFFICE/$1" "refs/heads/$BRANCH" refs/heads/develop | sed 's|refs/heads/||'
}

declare -A VERSIONS
for OTHER in "${!REPOSITORIES[@]}"; do
    [ "$OTHER" != "$PRODUCT" ] || continue
    VERSIONS[$OTHER]=$(find_versions "${REPOSITORIES[$OTHER]}") || { echo "::error::The branches of ${REPOSITORIES[$OTHER]} could not be read"; exit 1; }
done

OTHER_COPY=$(mktemp)
trap 'rm -f "$OTHER_COPY"' EXIT
FAILED=0

for ENTRY in "${SHARED_FILES[@]}"; do
    read -r FILE OWNERS <<< "$ENTRY"
    [[ " $OWNERS " == *" $PRODUCT "* ]] || continue
    for OTHER in $OWNERS; do
        [ "$OTHER" != "$PRODUCT" ] || continue
        REPOSITORY="${REPOSITORIES[$OTHER]}"
        LOCAL_FILE=$(path_in "$PRODUCT" "$FILE")
        DETAILS=""
        BRANCHES=""
        while read -r COMMIT OTHER_BRANCH; do
            if DETAILS+=$(curl -fsSL --retry 3 --retry-max-time 30 --max-time 30 -o "$OTHER_COPY" "https://raw.githubusercontent.com/ONLYOFFICE/$REPOSITORY/$COMMIT/$(path_in "$OTHER" "$FILE")" 2>&1 &&
                diff -u --label "$REPOSITORY/$FILE ($OTHER_BRANCH)" --label "$FILE" <(without_license "$OTHER_COPY") <(without_license "$LOCAL_FILE")); then
                echo "ok: $FILE = $REPOSITORY ($OTHER_BRANCH)"
                continue 2
            fi
            DETAILS+=$'\n'
            BRANCHES+="${BRANCHES:+, }$OTHER_BRANCH"
        done <<< "${VERSIONS[$OTHER]}"
        PROBLEM="$FILE is not the same in $REPOSITORY ($BRANCHES) or could not be downloaded, see above"
        printf '%s' "$DETAILS"
        if [ -z "${GITHUB_BASE_REF:-}" ] || grep -qxF -e "$LOCAL_FILE" -e tests/lint/shared-files.sh <<< "$CHANGED_FILES"; then
            echo "::error::$PROBLEM"
            FAILED=1
        else
            echo "::warning::$PROBLEM, but this pull request does not change it"
        fi
    done
done

exit "$FAILED"
