#!/usr/bin/env bash
# Source pinning for Docker builds and the secure rebuild of released DocSpace images.
#
# Usage:
#   secure-rebuild.sh resolve-sources BRANCH [BUILDTOOLS_BRANCH] [SERVER_BRANCH] [CLIENT_BRANCH]
#       Prints the sources JSON of one build: the repository, branch and commit of each source repository.
#       Branches are picked as the Dockerfile picks them: an explicit branch must exist, an implicit one is
#       BRANCH when the repository has it and develop otherwise; plugins and campaigns build from master.
#   secure-rebuild.sh bake-args SOURCES_JSON
#       Prints one docker buildx bake --set option per line: the *_REPO, *_BRANCH and *_COMMIT build arguments
#       and the com.onlyoffice.docspace.<source>.* image labels that record them.
#   secure-rebuild.sh record-release RELEASE_VERSION BAKE_PRINT
#       Records in CONFIG a release: BAKE_PRINT is docker buildx bake --print of the released targets with the
#       4testing source tag (DOCKER_TAG); RELEASE_VERSION is N.N.N.N or N.N.N, as release-docker.sh takes it.
#       One record per release tag holds its services (bake targets), the source build, its commits (read from the
#       image labels) and the services whose latest tag points to it (checked per image). The released services
#       leave the older records of their line, so a service is rebuilt for every line it is published in, from the
#       release its N.N.N tag points to. A repeated release of the same tag and build adds its services to the record.
#
# Environment: CONFIG (default .github/secure-rebuild.json), FALLBACK_BRANCH (default develop).

set -euo pipefail

CONFIG="${CONFIG:-.github/secure-rebuild.json}"
FALLBACK_BRANCH="${FALLBACK_BRANCH:-develop}"
LABEL_PREFIX="com.onlyoffice.docspace"
SOURCES=(buildtools server client plugins campaigns)

die() { echo "::error::$*" >&2; exit 1; }

# Lists the branch REF and the tag REF of REPO (an annotated tag also with its peeled ^{} line).
# Plain ls-remote exits 0 with no output when nothing matches, so a failure is always an error
# (network, missing repository): it is retried, then fatal, and never mistaken for a missing branch.
list_refs() {
  local ATTEMPT REFS
  for ATTEMPT in 1 2 3; do
    REFS=$(git ls-remote "$1" "refs/heads/$2" "refs/tags/$2" "refs/tags/$2^{}") && { echo "$REFS"; return 0; }
    [ "$ATTEMPT" -eq 3 ] || sleep $((ATTEMPT * 5))
  done
  die "Cannot list the refs of $1"
}

branch_exists() {
  local REFS
  REFS=$(list_refs "$1" "$2") || exit 1
  awk -v ref="refs/heads/$2" '$2 == ref {found = 1} END {exit !found}' <<< "$REFS"
}

# Prints the commit of a branch or, as git clone -b accepts one too, of a tag, failing when neither exists.
# A branch wins over a tag of the same name, as with git clone -b. An annotated tag gives its peeled
# commit (the ^{} line), not the tag object, so the labels and checkouts get a commit.
branch_commit() {
  local REFS COMMIT
  REFS=$(list_refs "$1" "$2") || exit 1
  COMMIT=$(awk -v head="refs/heads/$2" -v tag="refs/tags/$2" -v peeled="refs/tags/$2^{}" '
    $2 == head {h = $1} $2 == tag {t = $1} $2 == peeled {p = $1}
    END {print h ? h : (p ? p : t)}' <<< "$REFS")
  [ -n "$COMMIT" ] || die "Branch or tag $2 does not exist in $1"
  [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "Cannot read the commit of $2 in $1"
  echo "$COMMIT"
}

# Prints the manifest digest of an image reference. Returns 1 at once for a missing tag; any other error
# (network, rate limit) is retried, then returns 2, so it is never taken for a missing tag.
manifest_digest() {
  local ATTEMPT OUT
  for ATTEMPT in 1 2 3; do
    if OUT=$(docker buildx imagetools inspect --format '{{json .Manifest.Digest}}' "$1" 2>&1); then
      jq -r . <<< "$OUT"; return 0
    fi
    grep -qi 'not found' <<< "$OUT" && return 1
    [ "$ATTEMPT" -eq 3 ] || sleep $((ATTEMPT * 5))
  done
  echo "::error::Cannot read $1: $OUT" >&2
  return 2
}

resolve_sources() {
  local BRANCH="${1:?branch}" BUILDTOOLS_BRANCH="${2:-}" SERVER_BRANCH="${3:-}" CLIENT_BRANCH="${4:-}"
  local -A REPO=(
    [buildtools]="https://github.com/ONLYOFFICE/DocSpace-buildtools.git"
    [server]="https://github.com/ONLYOFFICE/DocSpace-Server.git"
    [client]="https://github.com/ONLYOFFICE/DocSpace-Client.git"
    [plugins]="https://github.com/ONLYOFFICE/docspace-plugins.git"
    [campaigns]="https://github.com/ONLYOFFICE/ASC.Web.Campaigns.git"
  )
  local -A REF=(
    [buildtools]="${BUILDTOOLS_BRANCH:-$BRANCH}" [server]="$SERVER_BRANCH" [client]="$CLIENT_BRANCH"
    [plugins]=master [campaigns]=master
  )
  local NAME COMMIT RESULT='{}'
  for NAME in "${SOURCES[@]}"; do
    if [ -z "${REF[$NAME]}" ]; then
      if branch_exists "${REPO[$NAME]}" "$BRANCH"; then REF[$NAME]="$BRANCH"; else REF[$NAME]="$FALLBACK_BRANCH"; fi
    fi
    # A separate assignment: a failure inside a command substitution in jq's arguments would be lost
    COMMIT=$(branch_commit "${REPO[$NAME]}" "${REF[$NAME]}")
    RESULT=$(jq -c --arg name "$NAME" --arg repo "${REPO[$NAME]}" --arg branch "${REF[$NAME]}" --arg commit "$COMMIT" \
      '.[$name] = {repo: $repo, branch: $branch, commit: $commit}' <<< "$RESULT")
  done
  echo "$RESULT"
}

validate_sources() {
  jq -e --argjson names "$(printf '%s\n' "${SOURCES[@]}" | jq -R . | jq -sc .)" '
    (keys | sort) == ($names | sort)
    and all(.[]; (.repo | test("^https://github\\.com/[A-Za-z0-9-]+/[A-Za-z0-9._-]+\\.git$"))
                 and (.branch | test("^[A-Za-z0-9._/-]+$"))
                 and (.commit | test("^[0-9a-f]{40}$")))
  ' >/dev/null <<< "$1" || die "Invalid sources: $1"
}

bake_args() {
  local SOURCES_JSON="${1:?sources JSON}"
  validate_sources "$SOURCES_JSON"
  jq -r --arg prefix "$LABEL_PREFIX" '
    to_entries[] | .key as $name | .value | to_entries[]
    | "--set=*.args.\($name | ascii_upcase)_\(.key | ascii_upcase)=\(.value)",
      "--set=*.labels.\($prefix).\($name).\(.key)=\(.value)"
  ' <<< "$SOURCES_JSON"
}

record_release() {
  local RELEASE_VERSION="${1:?release version}" BAKE_PRINT="${2:?bake --print output}"
  # release-docker.sh publishes N.N.N.N (with its N.N.N line tag) and N.N.N (the line tag only)
  [[ "$RELEASE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "Release version must be N.N.N or N.N.N.N: $RELEASE_VERSION"
  local LINE="$RELEASE_VERSION" SERVICES IMAGE
  [[ "$RELEASE_VERSION" =~ ^([0-9]+\.){3}[0-9]+$ ]] && LINE="${RELEASE_VERSION%.*}"
  SERVICES=$(jq -c '.target | keys' <<< "$BAKE_PRINT")
  [ "$SERVICES" != "[]" ] || die "No released services"
  # Any released image tells the sources: all of them come from one build
  IMAGE=$(jq -r '(.target["onlyoffice-api"] // (.target | to_entries[0].value)).tags[0]' <<< "$BAKE_PRINT")
  local SOURCE_TAG="${IMAGE##*:}"
  [[ "$SOURCE_TAG" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Source tag must be N.N.N.N (product version and build number): $SOURCE_TAG"
  [ "${SOURCE_TAG%.*}" = "$LINE" ] || die "Source $SOURCE_TAG is not of the ${LINE} release line"

  [ -f "$CONFIG" ] || echo '{"releases": {}}' > "$CONFIG"
  # The sources of every platform are the same build, so one platform is enough.
  # A multi-platform image gives the config of each platform, a single-platform one gives its config only.
  local LABELS SOURCES_JSON
  LABELS=$(docker buildx imagetools inspect --format '{{json .Image}}' "$IMAGE" \
    | jq -c '(if has("config") then . else (.["linux/amd64"] // first(.[])) end).config.Labels // {}')
  SOURCES_JSON=$(jq -c --arg prefix "$LABEL_PREFIX." '
    with_entries(select(.key | startswith($prefix)))
    | reduce to_entries[] as $e ({}; ($e.key | ltrimstr($prefix) | split(".")) as $k | .[$k[0]][$k[1]] = $e.value)
  ' <<< "$LABELS")
  # A build from before the pinned sources (or from a commit without docker-build.sh) has no source labels: its
  # release is published, but it cannot be rebuilt from its commits, so it is not recorded
  if [ "$SOURCES_JSON" = "{}" ]; then
    echo "::warning::${IMAGE} has no ${LABEL_PREFIX}.* labels (built before the sources were recorded), ${RELEASE_VERSION} is not recorded for the secure rebuild"
    return 0
  fi
  validate_sources "$SOURCES_JSON"

  # latest is recorded for each service whose latest the release moved: release-docker.sh decides it per image
  # (see is_newest_release_line), so every released image is compared with its own latest
  local LATEST='[]' TARGET REF RELEASE_IMAGE RELEASE_DIGEST LATEST_DIGEST STATUS
  while read -r TARGET REF; do
    RELEASE_IMAGE="${REF%:*}"
    RELEASE_IMAGE="${RELEASE_IMAGE/\/4testing-//}"
    RELEASE_DIGEST=$(manifest_digest "${RELEASE_IMAGE}:${RELEASE_VERSION}") || die "${RELEASE_IMAGE}:${RELEASE_VERSION} is not readable"
    # No latest at all is a latest the release did not move; an unreadable one fails the record
    STATUS=0
    LATEST_DIGEST=$(manifest_digest "${RELEASE_IMAGE}:latest") || STATUS=$?
    [ "$STATUS" -ne 2 ] || die "Cannot tell whether ${RELEASE_IMAGE}:latest is ${RELEASE_VERSION}"
    [ "$LATEST_DIGEST" != "$RELEASE_DIGEST" ] || LATEST=$(jq -c --arg t "$TARGET" '. + [$t]' <<< "$LATEST")
  done < <(jq -r '.target | to_entries[] | "\(.key) \(.value.tags[0])"' <<< "$BAKE_PRINT")

  # The released services leave the older records of their line (their N.N.N tag now points to this release) and,
  # when the release moved latest, the latest list of every other record. Other lines keep their services: their
  # N.N.N.N and N.N.N tags stay published. A record without services left is dropped.
  # A repeated release of the same tag and build (a services_filter run for more of its services) adds to its record;
  # a repeated release from another build replaces it, the services of the older build are not published any more.
  local PREVIOUS
  PREVIOUS=$(jq -c --arg release "$RELEASE_VERSION" '.releases[$release] // {}' "$CONFIG")
  if [ "$PREVIOUS" != "{}" ] && [ "$(jq -r .source_tag <<< "$PREVIOUS")" != "$SOURCE_TAG" ]; then
    echo "::warning::${RELEASE_VERSION} was recorded from $(jq -r .source_tag <<< "$PREVIOUS"), it is recorded again from ${SOURCE_TAG}"
    PREVIOUS='{}'
  fi
  local TMP; TMP=$(mktemp)
  # The other records lose all services and latest of the merged record, so recording one run again on top of an
  # earlier record of it (see release-docker.yaml) gives the same result as recording both runs in turn.
  jq --arg line "$LINE" --arg release "$RELEASE_VERSION" --arg source "$SOURCE_TAG" --argjson latest "$LATEST" \
     --argjson services "$SERVICES" --argjson sources "$SOURCES_JSON" --argjson previous "$PREVIOUS" '
    ((($previous.services // []) + $services) | unique) as $all_services
    | (((($previous.latest // []) - $services) + $latest) | unique) as $all_latest
    | .releases |= (
      map_values(if .line == $line then .services -= $all_services | .latest -= $all_services else . end)
      | map_values(.latest -= $all_latest)
      | with_entries(select(.value.services != [] and .key != $release))
      | .[$release] = {line: $line, source_tag: $source, services: $all_services, latest: $all_latest, sources: $sources}
      | to_entries | sort_by(.key | split(".") | map(tonumber)) | reverse | from_entries
    )
  ' "$CONFIG" > "$TMP"
  mv "$TMP" "$CONFIG"
  echo "Recorded ${RELEASE_VERSION} (source ${SOURCE_TAG}, latest of $(jq length <<< "$LATEST") services) in ${CONFIG}:"
  jq --arg release "$RELEASE_VERSION" '.releases[$release]' "$CONFIG"
}

case "${1:-}" in
  resolve-sources) shift; resolve_sources "$@" ;;
  bake-args)       shift; bake_args "$@" ;;
  record-release)  shift; record_release "$@" ;;
  *) sed -n '2,20p' "$0" >&2; exit 2 ;;
esac
