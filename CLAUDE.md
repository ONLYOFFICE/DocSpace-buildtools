## Project Overview

ONLYOFFICE Apps Build Tools — build scripts, Docker configurations, installation packages, CI/CD pipelines, and application configuration for [DocSpace-server](../DocSpace-server) and [DocSpace-client](../DocSpace-client).

## Tech Stack

.NET (C#), Node.js, Python 3, Bash/PowerShell, Docker/BuildX, Nginx, Supervisor, MySQL, Redis, RabbitMQ, OpenSearch

## Common Commands

```bash
# Build
./build/build.sh                    # Full backend + frontend build (Linux)
./build/build.backend.sh            # Backend only
./build/build.backend.docker.py     # Backend via Docker
./build/build.static.sh             # Static assets

# Database migrations
./migrations/runMigrations.sh       # Linux
migrations/runMigrations.bat        # Windows
migrations/runMigrations.standalone.bat  # Windows (standalone mode)

# Service lifecycle (dev)
./start/start.sh                    # Start all services
./start/stop.sh                     # Stop all services
./start/restart.sh                  # Restart all services

# Docker Compose (from install/docker/)
# Set MYSQL_ROOT_PASSWORD, MYSQL_PASSWORD, RABBIT_PASSWORD, APP_CORE_MACHINEKEY, IDENTITY_ENCRYPTION_SECRET, and DOCUMENT_SERVER_JWT_SECRET in .env first.
docker compose -f apps.yml -f db.yml -f redis.yml -f rabbitmq.yml up -d
docker compose -f apps-stack.yml up -d  # Full stack shortcut

# OneClickInstall
bash install/OneClickInstall/apps-install.sh          # Universal installer
bash install/OneClickInstall/install-Docker.sh        # Docker only
bash install/OneClickInstall/install-Debian.sh        # Debian/Ubuntu
bash install/OneClickInstall/install-RedHat.sh        # RHEL/CentOS

# Translation tests
./tests/run.translations.tests.py
./tests/run.backend.translations.tests.sh
```

## Project Structure

```
config/                     — Application configuration (~30 JSON + nginx)
  appsettings*.json         — App configs (base, developer, enterprise, test, services)
  autofac*.json             — DI container (base, consumers, products)
  storage.json              — Storage backend
  externalresources*.json   — CDN/external URLs (base, developer, enterprise)
  redis.json / rabbitmq.json / elastic.json / notify.json
  nlog.config               — Structured logging (NLog)
  dnsmasq.conf              — DNS for local dev
  nginx/                    — Nginx configs + includes/ + sites-enabled/
  document-formats/         — Document format definitions (git submodule)

install/
  docker/                   — Production Compose files (shipped in OCI tarballs)
    build/                  — Build + local-dev assets (NOT shipped to end users):
      Dockerfile            — Main multi-stage ONLYOFFICE Apps image
      Dockerfile.runtime    — Runtime dependencies
      Dockerfile.ffvideo    — FFmpeg video processing
      build.hcl             — BuildX multi-arch config
      build.yml
      meet-chat-layout.sh   — Lays out the settings of meetings and chat for the standalone image (from install/common/meet-chat/)
      .dockerignore
      entrypoints/          — Scripts COPY'd into images at build time:
        docker-entrypoint.py
        docker-identity-entrypoint.sh
        docker-migration-entrypoint.sh
        docker-healthchecks-entrypoint.sh
        docker-standalone-entrypoint.sh
        standalone-meet-chat.sh — meetings and chat inside the standalone image: settings and keys, sourced by the entrypoint above;
                                supervisor starts their programs through migrate-and-run.sh / run-with-settings.sh
        docker-bin-share-entrypoint.sh / docker-wait-bin-share-entrypoint.sh
        prepare-nginx-router.sh
      dev/                  — Local-dev-only Compose overlays (build/build.backend.docker.py):
        db.dev.yml            — MySQL dev overrides (exposed ports)
        apps.profiles.yml     — Profile-based configs (local dev)
        apps.overcome.yml     — Local dev overrides
        dnsmasq.yml           — DNS for local dev
        identity.dev.yml      — ASC.Identity from the local build (-i)
      supervisor/           — Supervisor configs baked into images:
        stack/                — apps-stack.yml services (dotnet/node; dotnet runs the one ASC.Monolith process, port SERVICE_MONOLITH_PORT); start-after-migration.py starts
                                ASC.Migration.Runner once MySQL is reachable, then the other services
        standalone.conf       — standalone image; standalone-meet.conf / standalone-chat.conf are added when MEET_ENABLED / CHAT_ENABLED is true
    config/                 — Mounted by the Compose files: apps-ssl-setup, mysql.cnf, fluent-bit.conf, nginx/ (proxy, router)
    standalone/             — Single-container (standalone) stack (own docker-compose.yml + config/apps-ssl-setup)
    apps.yml                — All ONLYOFFICE Apps services
    apps-stack.yml          — Full stack (app + all dependencies)
    db.yml                  — MySQL
    redis.yml               — Redis
    rabbitmq.yml            — RabbitMQ
    opensearch.yml          — OpenSearch
    identity.yml            — OAuth2 identity service
    ds.yml                  — ONLYOFFICE Document Server
    postgres.yml            — Postgres with the databases of the optional meetings (gate) and team chat (chat)
    meet.yml · chat.yml     — Optional meetings (/meet/) and team chat (/chat/) of the portals (--installmeet,
                              --installchat); their router routes (config/meet/router/, config/chat/router/) are
                              copied into config/nginx/services/, which apps.yml and apps-stack.yml mount into the
                              router at /etc/nginx/includes/services/. Their settings that do not depend on the containers are in
                              config/meet/meet.env and config/chat/chat.env, the packages and the standalone image use the same files
    meet-recorder.yml       — Optional recording of the meetings on the server into their rooms (--meetrecording)
    meet-transcriber.yml    — Transcripts of videos on a machine of its own (--meettranscripts remote); by
                              default the meeting server's container makes them
    meet-tracks.yml         — With both: each participant's own sound of a recording, for names in its transcript
    migration-runner.yml    — DB migration runner container
    fluent.yml              — Fluent Bit log collector
    healthchecks.yml        — Health check UI
    notify.yml              — Notification service
    dashboards.yml          — Monitoring dashboards
    proxy.yml / proxy-ssl.yml — Standalone Nginx reverse proxy (HTTP / Let's Encrypt SSL)
  OneClickInstall/          — Installer scripts (Debian, RedHat, Docker, universal); install-Docker.sh loads its parts
                              with load_part: common/lib.sh, docker.sh and swap.sh, install-Docker-args.sh and install-Docker-docs.sh (adopting an
                              existing Docs container, rollback, HTTPS handoff). The last two are also downloaded by a saved install-Docker.sh of 4.0,
                              so only an adoption, which 4.0 cannot do, calls functions of common/
    common/                 — Shared helpers: logging.sh (loaded by apps-install.sh; OneClick*.log with masked secrets,
                              kept only on failure), lib.sh, deb.sh, rpm.sh, docs-db.sh (Docs database, values saved in local.json),
                              docker.sh (host checks, Docker Desktop, registry login),
                              deb-repos.sh (MySQL, Node.js, Redis), swap.sh: the same in OneClickInstall-Docs and OneClickInstall-Workspace
                              (the last two only in the latter), change all the copies; check-ports.sh, mysql.sh (login of the product),
                              rabbitmq.sh (loopback only) and preserve-docs.sh are only here. The DEB and RPM entry scripts load a part inside
                              the function load_part, so a variable for other parts must not use declare, which keeps it there
  common/                   — Shared packaging: build-services.py/sh, build-linux-package.sh, changelog.sh,
                              packages-build.sh, plugins-build.sh, offline-self-extracting.sh, systemd/, meet-chat-{sources,build}.sh (the meet/chat
                              packages), product-configuration, product-ssl-setup (installed as apps-configuration / apps-ssl-setup),
                              meet-chat/ (addresses and paths of the meetings and the chat for the packages and the standalone image; settings.sh
                              adds the settings they share with the containers)
  win/                      — Windows installer, installation in win/README.md: build/ (PowerShell:
                              build.ps1 runs the stages and holds the small ones, download.ps1, package.ps1, versions.ps1 the component versions;
                              lib/ helpers incl. configure-files.ps1 and build-openresty.ps1, which builds OpenResty from source
                              with MSYS2 into out/downloads once per version), installer/ (Apps, Apps.Prerequisites,
                              OpenResty, OpenSearch, OpenSearchStack .aip, utils.ps1 MSI custom actions, Resources/),
                              runtime/ (nginx.conf, sbin/apps-ssl-setup.ps1, winsw/ WinSW 3 binary + configs), out/ (ignored
                              build output; the .aip paths point at ..\out\)
  deb/                      — Debian package metadata
  rpm/                      — RPM spec files
  install.sh/.bat, uninstall.sh/.bat — Register the dev services from run/ (macOS launchd / Windows sc + WinSW)

run/                        — Per-service dev launchers (~25 services, .bat + WinSW .xml; macos/ launchd .plist)
                              WebApi, Files, People, Notify, Backup, AI, Identity, etc.
scripts/                    — Service startup: aichat, identity, ssoauth, webdav (.sh + .bat)
start/                      — Dev lifecycle: start/stop/restart (.sh + .bat + .py)
build/                      — Build and deploy scripts: build*.sh/.bat, build.backend.docker.py, buildAndDeploy, publish
migrations/                 — runMigrations*.sh/.bat, createMigrations.bat
tests/                      — arm/ (ARM64 package install), lint/ (files shared with the other OneClickInstalls), smoke/, vagrant/ + run.*tests*.{sh,bat,py}, run.e2e.*.bat
tools/                      — runasadmin.bat, debuginfo.py, requirements.txt, run.dnsmasq.py, clear.backend.docker.py, campaigns.downloader.py, check.sh
.github/workflows/          — GitHub Actions workflows (see CI/CD section)
```

## Docker Compose Architecture

Compose is **modular** — compose files are combined with `-f`. The `install/docker/.env` has ~200 variables covering all services.
For direct Compose runs, fill `MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `RABBIT_PASSWORD`, `APP_CORE_MACHINEKEY`, `IDENTITY_ENCRYPTION_SECRET`, and `DOCUMENT_SERVER_JWT_SECRET` in `.env` before starting bundled dependencies. `install-Docker.sh` generates these automatically.

Key compose combinations:
```bash
# Minimal (app only, external deps assumed)
docker compose -f apps.yml up -d

# Full local stack
docker compose -f apps-stack.yml up -d

# With local dev overrides
docker compose --env-file .env -f apps.yml -f build/dev/apps.overcome.yml up -d
```

## CI/CD Workflows

**Build & Release** (`.github/workflows/`):

| Workflow | Purpose |
|----------|---------|
| `main-build.yml` | Multi-arch Docker build (dotnet + node + standalone); the `prepare` job computes the tag of every branch once and pins the commits of all source repositories (`.github/scripts/secure-rebuild.sh`), they become build args and `com.onlyoffice.docspace.*` image labels; the build itself is `.github/scripts/docker-build.sh` (shared with `secure-rebuild.yml`, so change the build there); cron builds (or the `trivy` input) call `trivy-scan.yml` per branch |
| `build_packages.yml` | DEB/RPM packages |
| `config-build.yml` | Config-triggered builds |
| `cron-build.yml` | Nightly scheduled builds |
| `release-docker.yaml` | Production release; records the released services (bake targets), their source commits (read from the image labels) and the services it moved latest for in `.github/secure-rebuild.json` through a pull request to master in Gitea (git.onlyoffice.com; GitHub is its mirror; secret `GITEA_TOKEN`), one record per release tag (latest checked per image; only releases to `onlyoffice` are recorded; another services_filter run of a release adds to its open pull request); released services leave the older records of their line only |
| `secure-rebuild.yml` | Weekly (and manual, `dry_run`) rebuild of every recorded release from the same commits on fresh base images (`SECURITY_UPGRADE`), with the `docker-build.sh` of the released buildtools commit; each line is tested as a whole (standalone, microservices, stack; `release_line` rebuilds the older lines too, for the services the line takes from them, but tests and retags only that line), then every service gets its release tags (N.N.N.N, N.N.N, latest) back on the rebuilt image, each tag only while its image is built from the recorded commits (a newer release whose record is not merged yet keeps it) |
| `offline-release.yml` | Offline package build |
| `oci-release.yml` | Container registry release |
| `readme-update.yml` | Update OS support list in README |

**Testing & Quality:**

| Workflow | Purpose |
|----------|---------|
| `.gitea/workflows/lint.yml` | Pull request checks, run in Gitea (the workflows of `.github/workflows` run only on the GitHub mirror, Gitea ignores that directory while `.gitea/workflows` exists): syntax and ShellCheck of `install/OneClickInstall`, `install/docker`, `tests` and `.github/scripts` (a warning fails it, common rules in `.shellcheckrc`); `tests/lint/shared-files.sh` compares the files that must stay identical in OneClickInstall-Docs and OneClickInstall-Workspace, its `Shared files` job is red when a file that the pull request changes is not the same in the other repositories on GitHub, in the branch of the same name or in `develop` (other differences are only warnings, unless the pull request changes the script itself): give the branches of one change the same name everywhere, push them all before you open the pull requests, and do not make it a required check |
| `ci-oci-docker-install.yml` | OneClickInstall Docker tests: install in stack/microservices/standalone modes, smoke tests, container restart, update from the released version, switch microservices → stack → microservices (`Switch-OCI-Docker`: data kept, `docker-utils.sh verify-switch` checks leftover containers and event bus queues that collect events with no consumer); on macOS the `macOS-script-check` job runs `.github/scripts/macos-check/check.sh` against a fake docker (no VM, no containers) |
| `ci-oci-install.yml` | Linux package install tests |
| `ci-oci-update.yml` | Update mechanism tests |
| `ci-windows-install.yml` | Windows EXE tests of a ready Jenkins `appserver.exe` build (no build in CI) on `windows-2022`: clean install of Prerequisites + edition, checklist (incl. the installer hardening: LocalService services, APPDIR and settings-key ACLs, own DB/broker users on a fresh install, no secrets on sampled command lines) and state scripts in `.github/scripts/windows/`, smoke test (`smoke.ps1` turns known failures into warnings), update from the released Community; secrets `JENKINS_AUTH`, `JENKINS_HOST` (host name only, kept out of the logs), `LICENSE_ENTERPRISE`, `LICENSE_DEVELOPER` (wizard licenses of the editions) |
| `rebuild-boxes.yml` | Rebuild Vagrant boxes for install tests |
| `trivy-scan.yml` | Trivy scan of the `dotnet`/`node`/standalone images of a tag (HIGH/CRITICAL with a fix, secrets): the repository is public, so the log and the job summary get counts only and the findings go only to code scanning (SARIF under the source branch, write access); never fails the build; Trivy pinned in `TRIVY_VERSION`, accepted findings in `.github/trivyignore.yaml`; the daily ga-common Telegram digest (`workflows-notify.yaml`) reads the counts from the `Trivy <tag> (<branch>)` annotation of the `Scan` job, so keep that title, the message format and the job name in sync |

## Smoke Tests

`tests/smoke/smoke_test.py` runs against a live portal (`SERVER_URL`); `.github/scripts/docker-utils.sh smoke-test [PYTEST_ARGS]` wraps it for CI.
Tests run in file order and share state. Markers select phases: `bootstrap` (settings, wizard, auth), `seed` (creates data, writes `SMOKE_STATE_FILE`), `verify` (checks the data after a restart or update).
Examples: `-m "bootstrap or seed"` before an update, `-m "bootstrap or verify"` after it. `DEPLOYMENT_MODE` (set by docker-utils.sh) gates mode-specific tests.
`test_create_document` repeats the first document creation once, with a `::warning::`, when it times out (HTTP 504 or no answer): services may still warm up on a slow machine right after an install.
`SMOKE_SUMMARY_FILE` receives a result line written by `tests/smoke/conftest.py`. The job summary is published only when the job failed or a section is open (failed tests, audit findings, unhealthy containers).
`test_dashboards` runs wherever `DASHBOARDS_USERNAME`/`DASHBOARDS_PASSWORD` are set (`docker-utils.sh` in stack/microservices, `tests/vagrant/smoke-test.sh` and the ARM job via `post-install.sh dashboards-credentials`, `smoke.ps1` from the registry): it checks the basic auth, the `onlyoffice-fluent-bit` index with a date `@timestamp`, logs of the last 15 minutes and a temporary index pattern.
`docker-utils.sh smoke-test` first waits for the Document Server font generation (it restarts docservice and drops editor sessions) and prints the Document Server container logs when the tests fail; editor tests also wait for Document Server themselves.

## Key Patterns

- Docker Compose is modular: each infra component has its own `.yml`, combined with `-f`
- All config via `.env` in `install/docker/` (~200 vars) and JSON in `config/`
- Three editions: Community, Enterprise, Developer (toggled via env vars and appsettings overrides)
- `run/` contains per-service launchers; `start/` orchestrates all services together
- Windows services: dev via `run/` (WinSW `.xml` + `sc` for `.bat`); `Apps.aip` installs all Apps services as `NT AUTHORITY\LocalService` (those with a config in `install/win/runtime/winsw/*.xml` are wrapped by WinSW, `Normal` priority); OpenResty and OpenSearch come from their own `.aip`. Linux uses Supervisor (Docker) or systemd (packages)
- Secrets stay off command lines, xtrace and logs: installers pass them through the environment, stdin or files; package configs are `root:onlyoffice` (640/750, `.private` 700); the Windows settings key and install directory are locked to SYSTEM/Administrators
- Installers use dedicated DB/broker accounts on a fresh install (MySQL `<db>_user`, a generated RabbitMQ password instead of `guest`); upgrades keep the working credentials

## Review Focus

**Security**: Hardcoded credentials, injection vulnerabilities, insecure defaults in `.env` and configs, secrets on command lines or in logs
**Docker**: Entrypoint scripts, multi-stage builds, image size, privilege escalation
**Shell/Python**: `set -e`, quoting, error handling in install scripts
**Config**: Sensitive data, default passwords, exposed ports in JSON configs
**CI/CD**: Secret handling, pinned versions, permissions in workflows
**Nginx**: Routing rules in `config/nginx/onlyoffice.conf`, proxy configs

## Git Workflow

- **Main branch**: `master`
- **Integration branch**: `develop`
- **Branch naming**: `feature/*`, `bugfix/*`, `hotfix/*`, `release/*`
