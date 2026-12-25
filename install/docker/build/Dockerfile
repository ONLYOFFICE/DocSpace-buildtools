# syntax=docker/dockerfile:1-labs

ARG PRODUCT=onlyoffice
ARG SRC_PATH="/app/onlyoffice/src"
ARG BUILD_PATH="/var/www"
ARG DOTNET_SDK="mcr.microsoft.com/dotnet/sdk:11.0"
ARG DOTNET_RUN="mcr.microsoft.com/dotnet/aspnet:11.0"
# aspnet:11.0 is Ubuntu 26.04, which lacks libxml2.so.2 for the ffvideo ffmpeg and an openresty repo, so the runtime images stay on noble
ARG DOTNET_RUN_BASE="ubuntu:noble"
ARG BUSYBOX_VERSION="1.37"
ARG PYTHON_VERSION="3.12-slim"
ARG NODE_PATCH_VERSION="26.15.0"
ARG NODE_VERSION="${NODE_PATCH_VERSION}-trixie-slim"
ARG OPENRESTY_VERSION="1.31.9.1-1"
ARG PLUGIN_NODE_TYPES_VERSION="18.19.0"
ARG JAVA_VERSION="25"
ARG JAVA_RUN_VERSION="${JAVA_VERSION}-jre"
ARG MAVEN_VERSION="3.9-eclipse-temurin-${JAVA_VERSION}"
# Released MCP server, pinned by version and digest; pass a 4testing image here to try a pre-release build
ARG MCP_IMAGE="onlyoffice/docspace-mcp:3.4.1@sha256:406aa4388d8bafa20a2b21888c4d6418bc0a73e4e95223a9986d7499a94088f1"
# ffmpeg helper image built from Dockerfile.ffvideo, pinned by digest; rebuild it and update both together
ARG FFVIDEO_IMAGE="onlyoffice/ffvideo:7.1@sha256:ad4b8dfa2f601763bf004dc0ddee8a5f786b2d3169a21a0f5d6b0a2322a6db72"
# Meetings and the team chat of the standalone image, the same tags as MEET_IMAGE_NAME and CHAT_IMAGE_NAME in ../.env: main-build.yml passes those here (build.hcl), a build by hand and the workflow of master take these
ARG MEET_IMAGE="onlyoffice/4testing-meet:376b9629bf"
ARG CHAT_IMAGE="onlyoffice/4testing-chat:81558bb093"

# Retries a download command with growing pauses: Ubuntu mirror syncs and Maven Central 429 answers pass within minutes
FROM scratch AS retry-helper
COPY --chmod=755 <<'EOF' /retry
#!/bin/sh
# apt-get update only warns and exits 0 on a failed fetch unless Error-Mode is "any"; Acquire::Retries retries single files
if [ "$1" = "apt-get" ]; then shift; set -- apt-get -o APT::Update::Error-Mode=any -o Acquire::Retries=3 "$@"; fi
ATTEMPT=1
until "$@"; do
    STATUS=$?
    [ "$ATTEMPT" -lt 5 ] || exit "$STATUS"
    echo "retry: '$*' failed with ${STATUS} (attempt ${ATTEMPT} of 5), next one in $((ATTEMPT * 20))s" >&2
    sleep $((ATTEMPT * 20))
    ATTEMPT=$((ATTEMPT + 1))
done
EOF

# Image resources
FROM --platform=$BUILDPLATFORM python:${PYTHON_VERSION} AS src
ARG GIT_BRANCH="master"
ARG FALLBACK_BRANCH="develop"
ARG BUILDTOOLS_BRANCH=""
ARG SERVER_BRANCH=""
ARG CLIENT_BRANCH=""
ARG SRC_PATH="/app/onlyoffice/src"
ARG BUILD_PATH="/var/www"
ARG PRODUCT_VERSION=0.0.0
ARG BUILD_NUMBER=0
ARG DEBUG_INFO="true"
# Exact commits (secure-rebuild.sh bake-args): when set, these are built instead of the branch tips
ARG BUILDTOOLS_COMMIT=""
ARG SERVER_COMMIT=""
ARG CLIENT_COMMIT=""
ARG PLUGINS_COMMIT=""
ARG CAMPAIGNS_COMMIT=""
ARG PLUGINS_BRANCH="master"
ARG CAMPAIGNS_BRANCH="master"

ARG BUILDTOOLS_REPO="https://github.com/ONLYOFFICE/DocSpace-buildtools.git"
ARG SERVER_REPO="https://github.com/ONLYOFFICE/DocSpace-Server.git"
ARG CLIENT_REPO="https://github.com/ONLYOFFICE/DocSpace-Client.git"
ARG PLUGINS_REPO="https://github.com/ONLYOFFICE/docspace-plugins.git"
ARG CAMPAIGNS_REPO="https://github.com/ONLYOFFICE/ASC.Web.Campaigns.git"

RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    set -eux; \
    retry apt-get update; \
    retry apt-get install -y --no-install-recommends \
    git curl; \
    rm -rf /var/lib/apt/lists/*

# The branch tip invalidates the cached clone below; pinned commits do that through their build arguments
RUN --mount=type=secret,id=github_token,env=GITHUB_TOKEN sh -ec '\
    [ -n "${BUILDTOOLS_COMMIT}" ] || curl --retry 3 --retry-delay 2 --retry-connrefused -fsSL \
      -H "Accept: application/vnd.github+json" \
      ${GITHUB_TOKEN:+-H "Authorization: Bearer ${GITHUB_TOKEN}"} \
      "https://api.github.com/repos/ONLYOFFICE/DocSpace-buildtools/git/refs/heads/${BUILDTOOLS_BRANCH:-$GIT_BRANCH}" -o version.json'

# The src stage is never shipped, so the helper is copied here and the marked block below keeps its plain RUN line
COPY --from=retry-helper /retry /usr/local/bin/retry

# BEGIN_SOURCE
RUN <<'EOF'
#!/bin/bash
    set -e
    # Calls the retry helper by its exact path, or runs the command once where the helper is missing
    run_retry() { if [ -x /usr/local/bin/retry ]; then /usr/local/bin/retry "$@"; else "$@"; fi; }

    git_clone() {
        local REPO=$1 DEST=$2 EXTRA_OPTS=$3 FALLBACK=${4:-$FALLBACK_BRANCH}
        local BRANCH=${5:-} REFS
        # An explicit override may also name a tag, as git clone -b accepts one
        local PATTERNS=("refs/heads/${BRANCH:-$GIT_BRANCH}")
        [ -z "$BRANCH" ] || PATTERNS+=("refs/tags/${BRANCH}")
        # ls-remote without --exit-code fails only on errors, so a network error is retried instead of silently building the fallback branch
        REFS=$(run_retry git ls-remote "${REPO}" "${PATTERNS[@]}")
        # Explicit overrides must exist; only implicit branches may fall back.
        if [ -z "$BRANCH" ]; then
            BRANCH=$([ -n "${REFS}" ] && echo "${GIT_BRANCH}" || echo "${FALLBACK}")
        elif [ -z "${REFS}" ]; then
            echo "Branch or tag ${BRANCH} not found in ${REPO}" >&2
            return 1
        fi
        # Checked once, so the cleanup below removes only what a failed attempt of this clone left (a submodule that failed)
        [ -z "$(ls -A "${DEST}" 2>/dev/null)" ] || { echo "${DEST} already exists and is not empty" >&2; return 1; }
        run_retry bash -c 'git clone $1 -b "$2" "$3" "$4" || { STATUS=$?; rm -rf "$4"; exit "$STATUS"; }' _ "${EXTRA_OPTS}" "${BRANCH}" "${REPO}" "${DEST}"
    }

    # Fetches one exact commit; the branch is checked out under its name for debuginfo.py
    git_clone_commit() {
        local REPO=$1 DEST=$2 BRANCH=$3 COMMIT=$4
        [[ "${COMMIT}" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid commit for ${REPO}: '${COMMIT}'" >&2; return 1; }
        git init -q "${DEST}"
        git -C "${DEST}" remote add origin "${REPO}"
        run_retry git -C "${DEST}" fetch -q --depth 30 origin "${COMMIT}"
        git -C "${DEST}" checkout -q -B "${BRANCH}" "${COMMIT}"
        run_retry git -C "${DEST}" submodule update -q --init --recursive --depth 1
    }

    PIDS=()
    if [ -n "${BUILDTOOLS_COMMIT}" ]; then
        git_clone_commit "${BUILDTOOLS_REPO}" "${SRC_PATH}/buildtools" "${BUILDTOOLS_BRANCH:-$GIT_BRANCH}" "${BUILDTOOLS_COMMIT}" & PIDS+=($!)
        git_clone_commit "${SERVER_REPO}"     "${SRC_PATH}/server"     "${SERVER_BRANCH:-$GIT_BRANCH}"     "${SERVER_COMMIT}" & PIDS+=($!)
        git_clone_commit "${CLIENT_REPO}"     "${SRC_PATH}/client"     "${CLIENT_BRANCH:-$GIT_BRANCH}"     "${CLIENT_COMMIT}" & PIDS+=($!)
        git_clone_commit "${PLUGINS_REPO}"    "${SRC_PATH}/plugins"    "${PLUGINS_BRANCH}"                 "${PLUGINS_COMMIT}" & PIDS+=($!)
        git_clone_commit "${CAMPAIGNS_REPO}"  "${SRC_PATH}/campaigns"  "${CAMPAIGNS_BRANCH}"               "${CAMPAIGNS_COMMIT}" & PIDS+=($!)
        for PID in "${PIDS[@]}"; do wait "${PID}" || exit 1; done
        exit 0
    fi

    DEPTH=$([[ "${DEBUG_INFO,,}" =~ ^(true|1|yes)$ ]] && echo 30 || echo 1)
    git_clone "${BUILDTOOLS_REPO}" "${SRC_PATH}/buildtools" "--recurse-submodules --depth ${DEPTH}" "$FALLBACK_BRANCH" "$BUILDTOOLS_BRANCH" & PIDS+=($!)
    git_clone "${SERVER_REPO}"     "${SRC_PATH}/server"     "--recurse-submodules --depth ${DEPTH}" "$FALLBACK_BRANCH" "$SERVER_BRANCH" & PIDS+=($!)
    git_clone "${CLIENT_REPO}"     "${SRC_PATH}/client"     "--recurse-submodules --depth ${DEPTH}" "$FALLBACK_BRANCH" "$CLIENT_BRANCH" & PIDS+=($!)
    git_clone "${PLUGINS_REPO}" "${SRC_PATH}/plugins" "--depth 1" "${PLUGINS_BRANCH}" & PIDS+=($!)
    git_clone "${CAMPAIGNS_REPO}" "${SRC_PATH}/campaigns" "--depth 1" "${CAMPAIGNS_BRANCH}" & PIDS+=($!)

    for PID in "${PIDS[@]}"; do wait "${PID}" || exit 1; done
EOF
# END_SOURCE

WORKDIR ${SRC_PATH}/buildtools/config
# The secret is optional: debuginfo.py falls back to unauthenticated GitHub API
# calls, which are rate-limited per IP but enough for one repository.
RUN --mount=type=secret,id=github_token,env=GITHUB_TOKEN <<EOF
#!/bin/bash
    mkdir -p /app/onlyoffice/config/ && \
    ls | grep -Ev 'test|\.dev\.|nginx' | xargs cp -r -t /app/onlyoffice/config/
    cd ${SRC_PATH}
    mkdir -p /etc/nginx/conf.d && cp -f buildtools/config/nginx/onlyoffice*.conf /etc/nginx/conf.d/
    mkdir -p /etc/nginx/includes/ && cp -f buildtools/config/nginx/includes/onlyoffice*.conf /etc/nginx/includes/ && cp -f buildtools/config/nginx/includes/server-*.conf /etc/nginx/includes/
    sed -i "s/\"number\".*,/\"number\": \"${PRODUCT_VERSION}.${BUILD_NUMBER}\",/g" /app/onlyoffice/config/appsettings.json
#    sed -e 's/#//' -i /etc/nginx/conf.d/onlyoffice.conf
    if [[ "${DEBUG_INFO,,}" =~ ^(true|1|yes)$ ]]; then
        pip install --no-cache-dir -r ${SRC_PATH}/buildtools/tools/requirements.txt --break-system-packages && \
        python3 ${SRC_PATH}/buildtools/tools/debuginfo.py && \
        pip cache purge
    fi
    find ${SRC_PATH}/buildtools/install/docker -name "*.sh" -exec chmod +x {} +
    find ${SRC_PATH} -name '.git' -type d -prune -exec rm -rf {} +
EOF

# Shared .NET build source
FROM --platform=$BUILDPLATFORM $DOTNET_SDK AS build-dotnet-base
ARG DEBIAN_FRONTEND=noninteractive
ARG SRC_PATH

ENV DOTNET_CLI_TELEMETRY_OPTOUT=1
ENV DOTNET_NOLOGO=1
ENV MSBUILDDISABLENODEREUSE=1

# Publish each "<project or solution> [extra publish args]" argument for both architectures into publish-<arch>, then drop the sources
COPY --chmod=755 <<'EOF' /usr/local/bin/publish-dotnet
#!/bin/bash
set -eux
PUBLISH_ARGS=(-c Release --self-contained false -p:DebugType=None -p:DebugSymbols=false -p:UseAppHost=false)
for PAIR in "linux-x64:amd64" "linux-arm64:arm64"; do
    RID="${PAIR%%:*}"
    ARCH="${PAIR##*:}"
    for SPEC in "$@"; do
        read -ra SPEC_ARGS <<< "${SPEC}"
        dotnet publish "${SPEC_ARGS[0]}" "${PUBLISH_ARGS[@]}" -r "${RID}" "${SPEC_ARGS[@]:1}"
    done
    mv "${SRC_PATH}/publish" "${SRC_PATH}/publish-${ARCH}"
done
dotnet nuget locals all --clear
rm -rf "${SRC_PATH}/server"
EOF

WORKDIR ${SRC_PATH}/server
COPY --from=src ${SRC_PATH}/server/ .

# Main .NET services build
FROM build-dotnet-base AS build-dotnet
ARG SRC_PATH

RUN publish-dotnet \
    "common/Tools/ASC.Migration.Runner/ASC.Migration.Runner.csproj -o ${SRC_PATH}/publish/services/ASC.Migration.Runner/service/" \
    "ASC.Web.slnx -p:PublishProfile=ReleaseProfile"

# Monolith .NET build for the standalone and stack images: only the Monolith (it brings DocStore along) and the Migration Runner, not every service of the solution
FROM build-dotnet-base AS build-dotnet-standalone
ARG SRC_PATH

RUN set -eux; \
    publish-dotnet \
        "common/Tools/ASC.Migration.Runner/ASC.Migration.Runner.csproj -o ${SRC_PATH}/publish/services/ASC.Migration.Runner/service/" \
        "common/services/ASC.Monolith/ASC.Monolith.csproj -p:PublishProfile=ReleaseProfile"; \
    for ARCH in amd64 arm64; do \
        [ -n "$(ls -A "${SRC_PATH}/publish-${ARCH}/services/ASC.Monolith/service/DocStore" 2>/dev/null)" ] || \
            { echo "DocStore is missing from the ${ARCH} Monolith publish output" >&2; exit 1; }; \
    done; \
    # librdkafka builds that never load on Ubuntu (the per-service images keep them, dotnetstore checks every asset of deps.json): the Alpine one, and on x64 librdkafka.so,
    # which needs the RHEL name libsasl2.so.3, so Confluent.Kafka falls back to centos8-librdkafka.so there; arm64 has no centos8 build and keeps librdkafka.so
    find "${SRC_PATH}"/publish-*/services -type f -name 'alpine-librdkafka.so' -delete; \
    find "${SRC_PATH}"/publish-*/services -type f -name 'centos8-librdkafka.so' -execdir rm -f librdkafka.so \;

# ASC.Site.Core build
FROM build-dotnet-base AS build-site-core
ARG SRC_PATH

RUN publish-dotnet "common/services/ASC.Site.Core/ASC.Site.Core.csproj -o ${SRC_PATH}/publish/services/ASC.Site.Core/service/"

# NuGet packages that several .NET services use go once into dotnetstore; the per-service images share it as one layer
FROM --platform=$BUILDPLATFORM python:${PYTHON_VERSION} AS build-dotnet-store
ARG SRC_PATH
ARG BUILD_PATH
ARG TARGETARCH
COPY --from=src ${SRC_PATH}/buildtools/install/common/dotnet-store.py /usr/local/bin/dotnet-store.py
COPY --from=build-dotnet ${SRC_PATH}/publish-${TARGETARCH}/services ${SRC_PATH}/publish-${TARGETARCH}/services
RUN SERVICES="${SRC_PATH}/publish-${TARGETARCH}/services" && \
    python3 /usr/local/bin/dotnet-store.py --store "${SRC_PATH}/publish-${TARGETARCH}/dotnetstore" --probing-path "${BUILD_PATH}/dotnetstore" \
        "${SERVICES}/ASC.AI/service" \
        "${SERVICES}/ASC.AI.Worker/service" \
        "${SERVICES}/ASC.ApiSystem/service" \
        "${SERVICES}/ASC.ClearEvents/service" \
        "${SERVICES}/ASC.Data.Backup/service" \
        "${SERVICES}/ASC.Data.Backup.Worker/service" \
        "${SERVICES}/ASC.Files/service" \
        "${SERVICES}/ASC.Files.Worker/service" \
        "${SERVICES}/ASC.Migration.Runner/service" \
        "${SERVICES}/ASC.Notify/service" \
        "${SERVICES}/ASC.People/service" \
        "${SERVICES}/ASC.Studio.Notify/service" \
        "${SERVICES}/ASC.TelegramService/service" \
        "${SERVICES}/ASC.Web.Api/service" \
        "${SERVICES}/ASC.Web.HealthChecks.UI/service" \
        "${SERVICES}/ASC.Web.Studio/service"

# node build
FROM --platform=$BUILDPLATFORM node:${NODE_VERSION} AS build-node-services
ARG SRC_PATH
WORKDIR ${SRC_PATH}/server
COPY --from=src ${SRC_PATH}/server/common/ASC.SsoAuth ./common/ASC.SsoAuth
COPY --from=src ${SRC_PATH}/server/common/ASC.AI.Chat ./common/ASC.AI.Chat

# Node.js 26+ images ship no yarn (and 25+ no corepack): yarn 1.22.22 is the one the Node.js 24 and 25 images had,
# it hands each service over to the yarn release its .yarnrc.yml names in yarnPath
# Only production dependencies: the lockfile is checked first, then dev dependencies are dropped; AI.Chat runs its .ts sources, they stay
# Runs on the build host for both CPUs: under QEMU Node.js 26 dies with SIGILL on some runners, on every retry
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    set -e; command -v yarn >/dev/null || { retry npm install -g yarn@1.22.22 && npm cache clean --force; }; \
    for svc in ASC.SsoAuth ASC.AI.Chat; do \
    (cd ${SRC_PATH}/server/common/$svc && retry yarn install --immutable && retry yarn workspaces focus --production) || exit; \
    done && \
    yarn cache clean --all && \
    find ${SRC_PATH}/server/common -regextype posix-extended -type f \( -regex '.*\.(js|mjs|cjs|css|ts|mts|cts)\.map' -o \( -path '*/node_modules/*' -regex '.*\.d\.[cm]?ts' \) \) -delete && \
    # The yarn release and install state (.yarn) and the AI.Chat package tarball are needed only by the install
    rm -rf ${SRC_PATH}/server/common/*/.yarn ${SRC_PATH}/server/common/*/*.tgz

# .yarnrc.yml installs esbuild, the only package with CPU-specific files, for both CPUs (Bug 84155), the image keeps its own; ARG stays below the install so that both CPUs share it
ARG TARGETARCH
RUN rm -rf "${SRC_PATH}/server/common/ASC.AI.Chat/node_modules/@esbuild/linux-$([ "${TARGETARCH}" = amd64 ] && echo arm64 || echo x64)" && \
    # Fails the build if .yarnrc.yml no longer brings the esbuild of this CPU
    ls "${SRC_PATH}/server/common/ASC.AI.Chat/node_modules/@esbuild"/linux-*/bin/esbuild

# build frondend from client
FROM --platform=$BUILDPLATFORM node:${NODE_VERSION} AS build-node
ARG SRC_PATH
ARG DEPLOY_ARGS="deploy"

WORKDIR ${SRC_PATH}
COPY --from=src ${SRC_PATH}/buildtools/config ./buildtools/config
COPY --from=src ${SRC_PATH}/client/ ./client

WORKDIR ${SRC_PATH}/client
ENV PNPM_HOME=/tmp/pnpm
# The Next.js build of @docspace/sdk needs more than 4 GB of heap, as client's packages/sdk/Dockerfile allows; keep in sync with install/common/packages-build.sh
ENV NODE_OPTIONS="--max-old-space-size=8192"
# pnpm version comes from client/package.json "packageManager"; do not `corepack prepare pnpm@latest --activate`, it pins nothing.
RUN (command -v corepack >/dev/null || npm install -g corepack) && \
    corepack enable && \
    pnpm install && \
    pnpm run ${DEPLOY_ARGS} && \
    # Source maps, type declarations inside node_modules and translation tool metadata (locales/.meta) are not needed at runtime
    find ${SRC_PATH}/publish/web -regextype posix-extended -type f \( -regex '.*\.(js|mjs|cjs|css|ts|mts|cts)\.map' -o \( -path '*/node_modules/*' -regex '.*\.d\.[cm]?ts' \) \) -delete && \
    find ${SRC_PATH}/publish/web -type d -path '*/locales/.meta' -prune -exec rm -rf {} + && \
    # File-trace manifests (.nft.json) and the build tools the trace pulls in (bundlers, Sass, the React compiler, sharp: image optimization is off or unused) are not loaded at runtime
    find ${SRC_PATH}/publish/web -type f -name '*.nft.json' -delete && \
    find ${SRC_PATH}/publish/web -type d -path '*/node_modules/.pnpm' -prune -exec sh -c 'cd "$1" && rm -rf @img+sharp* sharp@* @esbuild+* esbuild@* webpack@* sass@* babel-plugin-react-compiler@* terser@* minimizer-webpack-plugin@*' _ {} \; && \
    rm -rf "$(pnpm store path)" /root/.cache ${SRC_PATH}/client ${SRC_PATH}/buildtools

RUN find "${SRC_PATH}/publish/web" -mindepth 4 -maxdepth 4 -name ".next" -type d | \
    while IFS= read -r NEXT_DIR; do \
        APP_NAME=$(basename "$(dirname "$NEXT_DIR")") && \
        mkdir -p "${SRC_PATH}/publish/static/${APP_NAME}/static" && \
        cp -a "${NEXT_DIR}/static/chunks" "${NEXT_DIR}/static/css" "${NEXT_DIR}/static/media" \
            "${SRC_PATH}/publish/static/${APP_NAME}/static/" ; \
    done

# The Next.js apps of the node-services image share one node_modules in ${BUILD_PATH}/node_modules; the per-app images keep their own, standalone (deploy:preview) already has one
FROM build-node AS build-node-shared
ARG SRC_PATH
ARG BUILD_PATH
RUN set -eux; \
    WEB="${SRC_PATH}/publish/web"; \
    mkdir -p "${WEB}/node_modules"; \
    for APP in login editor sdk management; do \
        cp -a --update=none "${WEB}/${APP}/node_modules/." "${WEB}/node_modules/"; \
        # The apps trace different subsets of a package, so the shared copy is their union; a file that differs between apps stops the build
        if diff -rq --no-dereference "${WEB}/${APP}/node_modules" "${WEB}/node_modules" | grep -v "^Only in ${WEB}/node_modules"; then exit 1; fi; \
        rm -rf "${WEB}/${APP}/node_modules"; \
        ln -s "${BUILD_PATH}/node_modules" "${WEB}/${APP}/node_modules"; \
    done

# The standalone image (deploy:preview) runs nginx and the Next.js apps together: nginx serves /var/www/build/<app>/static and the apps reach the same files through a symlink
FROM build-node AS build-node-standalone
ARG SRC_PATH
ARG BUILD_PATH
RUN set -eux; \
    for NEXT_STATIC in "${SRC_PATH}"/publish/web/apps/packages/*/.next/static; do \
        APP_NAME=$(basename "$(dirname "$(dirname "$NEXT_STATIC")")"); \
        # The build manifests under static/<buildId> are served by Next.js only, the build copy gets them so that the symlink resolves them too
        cp -a --update=none "${NEXT_STATIC}/." "${SRC_PATH}/publish/static/${APP_NAME}/static/"; \
        diff -r "${NEXT_STATIC}" "${SRC_PATH}/publish/static/${APP_NAME}/static"; \
        rm -rf "${NEXT_STATIC}"; \
        ln -s "${BUILD_PATH}/build/${APP_NAME}/static" "${NEXT_STATIC}"; \
    done

# build plugins
FROM --platform=$BUILDPLATFORM node:${NODE_VERSION} AS build-plugins
ARG SRC_PATH
ARG PLUGIN_NODE_TYPES_VERSION
ENV PLUGIN_NODE_TYPES_VERSION=${PLUGIN_NODE_TYPES_VERSION}

COPY --from=src ${SRC_PATH}/plugins ${SRC_PATH}/plugins
COPY --from=src ${SRC_PATH}/buildtools/install/common/plugins-build.sh ${SRC_PATH}/buildtools/install/common/plugins-build.sh
WORKDIR ${SRC_PATH}/buildtools/install/common
# plugins-build.sh runs yarn 1 (--ignore-engines, --no-cache); Node.js 26+ images no longer ship yarn
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    retry apt-get -y update && \
    retry apt-get install --no-install-recommends -yq unzip jq && \
    { command -v yarn >/dev/null || { npm install -g yarn@1.22.22 && npm cache clean --force; }; } && \
    mkdir -p "${SRC_PATH}/plugins/publish" && \
    bash plugins-build.sh "${SRC_PATH}/plugins" && \
    find "${SRC_PATH}/plugins" -mindepth 1 -maxdepth 1 ! -name "publish" -exec rm -rf {} + && \
    rm -rf ${SRC_PATH}/buildtools

# java build
# Not used since ASC.Identity moved to .NET: no target depends on build-java or javarun, so BuildKit skips them.
# Both stages and docker-identity-entrypoint.sh are removed in the next release.
FROM --platform=$BUILDPLATFORM maven:${MAVEN_VERSION} AS build-java
ARG SRC_PATH

WORKDIR ${SRC_PATH}/server/common/ASC.Identity/
COPY --from=src ${SRC_PATH}/server/common/ASC.Identity/ .

# Maven Central answers CI runners with 429 for longer than the retries wait, so Central is read through Google's mirror of it
COPY <<'EOF' /root/.m2/settings.xml
<settings xmlns="http://maven.apache.org/SETTINGS/1.2.0">
  <mirrors>
    <mirror>
      <id>google-maven-central</id>
      <url>https://maven-central.storage-download.googleapis.com/maven2/</url>
      <mirrorOf>central</mirrorOf>
    </mirror>
  </mirrors>
</settings>
EOF

RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    mkdir -p ${SRC_PATH}/publish/services/ASC.Identity.Registration && \
    mkdir -p ${SRC_PATH}/publish/services/ASC.Identity.Authorization && \
    mkdir -p ${SRC_PATH}/publish/services/ASC.Identity.minified && \
    retry mvn -Dmaven.repo.local=/tmp/m2/repository -B dependency:go-offline && \
    retry mvn -Dmaven.repo.local=/tmp/m2/repository clean package -B -DskipTests -pl authorization/authorization-container,registration/registration-container -am && \
    retry mvn -Dmaven.repo.local=/tmp/m2/repository clean package -Pminified -DskipTests -Dfmt.skip=true -T1 -pl minified -am -B && \
    mv -f ${SRC_PATH}/server/common/ASC.Identity/authorization/authorization-container/target/*.jar ${SRC_PATH}/publish/services/ASC.Identity.Authorization/app.jar && \
    mv -f ${SRC_PATH}/server/common/ASC.Identity/registration/registration-container/target/*.jar ${SRC_PATH}/publish/services/ASC.Identity.Registration/app.jar && \
    mv -f ${SRC_PATH}/server/common/ASC.Identity/minified/target/*.jar ${SRC_PATH}/publish/services/ASC.Identity.minified/app.jar && \
    rm -rf ${SRC_PATH}/server /tmp/m2

FROM $DOTNET_RUN AS dotnet-runtime

FROM $DOTNET_RUN_BASE AS dotnetrun
ARG SECURITY_UPGRADE=false
# Secure rebuild: the system packages of the base image are brought up to date, also those whose update needs a new
# package (plain upgrade keeps them back and still succeeds); changed config files are kept
# (no dpkg prompt, which would fail a build without a terminal)
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    if [ "${SECURITY_UPGRADE}" = true ]; then retry apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y --with-new-pkgs -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade && rm -rf /var/lib/apt/lists/*; fi
ARG BUILD_PATH
ARG SRC_PATH
ARG TARGETARCH
ARG DEBIAN_FRONTEND=noninteractive
ENV BUILD_PATH=${BUILD_PATH}
ENV SRC_PATH=${SRC_PATH}
ENV TARGETARCH=${TARGETARCH}
ENV APP_STORAGE_ROOT=/app/onlyoffice/data/ \
    LOG_DIR=/var/log/onlyoffice \
    PATH_TO_CONF=/app/onlyoffice/config \
    ASPNETCORE_HTTP_PORTS=8080 \
    DOTNET_RUNNING_IN_CONTAINER=true

# The .NET runtime of the official image on top of its noble dependencies, as the noble aspnet images of MCR are built
COPY --from=dotnet-runtime /usr/share/dotnet /usr/share/dotnet
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    retry apt-get -y update && \
    retry apt-get install --no-install-recommends -yq ca-certificates libgcc-s1 libicu74 libssl3t64 libstdc++6 tzdata tzdata-legacy && \
    ln -s /usr/share/dotnet/dotnet /usr/bin/dotnet && \
    dotnet --list-runtimes && \
    retry apt-get install --no-install-recommends -yq adduser nano curl libgdiplus iproute2 python3-requests python3-jsonpath-ng && \
    addgroup --system --gid 107 onlyoffice && \
    adduser -uid 104 --quiet --home /var/www/onlyoffice --system --gid 107 onlyoffice && \
    mkdir -p /var/log/onlyoffice /app/onlyoffice/data && \
    chown -R onlyoffice:onlyoffice /app/onlyoffice /var/log /var/www /run && \
    rm -rf /var/lib/apt/lists/* /tmp/*

COPY --from=src --chown=onlyoffice:onlyoffice /app/onlyoffice/config /app/onlyoffice/config/
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-entrypoint.py /usr/bin/docker-entrypoint.py

USER onlyoffice
EXPOSE 5050
ENTRYPOINT ["python3", "/usr/bin/docker-entrypoint.py"]

FROM dotnetrun AS dotnetrun-store
ARG SRC_PATH
ARG BUILD_PATH
ARG TARGETARCH
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/dotnetstore ${BUILD_PATH}/dotnetstore

FROM node:${NODE_VERSION} AS noderun
ARG SECURITY_UPGRADE=false
# Secure rebuild: the system packages of the base image are brought up to date, also those whose update needs a new
# package (plain upgrade keeps them back and still succeeds); changed config files are kept
# (no dpkg prompt, which would fail a build without a terminal)
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    if [ "${SECURITY_UPGRADE}" = true ]; then retry apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y --with-new-pkgs -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade && rm -rf /var/lib/apt/lists/*; fi
ARG BUILD_PATH
ARG SRC_PATH
ENV BUILD_PATH=${BUILD_PATH}
ENV SRC_PATH=${SRC_PATH}
ENV APP_STORAGE_ROOT=/app/onlyoffice/data/ \
    LOG_DIR=/var/log/onlyoffice \
    PATH_TO_CONF=/app/onlyoffice/config

RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    retry apt-get -y update && \
    retry apt-get install --no-install-recommends -yq adduser nano curl iproute2 python3-requests python3-jsonpath-ng && \
    addgroup --system --gid 107 onlyoffice && \
    adduser -uid 104 --quiet --home /var/www/onlyoffice --system --gid 107 onlyoffice && \
    mkdir -p /var/log/onlyoffice /app/onlyoffice/data /var/www /run && \
    chown -R onlyoffice:onlyoffice /app/onlyoffice /var/log /var/www /run && \
    rm -rf /var/lib/apt/lists/* /tmp/*

COPY --from=src --chown=onlyoffice:onlyoffice /app/onlyoffice/config /app/onlyoffice/config/
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-entrypoint.py /usr/bin/docker-entrypoint.py
USER onlyoffice
EXPOSE 5050
ENTRYPOINT ["python3", "/usr/bin/docker-entrypoint.py"]

FROM eclipse-temurin:${JAVA_RUN_VERSION} AS javarun
ARG SECURITY_UPGRADE=false
# Secure rebuild: the system packages of the base image are brought up to date, also those whose update needs a new
# package (plain upgrade keeps them back and still succeeds); changed config files are kept
# (no dpkg prompt, which would fail a build without a terminal)
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    if [ "${SECURITY_UPGRADE}" = true ]; then retry apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y --with-new-pkgs -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade && rm -rf /var/lib/apt/lists/*; fi
ARG BUILD_PATH
ARG SRC_PATH
ENV BUILD_PATH=${BUILD_PATH}
ENV LOG_DIR=/var/log/onlyoffice

RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    retry apt-get -y update && \
    retry apt-get install --no-install-recommends -yq adduser nano curl && \
    addgroup --system --gid 107 onlyoffice && \
    adduser -uid 104 --quiet --home /var/www/onlyoffice --system --gid 107 onlyoffice && \
    mkdir -p /var/log/onlyoffice /var/www/onlyoffice && \
    chown -R onlyoffice:onlyoffice /var/log /var/www /run && \
    rm -rf /var/lib/apt/lists/* /tmp/*

COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-identity-entrypoint.sh /usr/bin/docker-identity-entrypoint.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/entrypoints/entrypoint-functions.sh /usr/bin/entrypoint-functions.sh
USER onlyoffice
ENTRYPOINT ["/bin/bash", "/usr/bin/docker-identity-entrypoint.sh"]

## Nginx router otel lua dependencies ##
# Built on the -fat flavour of the same OpenResty release the router runs, so
# the native pb.so is linked against the LuaJIT ABI that ships at runtime.
FROM openresty/openresty:${OPENRESTY_VERSION}-bookworm-fat AS otel-build
# Git tags and the luarocks registry are both mutable, so every dependency is
# fetched as a tarball and checked against a pinned sha256 before it is used.
# Renovate bumps a "renovate:" version and ga-common's pin-checksums.mjs the checksum of its "checksum:" tarball; by hand: curl -sL <url> | sha256sum
# renovate: datasource=github-tags depName=yangxikun/opentelemetry-lua extractVersion=^v(?<version>[0-9]+\.[0-9]+\.[0-9]+)$
ARG OPENTELEMETRY_LUA_VERSION=0.2.6
# checksum: yangxikun/opentelemetry-lua https://github.com/yangxikun/opentelemetry-lua/archive/refs/tags/v{{version}}.tar.gz
ARG OPENTELEMETRY_LUA_SHA256=645259acbc5af7f5b374fdad102c961584aa831a20a7bc392e34ec557acf6314
# renovate: datasource=github-tags depName=ledgetech/lua-resty-http extractVersion=^v(?<version>[0-9]+\.[0-9]+\.[0-9]+)$
ARG LUA_RESTY_HTTP_VERSION=0.18.0
# checksum: ledgetech/lua-resty-http https://github.com/ledgetech/lua-resty-http/archive/refs/tags/v{{version}}.tar.gz
ARG LUA_RESTY_HTTP_SHA256=d84e87bfea7bc1b91c52a27c9464d1412823ce748fd13d3885308f21166f946b
# renovate: datasource=github-tags depName=starwing/lua-protobuf extractVersion=^(?<version>[0-9]+\.[0-9]+\.[0-9]+)$
ARG LUA_PROTOBUF_VERSION=0.6.0
# checksum: starwing/lua-protobuf https://github.com/starwing/lua-protobuf/archive/refs/tags/{{version}}.tar.gz
ARG LUA_PROTOBUF_SHA256=466b7baaaabc036cba8c5060736a2761cc3ef18de6f9d42efcf778b9df2e0e59

RUN set -eu; \
    fetch_verified() { \
        curl -fsSL -o /tmp/dep.tar.gz "$1"; \
        echo "$2  /tmp/dep.tar.gz" | sha256sum -c -; \
        tar -xzf /tmp/dep.tar.gz -C /tmp; \
        rm -f /tmp/dep.tar.gz; \
    }; \
    fetch_verified https://github.com/starwing/lua-protobuf/archive/refs/tags/${LUA_PROTOBUF_VERSION}.tar.gz ${LUA_PROTOBUF_SHA256}; \
    cd /tmp/lua-protobuf-${LUA_PROTOBUF_VERSION}; \
    rockspec="$(find rockspecs -name "lua-protobuf-${LUA_PROTOBUF_VERSION}-*.rockspec" | sort | tail -1)"; \
    test -n "$rockspec" || { echo "no rockspec for lua-protobuf ${LUA_PROTOBUF_VERSION}" >&2; exit 1; }; \
    /usr/local/openresty/luajit/bin/luarocks make "$rockspec"; \
    cd /; \
    mkdir -p /usr/local/openresty/site/lualib/resty; \
    fetch_verified https://github.com/yangxikun/opentelemetry-lua/archive/refs/tags/v${OPENTELEMETRY_LUA_VERSION}.tar.gz ${OPENTELEMETRY_LUA_SHA256}; \
    cp -r /tmp/opentelemetry-lua-${OPENTELEMETRY_LUA_VERSION}/lib/opentelemetry /usr/local/openresty/site/lualib/; \
# otel/init.lua hands the exporter the bare collector URL because http_client.new
# is where the /v1/traces suffix comes from. Fail the build if a version bump ever
# changes that, rather than silently posting every span to the wrong path.
    /usr/local/openresty/luajit/bin/luajit -e 'package.loaded["resty.http"] = {}; package.path = "/usr/local/openresty/site/lualib/?.lua;" .. package.path; local client = require("opentelemetry.trace.exporter.http_client"); local uri = client.new("http://collector:4318", 1, {}).uri; assert(uri == "http://collector:4318/v1/traces", "opentelemetry-lua http_client.new no longer appends /v1/traces, it built " .. uri)'; \
    fetch_verified https://github.com/ledgetech/lua-resty-http/archive/refs/tags/v${LUA_RESTY_HTTP_VERSION}.tar.gz ${LUA_RESTY_HTTP_SHA256}; \
    cp -r /tmp/lua-resty-http-${LUA_RESTY_HTTP_VERSION}/lib/resty/. /usr/local/openresty/site/lualib/resty/; \
    rm -rf /tmp/*

## Nginx image ##
FROM openresty/openresty:${OPENRESTY_VERSION}-bookworm AS router
ARG SECURITY_UPGRADE=false
# Secure rebuild: the system packages of the base image are brought up to date, also those whose update needs a new
# package (plain upgrade keeps them back and still succeeds); changed config files are kept
# (no dpkg prompt, which would fail a build without a terminal)
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    if [ "${SECURITY_UPGRADE}" = true ]; then retry apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y --with-new-pkgs -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade && rm -rf /var/lib/apt/lists/*; fi
ARG SRC_PATH
ARG BUILD_PATH
ARG COUNT_WORKER_CONNECTIONS=1024

ENV DNS_NAMESERVER=127.0.0.11 \
    COUNT_WORKER_CONNECTIONS=$COUNT_WORKER_CONNECTIONS \
    MAP_HASH_BUCKET_SIZE=""

RUN mkdir -p /var/log/nginx/ && \
    addgroup --system --gid 107 onlyoffice && \
    adduser -uid 104 --quiet --home /var/www/onlyoffice --system --gid 107 onlyoffice && \
    # onlyoffice owns only what the start scripts rewrite (configuration directories, the generated nginx.conf, logs, /run); the binaries and libraries stay with root
    for path in /etc/nginx /etc/nginx/conf.d /etc/nginx/nginx.conf /run /var/log/nginx /var/cache/nginx /usr/local/openresty/nginx/conf/nginx.conf /usr/local/openresty/nginx/logs; do \
        [ ! -e "$path" ] || chown onlyoffice:onlyoffice "$path"; \
    done

# copy static services files and config values 
COPY --from=src --chown=onlyoffice:onlyoffice /etc/nginx/conf.d /etc/nginx/conf.d
COPY --from=src --chown=onlyoffice:onlyoffice /etc/nginx/includes /etc/nginx/includes
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/client ${BUILD_PATH}/client
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/public ${BUILD_PATH}/public
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/static ${BUILD_PATH}/build
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/config/nginx/html /etc/nginx/html
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/campaigns/src/campaigns ${BUILD_PATH}/public/campaigns
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/config/nginx/router/docker-entrypoint.d /docker-entrypoint.d
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/config/nginx/router/docker-entrypoint.sh /usr/bin/docker-entrypoint.sh
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/config/nginx/nginx.conf.template /etc/nginx/nginx.conf.template
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/config/nginx/router/templates/upstream.conf.template /etc/nginx/templates/upstream.conf.template
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/prepare-nginx-router.sh /docker-entrypoint.d/prepare-nginx-router.sh

# opentelemetry tracing: lua sdk + deps and the otel nginx wiring
COPY --from=otel-build --chown=onlyoffice:onlyoffice /usr/local/openresty/site/lualib /usr/local/openresty/site/lualib
COPY --from=otel-build --chown=onlyoffice:onlyoffice /usr/local/openresty/luajit/lib/lua/5.1 /usr/local/openresty/luajit/lib/lua/5.1
COPY --from=otel-build --chown=onlyoffice:onlyoffice /usr/local/openresty/luajit/share/lua/5.1 /usr/local/openresty/luajit/share/lua/5.1
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/config/nginx/lua /etc/nginx/lua
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/config/nginx/router/otel.conf /etc/nginx/conf.d/00-otel.conf

# changes for upstream configure
RUN sed -i 's/127.0.0.1:5010/$service_api_system/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5012/$service_backup/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5007/$service_files/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5004/$service_people_server/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5000/$service_api/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5003/$service_studio/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5157/$service_ai/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:9837/$service_ai_chat/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:9834/$service_sso/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5013/$service_doceditor/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5099/$service_sdk/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5011/$service_login/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:9090/$service_identity_api/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:8080/$service_identity/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5015/$service_management/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5033/$service_healthchecks/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/127.0.0.1:5601/$dashboards_host:5601/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/$public_root/\/var\/www\/public\//' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i 's/http:\/\/172.*/$document_server;/' /etc/nginx/conf.d/onlyoffice.conf && \
    sed -i '/client_body_temp_path/ i \ \ \ \ $MAP_HASH_BUCKET_SIZE' /etc/nginx/nginx.conf.template && \
    sed -i 's/\(worker_connections\).*;/\1 $COUNT_WORKER_CONNECTIONS;/' /etc/nginx/nginx.conf.template && \
    sed -i -e '/^user/s/^/#/' -e 's#/etc/nginx/mime.types#mime.types#' /etc/nginx/nginx.conf.template

USER onlyoffice

ENTRYPOINT  [ "/usr/bin/docker-entrypoint.sh" ]

CMD ["/usr/local/openresty/bin/openresty", "-g", "daemon off;"]

## Management ##
FROM noderun AS management
WORKDIR ${BUILD_PATH}/products/ASC.Management/management
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/management/ .

CMD ["server.js", "ASC.Management"]

## Sdk ##
FROM noderun AS sdk
WORKDIR ${BUILD_PATH}/products/ASC.Sdk/sdk
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/sdk/ .

CMD ["server.js", "ASC.Sdk"]

## Doceditor ##
FROM noderun AS doceditor
WORKDIR ${BUILD_PATH}/products/ASC.Editors/editor
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/editor/ .

CMD ["server.js", "ASC.Editors"]

## Login ##
FROM noderun AS login
WORKDIR ${BUILD_PATH}/products/ASC.Login/login
COPY --from=build-node --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/login/ .

CMD ["server.js", "ASC.Login"]

## ASC.Data.Backup.Worker ##
FROM dotnetrun-store AS backup_worker
WORKDIR ${BUILD_PATH}/services/ASC.Data.Backup.Worker/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Data.Backup.Worker/service/  .

CMD ["ASC.Data.Backup.Worker.dll", "ASC.Data.Backup.Worker", "core:eventBus:subscriptionClientName=asc_event_bus_backup_queue"]

# ASC.ApiSystem ##
FROM dotnetrun-store AS api_system
WORKDIR ${BUILD_PATH}/services/ASC.ApiSystem/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.ApiSystem/service/  .

CMD ["ASC.ApiSystem.dll", "ASC.ApiSystem"]

## ASC.ClearEvents ##
FROM dotnetrun-store AS clear-events
WORKDIR ${BUILD_PATH}/services/ASC.ClearEvents/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.ClearEvents/service/  .

CMD ["ASC.ClearEvents.dll", "ASC.ClearEvents"]

## ASC.Data.Backup ##
FROM dotnetrun-store AS backup
WORKDIR ${BUILD_PATH}/services/ASC.Data.Backup/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Data.Backup/service/ .

CMD ["ASC.Data.Backup.dll", "ASC.Data.Backup"]

## ASC.Files ##
FROM dotnetrun-store AS files
WORKDIR ${BUILD_PATH}/products/ASC.Files/server/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Files/service/ .

CMD ["ASC.Files.dll", "ASC.Files"]

FROM ${FFVIDEO_IMAGE} AS ffvideo

## ASC.Files.Worker ##
FROM dotnetrun-store AS files_worker
ENV LD_LIBRARY_PATH=/usr/local/lib:/usr/local/lib64
WORKDIR ${BUILD_PATH}/products/ASC.Files/service/
USER root

COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Files.Worker/service/ .

# Copy ffmpeg binary and essential libraries
COPY --from=ffvideo --chown=onlyoffice:onlyoffice /app/src/ /
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
  set -eux; \
  PKGS="libasound2t64 libv4l-0t64 libxml2 libgomp1"; \
  [ "$TARGETARCH" = "amd64" ] && PKGS="$PKGS libx11-xcb1 libxcb-dri3-0 libxcb-shape0 libxcb-xfixes0 libxfixes3 ocl-icd-libopencl1"; \
  retry apt-get update && retry apt-get install -y --no-install-recommends $PKGS && rm -rf /var/lib/apt/lists/* /tmp/*

USER onlyoffice

CMD ["ASC.Files.Worker.dll", "ASC.Files.Worker", "core:eventBus:subscriptionClientName=asc_event_bus_files_service_queue"]

## ASC.Notify ##
FROM dotnetrun-store AS notify
WORKDIR ${BUILD_PATH}/services/ASC.Notify/service
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Notify/service/ .

CMD ["ASC.Notify.dll", "ASC.Notify", "core:eventBus:subscriptionClientName=asc_event_bus_notify_queue"]

## ASC.People ##
FROM dotnetrun-store AS people_server
WORKDIR ${BUILD_PATH}/products/ASC.People/server/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.People/service/ .

CMD ["ASC.People.dll", "ASC.People"]

## ASC.AI ##
FROM dotnetrun-store AS ai
WORKDIR ${BUILD_PATH}/products/ASC.AI/server/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.AI/service/ .

CMD ["ASC.AI.dll", "ASC.AI"]

## ASC.AI.Worker ##
FROM dotnetrun-store AS ai_worker
WORKDIR ${BUILD_PATH}/products/ASC.AI/service/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.AI.Worker/service/ .

CMD ["ASC.AI.Worker.dll", "ASC.AI.Worker", "core:eventBus:subscriptionClientName=asc_event_bus_ai_service_queue"] 

## ASC.AI.Chat ##
FROM noderun AS ai-chat
WORKDIR ${BUILD_PATH}/services/ASC.AI.Chat/
COPY --from=build-node-services --chown=onlyoffice:onlyoffice ${SRC_PATH}/server/common/ASC.AI.Chat .

CMD  ["server.js", "ASC.AI.Chat"]

## ASC.SsoAuth ##
FROM noderun AS ssoauth
WORKDIR ${BUILD_PATH}/services/ASC.SsoAuth/
COPY --from=build-node-services --chown=onlyoffice:onlyoffice  ${SRC_PATH}/server/common/ASC.SsoAuth .

CMD ["app.js", "ASC.SsoAuth"]

## ASC.Studio.Notify ##
FROM dotnetrun-store AS studio_notify
WORKDIR ${BUILD_PATH}/services/ASC.Studio.Notify/service/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Studio.Notify/service/ .

CMD ["ASC.Studio.Notify.dll", "ASC.Studio.Notify", "core:eventBus:subscriptionClientName=asc_event_bus_studio_notify_queue"]

## ASC.Web.Api ##
FROM dotnetrun-store AS api
WORKDIR ${BUILD_PATH}/studio/ASC.Web.Api/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Web.Api/service/ .

CMD ["ASC.Web.Api.dll", "ASC.Web.Api"]

## ASC.Web.Studio ##
FROM dotnetrun-store AS studio
WORKDIR ${BUILD_PATH}/studio/ASC.Web.Studio/
COPY --from=build-plugins --chown=onlyoffice:onlyoffice ${SRC_PATH}/plugins/publish/ ${BUILD_PATH}/studio/plugins
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Web.Studio/service/ .

CMD ["ASC.Web.Studio.dll", "ASC.Web.Studio", "core:eventBus:subscriptionClientName=asc_event_bus_webstudio_queue"]

## ASC.Web.HealthChecks.UI ##
FROM dotnetrun-store AS healthchecks
WORKDIR ${BUILD_PATH}/services/ASC.Web.HealthChecks.UI/service
ENV PATH_TO_CONF=${BUILD_PATH}/services/ASC.Web.HealthChecks.UI/service

COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-healthchecks-entrypoint.sh /usr/bin/docker-healthchecks-entrypoint.sh
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Web.HealthChecks.UI/service/ .

ENTRYPOINT ["/bin/bash", "/usr/bin/docker-healthchecks-entrypoint.sh"]
CMD ["ASC.Web.HealthChecks.UI.dll", "ASC.Web.HealthChecks.UI"]

## ASC.TelegramService ##
FROM dotnetrun-store AS telegram
WORKDIR ${BUILD_PATH}/services/ASC.TelegramService/service/
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.TelegramService/service/ .

CMD ["ASC.TelegramService.dll", "ASC.TelegramService", "core:eventBus:subscriptionClientName=asc_event_bus_telegram_queue"]

## ASC.Migration.Runner ##
FROM dotnetrun-store AS onlyoffice-migration-runner
WORKDIR ${BUILD_PATH}/services/ASC.Migration.Runner/

COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-migration-entrypoint.sh /usr/bin/docker-migration-entrypoint.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/entrypoints/entrypoint-functions.sh /usr/bin/entrypoint-functions.sh
COPY --from=build-dotnet-store --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Migration.Runner/service/ .

ENTRYPOINT ["/bin/bash", "/usr/bin/docker-migration-entrypoint.sh"]

## ASC.Site.Core ##
FROM dotnetrun AS site-core
WORKDIR ${BUILD_PATH}/services/ASC.Site.Core/service
COPY --from=build-site-core --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Site.Core/service/ .

CMD ["ASC.Site.Core.dll", "ASC.Site.Core"]

## ASC.Identity ##
# One service under two image names; only the log name differs
FROM dotnetrun AS identity-api
WORKDIR ${BUILD_PATH}/services/ASC.Identity/
COPY --from=build-dotnet --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Identity/service/ .
CMD ["ASC.Identity.dll", "ASC.Identity.Registration"]

FROM identity-api AS identity-authorization
CMD ["ASC.Identity.dll", "ASC.Identity.Authorization"]

## image for k8s bin-share ##
FROM busybox:${BUSYBOX_VERSION} AS bin_share
ARG SRC_PATH
ARG BUILD_PATH
RUN mkdir -p /app/ASC.Files/server && \
    mkdir -p /app/ASC.People/server && \
    mkdir -p /app/ASC.AI/server && \
    addgroup --system --gid 107 onlyoffice && \
    adduser -u 104 onlyoffice --home /var/www/onlyoffice --system -G onlyoffice
USER onlyoffice
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-bin-share-entrypoint.sh /usr/bin/docker-entrypoint.sh
COPY --from=files --chown=onlyoffice:onlyoffice ${BUILD_PATH}/products/ASC.Files/server/ /app/ASC.Files/server/
COPY --from=people_server --chown=onlyoffice:onlyoffice ${BUILD_PATH}/products/ASC.People/server/ /app/ASC.People/server/
COPY --from=ai --chown=onlyoffice:onlyoffice ${BUILD_PATH}/products/ASC.AI/server/ /app/ASC.AI/server/
ENTRYPOINT ["/bin/sh", "/usr/bin/docker-entrypoint.sh"]

## image for k8s wait-bin-share ##
FROM busybox:${BUSYBOX_VERSION} AS wait_bin_share
ARG SRC_PATH
RUN addgroup --system --gid 107 onlyoffice && \
    adduser -u 104 onlyoffice --home /var/www/onlyoffice --system -G onlyoffice && \
    mkdir /app
USER onlyoffice
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-wait-bin-share-entrypoint.sh /usr/bin/docker-entrypoint.sh
ENTRYPOINT ["/bin/sh", "/usr/bin/docker-entrypoint.sh"]

## Dotnet Services ##
# One ASC.Monolith process hosts every .NET service, as in the standalone image (see supervisor/stack/dotnet_services.conf), so the shared dotnetstore is not needed
FROM dotnetrun AS dotnet-services
USER root
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    retry apt-get update && \
    retry apt-get install -y --no-install-recommends supervisor && \
    mkdir -p /var/log/supervisor && chown -R onlyoffice:onlyoffice /var/log/supervisor && \
    rm -rf /var/lib/apt/lists/*

ENV LD_LIBRARY_PATH=/usr/local/lib:/usr/local/lib64

# The Monolith runs the Files worker, which converts video with the ffvideo build
COPY --from=ffvideo --chown=onlyoffice:onlyoffice /app/src/ /
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
  set -eux; \
  PKGS="libasound2t64 libv4l-0t64 libxml2 libgomp1"; \
  [ "$TARGETARCH" = "amd64" ] && PKGS="$PKGS libx11-xcb1 libxcb-dri3-0 libxcb-shape0 libxcb-xfixes0 libxfixes3 ocl-icd-libopencl1"; \
  retry apt-get update && retry apt-get install -y --no-install-recommends $PKGS && rm -rf /var/lib/apt/lists/* /tmp/*

USER onlyoffice

COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/supervisor/stack/dotnet_services.conf /etc/supervisor/conf.d/supervisord.conf
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/supervisor/stack/start-after-migration.py /usr/local/bin/start-after-migration.py
COPY --from=build-dotnet-standalone --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Monolith/service/ ${BUILD_PATH}/services/ASC.Monolith/service/
# docker-entrypoint.py writes the connection string into appsettings.runner.json at this path
COPY --from=build-dotnet-standalone --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Migration.Runner/service/ ${BUILD_PATH}/services/ASC.Migration.Runner/service/
COPY --from=build-plugins --chown=onlyoffice:onlyoffice ${SRC_PATH}/plugins/publish/ ${BUILD_PATH}/studio/plugins

CMD ["supervisord", "-n"]

## Node Services ##
FROM noderun AS node-services
USER root
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    retry apt-get update && \
    retry apt-get install -y --no-install-recommends supervisor && \
    mkdir -p /var/log/supervisor && chown -R onlyoffice:onlyoffice /var/log/supervisor && \
    rm -rf /var/lib/apt/lists/*
USER onlyoffice

COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/buildtools/install/docker/build/supervisor/stack/node_services.conf /etc/supervisor/conf.d/supervisord.conf
COPY --from=build-node-shared --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/editor/ ${BUILD_PATH}/products/ASC.Editors/editor/
COPY --from=build-node-shared --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/login/ ${BUILD_PATH}/products/ASC.Login/login/
COPY --from=build-node-shared --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/management/ ${BUILD_PATH}/products/ASC.Management/management/
COPY --from=build-node-shared --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/sdk/ ${BUILD_PATH}/products/ASC.Sdk/sdk/
COPY --from=build-node-shared --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/node_modules/ ${BUILD_PATH}/node_modules/
COPY --from=build-node-services --chown=onlyoffice:onlyoffice ${SRC_PATH}/server/common/ASC.AI.Chat ${BUILD_PATH}/services/ASC.AI.Chat/
COPY --from=build-node-services --chown=onlyoffice:onlyoffice ${SRC_PATH}/server/common/ASC.SsoAuth ${BUILD_PATH}/services/ASC.SsoAuth/

CMD ["supervisord", "-n"]

FROM node:${NODE_PATCH_VERSION}-bookworm-slim AS node-bin
# The symbol table is for debuggers only; the dynamic symbols native addons link against stay
RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    set -eux; \
    retry apt-get update; \
    retry apt-get install -y --no-install-recommends binutils; \
    strip --strip-unneeded /usr/local/bin/node; \
    # Node runs under QEMU here for arm64 and now and then dies there with SIGILL
    retry node --version

FROM ${MCP_IMAGE} AS mcp

FROM ${CHAT_IMAGE} AS chat

FROM ${MEET_IMAGE} AS meet

# The settings of the meetings and the chat with the addresses and paths of the standalone image
FROM src AS meet-chat-settings
ARG SRC_PATH
COPY --from=meet /usr/share/jitsi-meet/config.js /defaults/interface_config.js /defaults/meet-portal-path.conf /meet/
RUN bash ${SRC_PATH}/buildtools/install/docker/build/meet-chat-layout.sh ${SRC_PATH}/buildtools /meet ${SRC_PATH}/publish/services /out

## Image standalone ##
FROM dotnetrun AS standalone
USER root

ARG DEBIAN_FRONTEND=noninteractive

# One openresty worker is the proxy, the router and the site of the meetings: a participant of a meeting holds eight connections in it
ENV DNS_NAMESERVER=127.0.0.11 \
    COUNT_WORKER_CONNECTIONS=8192 \
    MAP_HASH_BUCKET_SIZE= ENV_EXTENSION=

RUN --mount=type=bind,from=retry-helper,source=/retry,target=/usr/local/bin/retry \
    set -eux; \
    # Separate commands, not "update && install": set -e ignores a failure before && and the step used to stop later at "gpg: not found"
    retry apt-get update; \
    retry apt-get install -y --no-install-recommends \
        mysql-client ca-certificates wget gnupg \
        gettext-base supervisor libcap2-bin certbot libatomic1; \
    retry curl -fsSL https://raw.githubusercontent.com/trentm/json/a8baa02b5d6fc5f0c16521372ee89674a4706d82/lib/json.js -o /usr/local/bin/json && echo "811b93d71309041da77761ffdbb7a20d4a56e6a842823d0727262252f14461fb  /usr/local/bin/json" | sha256sum -c - && chmod +x /usr/local/bin/json || exit 1; \
    retry wget -qO /tmp/openresty-pubkey.gpg https://openresty.org/package/pubkey.gpg; \
    gpg --dearmor -o /usr/share/keyrings/openresty.gpg /tmp/openresty-pubkey.gpg; \
    [ "$(gpg --show-keys --with-colons /usr/share/keyrings/openresty.gpg | awk -F: '/^fpr:/ {print $10; exit}')" = "E52218E7087897DC6DEA6D6D97DB7443D5EDEB74" ] || exit 1; \
    echo "deb [arch=$TARGETARCH signed-by=/usr/share/keyrings/openresty.gpg] https://openresty.org/package/$([ "$TARGETARCH" = arm64 ] && echo arm64/)ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") main" > /etc/apt/sources.list.d/openresty.list; \
    retry apt-get update; \
    retry apt-get install -y --no-install-recommends openresty; \
    # gnupg and wget were needed for the OpenResty key only; of the MySQL client tools the entrypoint runs just mysql
    apt-get purge -y --auto-remove gnupg wget; \
    find /usr/bin -maxdepth 1 \( -name 'mysql?*' -o -name 'myisam*' \) -delete; \
    mysql --version; \
    # let the unprivileged onlyoffice user bind :80, then prepare nginx dirs
    setcap 'cap_net_bind_service=+ep' /usr/local/openresty/nginx/sbin/nginx; \
    mkdir -p /var/log/nginx /var/log/openresty /var/log/supervisor /etc/nginx/conf.d /etc/nginx/includes /etc/nginx/templates /etc/letsencrypt /letsencrypt; \
    # The entrypoint runs as root and generates dhparam.pem itself, so /etc/ssl/certs and the openresty binaries stay root-owned; onlyoffice only writes the nginx logs under /usr/local/openresty
    # certbot writes /etc/letsencrypt and the /letsencrypt webroot as root, openresty only reads them
    chown -R onlyoffice:onlyoffice /var/log/nginx /var/log/openresty /usr/local/openresty/nginx/logs; \
    # supervisord runs as root and writes its logs, pid and socket under /var/log and /run, so onlyoffice must not be able to plant a symlink there
    chown root:root /var/log /run; \
    # onlyoffice-document-server shares app_data/log_data with this container (docker-compose.yml) and owns its own Data dir as "ds", gid 102 in its own image - confirmed live. It only chowns that directory's own inode (not recursively), never its mode, so membership here plus the entrypoint's one-time chmod g+w survives any number of its restarts, no ongoing fixup needed. Keep gid 102 in sync if onlyoffice/documentserver's own "ds" group ever changes.
    groupadd -g 102 dsdata && usermod -aG 102 onlyoffice; \
    # The account of the meetings and the chat has the id of the one in the chat's own image, so the attached files stay readable after a switch of the deployment mode
    groupadd -g 65532 nonroot && useradd -u 65532 -g nonroot -M -d /nonexistent -s /usr/sbin/nologin nonroot; \
    install -d -o nonroot -g nonroot /keys /var/lib/onlyoffice-chat/files /var/lib/onlyoffice-meet/certs; \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /tmp/*

# Services config + entrypoint + supervisor config
# The entrypoint and every script it runs stay root-owned: they run as root, so the onlyoffice account must not be able to change them
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/entrypoints/docker-standalone-entrypoint.sh /docker-entrypoint.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/entrypoints/entrypoint-functions.sh /usr/bin/entrypoint-functions.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/entrypoints/standalone-meet-chat.sh ${SRC_PATH}/buildtools/install/docker/build/entrypoints/run-with-settings.sh ${SRC_PATH}/buildtools/install/docker/build/entrypoints/migrate-and-run.sh /usr/bin/
# COPY --chown=onlyoffice:onlyoffice entrypoints/docker-standalone-entrypoint.sh /docker-entrypoint.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/supervisor/standalone.conf /etc/supervisor/conf.d/supervisord.conf
# COPY --chown=onlyoffice:onlyoffice supervisor/standalone.conf /etc/supervisor/conf.d/supervisord.conf

# nginx config, static files, router scripts (root-owned: the entrypoint renders them as root, openresty only reads them)
COPY --from=src --exclude=onlyoffice-login.conf --exclude=onlyoffice-management.conf /etc/nginx/conf.d /etc/nginx/conf.d
COPY --from=src /etc/nginx/includes /etc/nginx/includes
COPY --from=src ${SRC_PATH}/buildtools/config/nginx/html /etc/nginx/html
COPY --from=src --chown=onlyoffice:onlyoffice ${SRC_PATH}/campaigns/src/campaigns ${BUILD_PATH}/public/campaigns
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/router/docker-entrypoint.d /docker-entrypoint.d
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/router/docker-entrypoint.sh /nginx/docker-entrypoint.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/nginx.conf.template /etc/nginx/nginx.conf.template
COPY --from=src ${SRC_PATH}/buildtools/install/docker/build/entrypoints/prepare-nginx-router.sh /docker-entrypoint.d/prepare-nginx-router.sh
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/router/templates/standalone-upstream.conf.template /etc/nginx/templates/upstream.conf.template
# Same front-proxy configs the microservices proxy container and the DEB/RPM packages use; the RUN below adapts them the way packages-build.sh does.
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/proxy/onlyoffice-proxy.conf /app/onlyoffice/template/nginx/onlyoffice-proxy.conf
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/proxy/onlyoffice-proxy-ssl.conf /app/onlyoffice/template/nginx/onlyoffice-proxy-ssl.conf
COPY --from=src ${SRC_PATH}/buildtools/install/docker/config/nginx/proxy/letsencrypt.conf /etc/nginx/includes/letsencrypt.conf

# nodejs static and dynamic files
COPY --from=node-bin /usr/local/bin/node /usr/local/bin/node
COPY --from=build-node-standalone --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/web/ ${BUILD_PATH}/
COPY --from=build-node-standalone --chown=onlyoffice:onlyoffice ${SRC_PATH}/publish/static ${BUILD_PATH}/build
COPY --from=build-node-services --chown=onlyoffice:onlyoffice ${SRC_PATH}/server/common/ASC.SsoAuth ${SRC_PATH}/publish/services/ASC.SsoAuth
COPY --from=build-node-services --chown=onlyoffice:onlyoffice ${SRC_PATH}/server/common/ASC.AI.Chat ${SRC_PATH}/publish/services/ASC.AI.Chat
# Release plugins stay outside the app_data volume; the entrypoint syncs them into it
COPY --from=build-plugins --chown=onlyoffice:onlyoffice ${SRC_PATH}/plugins/publish/ ${BUILD_PATH}/studio/plugins

# .NET Monolith and Migration Runner (root-owned: the services only read them; the RUN below leaves just temp/ writable)
COPY --from=build-dotnet-standalone ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Monolith/service ${SRC_PATH}/publish/services/backend/
COPY --from=build-dotnet-standalone ${SRC_PATH}/publish-${TARGETARCH}/services/ASC.Migration.Runner/service ${SRC_PATH}/publish/services/backend/

# mcp
COPY --from=mcp --chown=onlyoffice:onlyoffice  /srv/onlyoffice-docspace-mcp/bin ${SRC_PATH}/publish/services/onlyoffice-apps-mcp/bin
COPY --from=mcp --chown=onlyoffice:onlyoffice  /srv/onlyoffice-docspace-mcp/LICENSE ${SRC_PATH}/publish/services/onlyoffice-apps-mcp/LICENSE

# Meetings and the team chat (root-owned: they only read their files); the entrypoint turns them on with MEET_ENABLED and CHAT_ENABLED
COPY --from=chat /usr/local/bin/onlyoffice-chat-server ${SRC_PATH}/publish/services/Chat/bin/
COPY --from=chat /usr/share/onlyoffice-chat/web ${SRC_PATH}/publish/services/Chat/web
COPY --from=meet /usr/local/bin/meet-gate /usr/local/bin/meet-signal /usr/local/bin/meet-focus /usr/local/bin/meet-bridge ${SRC_PATH}/publish/services/Meet/bin/
COPY --from=meet --exclude=**/*.map /usr/share/jitsi-meet ${SRC_PATH}/publish/services/Meet/web
COPY --from=meet-chat-settings /out /

RUN set -eux; \
    # Built on another Debian: a program that needs a newer glibc than this image has must fail the build, not the portal
    if ldd "${SRC_PATH}"/publish/services/Chat/bin/* "${SRC_PATH}"/publish/services/Meet/bin/* 2>&1 | grep "not found"; then exit 1; fi; \
    # The Monolith creates temp/ under its content root and the Node.js services write their logs to Logs/ (logPath ../../Logs/); the parents stay root-owned so onlyoffice cannot swap the directories root runs from or renders
    install -d -o onlyoffice -g onlyoffice "${SRC_PATH}/publish/services/backend/temp" "${SRC_PATH}/Logs"; \
    chown root:root /app /app/onlyoffice "${SRC_PATH}" "${SRC_PATH}/publish" "${SRC_PATH}/publish/services" "${SRC_PATH}/publish/services/backend" /app/onlyoffice/template /app/onlyoffice/template/nginx; \
    # The entrypoint edits the configuration as onlyoffice, and json -I and sed -i write a temporary file next to it
    chown onlyoffice:onlyoffice /app/onlyoffice/config; \
    # They hold the secrets of the portal: the meetings and the chat run under another account
    chgrp onlyoffice "${SRC_PATH}/publish/services/backend/appsettings.runner.json"; \
    chmod o-rwx /app/onlyoffice/config "${SRC_PATH}/publish/services/backend/appsettings.runner.json"; \
    sed -i -e 's#$public_root#/var/www/public/#' -e "/map \$scheme \$document_server {/,/}/ s|default \"http://[^\"]*\";|default \$document_server_vs_path;|" /etc/nginx/conf.d/onlyoffice.conf; \
    # route every .NET backend upstream to the single monolith port
    sed -i -E "s#default \"(http://127.0.0.1):(5000|5003|5004|5007|5010|5012|5157|8080|9090)\";#default \"\1:5051\";#g" "/etc/nginx/conf.d/onlyoffice.conf" && \
    # The router runs in this same openresty, as in the DEB/RPM packages, and the main config sits under /usr/local/openresty, so relative includes would miss /etc/nginx.
    sed -i -e 's/\$router_host/127.0.0.1/g' -e 's#include includes/#include /etc/nginx/includes/#' /app/onlyoffice/template/nginx/onlyoffice-proxy.conf /app/onlyoffice/template/nginx/onlyoffice-proxy-ssl.conf && \
    # Paths are fixed in the shared config (proxy-ssl.yml bind-mounts a host cert there); the entrypoint envsubst's them per SSL_CERT_PATH/SSL_KEY_PATH instead, since standalone takes its certificate from a mounted directory, not a fixed host path.
    sed -i -e 's#ssl_certificate /usr/local/share/ca-certificates/tls.crt;#ssl_certificate ${SSL_CERTIFICATE};#' -e 's#ssl_certificate_key /etc/ssl/private/tls.key;#ssl_certificate_key ${SSL_CERTIFICATE_KEY};#' /app/onlyoffice/template/nginx/onlyoffice-proxy-ssl.conf && \
    { /usr/local/openresty/bin/openresty -V 2>&1 | grep -q http_v3_module || sed -i -e '/quic/d' -e "/alt-svc/d" /app/onlyoffice/template/nginx/onlyoffice-proxy-ssl.conf; } && \
    sed -i '/client_body_temp_path/ i \ \ \ \ $MAP_HASH_BUCKET_SIZE' /etc/nginx/nginx.conf.template && \
    sed -i -e '/^worker_processes/ a worker_rlimit_nofile 16384;' -e 's/\(worker_connections\).*;/\1 $COUNT_WORKER_CONNECTIONS;/' /etc/nginx/nginx.conf.template && \
    sed -i -e '/^user/s/^/#/' -e 's#/etc/nginx/mime.types#mime.types#' /etc/nginx/nginx.conf.template && \
    echo '{ "Redis": {} }' > /app/onlyoffice/config/redis.json && \
    echo '{ "RabbitMQ": {} }' > /app/onlyoffice/config/rabbitmq.json
    # Note: redis.json / rabbitmq.json are baked as empty objects in the image
    # (no Redis/RabbitMQ container in the standalone stack), so they are left as-is.

EXPOSE 80

# Every program has to run, except the optional ones: the portal is healthy without the meetings and the chat
HEALTHCHECK --interval=30s --timeout=10s --start-period=300s --retries=5 \
    CMD supervisorctl status 2>&1 | grep -vE '^(chat|meet-[a-z]+) ' | grep -qv ' RUNNING ' && exit 1 || exit 0

ENTRYPOINT [ "/docker-entrypoint.sh" ]
