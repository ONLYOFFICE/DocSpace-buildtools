#!/bin/bash
# Compares the files that OneClickInstall-Docs (docs), OneClickInstall-Workspace (workspace) and DocSpace-buildtools (apps) share with their copies in the other repositories.
# Usage: bash tests/lint/shared-files.sh docs|workspace|apps. The exit code is 1 when a copy differs: change it in the other repositories too.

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

OTHER_COPY=$(mktemp)
trap 'rm -f "$OTHER_COPY"' EXIT
DIFFERENT=0

for ENTRY in "${SHARED_FILES[@]}"; do
    read -r FILE OWNERS <<< "$ENTRY"
    [[ " $OWNERS " == *" $PRODUCT "* ]] || continue
    for OTHER in $OWNERS; do
        [ "$OTHER" != "$PRODUCT" ] || continue
        REPOSITORY="${REPOSITORIES[$OTHER]}"
        LOCAL_FILE=$(path_in "$PRODUCT" "$FILE")
        if ! curl -fsSL --retry 3 --retry-max-time 30 --max-time 30 -o "$OTHER_COPY" "https://raw.githubusercontent.com/ONLYOFFICE/$REPOSITORY/develop/$(path_in "$OTHER" "$FILE")"; then
            echo "::error::$FILE could not be downloaded from $REPOSITORY (develop), see the curl error above"
        elif ! diff -u --label "$REPOSITORY/$FILE" --label "$FILE" <(without_license "$OTHER_COPY") <(without_license "$LOCAL_FILE"); then
            echo "::error::$FILE differs from $REPOSITORY (develop)"
        else
            echo "ok: $FILE = $REPOSITORY"
            continue
        fi
        DIFFERENT=$((DIFFERENT + 1))
    done
done

[ "$DIFFERENT" -eq 0 ]
