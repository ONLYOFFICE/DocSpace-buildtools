# ONLYOFFICE Apps Build Tools

[![Release Notes](https://img.shields.io/github/release/ONLYOFFICE/DocSpace?style=flat-square)](https://github.com/ONLYOFFICE/DocSpace/releases)
[![License](https://img.shields.io/badge/license-AGPLv3-orange)](https://docspace.onlyoffice.com/s/wjQ94v2GWfm65wH)
[![GitHub stars](https://img.shields.io/github/stars/ONLYOFFICE/DocSpace?style=flat-square)](https://star-history.com/#ONLYOFFICE/DocSpace)
[![Open Issues](https://img.shields.io/github/issues-raw/ONLYOFFICE/DocSpace?style=flat-square)](https://github.com/ONLYOFFICE/DocSpace/issues)

This repository contains the **build, deployment, and infrastructure** tooling for [ONLYOFFICE Apps](https://github.com/ONLYOFFICE/DocSpace) — build scripts, Docker configurations, installation packages, CI/CD pipelines, and application configuration.

> For the full product overview, see the [main repository README](https://github.com/ONLYOFFICE/DocSpace#readme).
> For backend development, see the [server README](https://github.com/ONLYOFFICE/DocSpace-server#readme).
> For frontend development, see the [client README](https://github.com/ONLYOFFICE/DocSpace-client#readme).

## Table of Contents

- [Project Structure](#project-structure)
- [Installation](#installation)
  - [Universal Installer](#universal-installer)
  - [Docker](#docker-install)
  - [Linux Packages](#linux-packages)
  - [Windows Installer](#windows-installer)
- [Docker](#docker)
- [Configuration](#configuration)
  - [Application Settings](#application-settings)
  - [Nginx](#nginx)
- [Database Migrations](#database-migrations)
- [CI/CD](#cicd)
  - [GitHub Actions](#github-actions)
- [Licensing](#licensing)

## Project Structure

```
buildtools/
├── config/                     # Application configuration
│   ├── appsettings*.json      # App configs (various profiles)
│   ├── autofac*.json          # Dependency injection configs
│   ├── storage.json           # Storage backend config
│   ├── externalresources.json # CDN and external URLs
│   ├── nginx/                 # Web server configuration
│   │   ├── onlyoffice.conf
│   │   ├── includes/
│   │   └── templates/
│   ├── mysql.cnf               # Database configuration
│   ├── document-formats/      # Document format definitions (submodule)
│   └── *.json                 # Service-specific configs (redis, rabbitmq, etc.)
├── install/                    # Installation infrastructure
│   ├── OneClickInstall/       # Docker and package installers
│   ├── docker/                # Dockerfiles, Compose files, entrypoints
│   ├── common/                # Shared build and packaging scripts
│   ├── win/                   # Windows Advanced Installer projects
│   ├── deb/                   # Debian package metadata
│   └── rpm/                   # RPM package metadata
├── run/                        # Per-service executables (28 services, .bat)
├── scripts/                    # Service startup scripts (identity, sso, webdav)
├── start/                      # Service lifecycle (start.sh, stop.sh, restart.sh)
├── build/                      # Build and deploy scripts (build*.sh/.bat, build.backend.docker.py, publish)
├── migrations/                 # Database migration runners (runMigrations*, createMigrations)
├── tests/                      # Test utilities (lint, smoke, vagrant) and test runners (run.*tests*)
├── tools/                      # Utility scripts (runasadmin.bat, debuginfo.py, run.dnsmasq.py, requirements.txt)
└── .github/workflows/          # GitHub Actions (15 workflows)
```

## Installation

### OneClickInstall

The primary deployment method. Located in `install/OneClickInstall/`.

<a id="universal-installer"></a>
**Universal installer:**
```bash
# Quick install
bash install/OneClickInstall/apps-install.sh
```

<a id="docker-install"></a>
**Docker:**
```bash
bash install/OneClickInstall/install-Docker.sh
```

<a id="linux-packages"></a>
**Linux Packages:**
```bash
# Debian/Ubuntu
bash install/OneClickInstall/install-Debian.sh

# RHEL/CentOS/Fedora
bash install/OneClickInstall/install-RedHat.sh
```

Package metadata is maintained in `install/deb/` and `install/rpm/`.

All installers support extensive flags for customization (see [OneClickInstall README](install/OneClickInstall/README.md)).

### Windows Installer

Windows installation uses Advanced Installer projects (`.aip` files) located in `install/win/installer/`, with WinSW for service management. Installation and configuration are described in [install/win/README.md](install/win/README.md).

See the [Windows installation guide](https://guides.onlyoffice.com/installation/docspace-community-install-windows.aspx) for detailed instructions.

## Docker

ONLYOFFICE Apps runs from Docker images built out of `install/docker/`. The Compose stack is **modular** — each component (`apps.yml`, `db.yml`, `redis.yml`, `rabbitmq.yml`, `opensearch.yml`, `ds.yml`, …) is a separate file combined with `-f`, while `apps-stack.yml` bundles the application services into a single container. Images are built with Buildx Bake from `install/docker/build/` (`Dockerfile`, `Dockerfile.runtime`, `build.hcl`), and `.env` (~200 variables) drives all settings.

For the full Compose reference, `.env` variables, image-building, HTTPS/SSL, nginx, MySQL, and Supervisor details, see the **[Docker README](install/docker/Readme.md)**.
For the single-container (standalone) topology - the default for every edition - see the **[Docker standalone README](install/docker/standalone/README.md)**.

## Configuration

### Application Settings

41 JSON configuration files in `config/`:

| File | Purpose |
|------|---------|
| `appsettings.json` | Main application configuration |
| `appsettings.developer.json` | Developer edition overrides |
| `appsettings.enterprise.json` | Enterprise edition overrides |
| `appsettings.services.json` | Service-specific settings |
| `appsettings.test.json` | Test environment settings |
| `autofac.json` | DI container configuration |
| `autofac.consumers.json` | Consumer service DI bindings |
| `autofac.products.json` | Product module DI bindings |
| `storage.json` | Storage backend configuration |
| `externalresources.json` | CDN and external resource URLs |
| `redis.json` | Redis connection settings |
| `rabbitmq.json` | RabbitMQ connection settings |
| `elastic.json` | OpenSearch settings |
| `nlog.config` | Structured logging configuration |

### Nginx

Two separate nginx roles, each with its own config directory.

**Application router** (`config/nginx/`) — OpenResty-based, baked into the router Docker image:
- `onlyoffice.conf` — Main routing config: location blocks for all services (API, login, doceditor, management, sdk, socket.io (served by ASC.Web.Studio), ds-vpath, etc.)
- `onlyoffice-client.conf` / `onlyoffice-login.conf` / `onlyoffice-management.conf` — Per-service nginx configs
- `proxy-frontend.conf` / `proxy-frontend-virt.conf` — Frontend proxying rules
- `includes/onlyoffice-upstream-map.conf.template` — Service URL maps (processed by envsubst at container start)
- `includes/onlyoffice-public.conf` — Public-facing location rules
- `includes/server-dashboards.conf` / `server-static-headers.conf` — Reusable include fragments
- `html/custom_4xx.html` / `custom_50x.html` — Custom error pages

**Router Docker image init** (`install/docker/config/nginx/router/`) — copied into the router image at build time:
- `docker-entrypoint.sh` — Entrypoint that runs `docker-entrypoint.d/` scripts then starts nginx
- `docker-entrypoint.d/10-listen-on-ipv6-by-default.sh` — Enables IPv6 listening
- `docker-entrypoint.d/15-local-resolvers.envsh` — Sets `$NGINX_LOCAL_RESOLVERS` from `/etc/resolv.conf`
- `docker-entrypoint.d/20-envsubst-on-templates.sh` — Processes `*.template` files with `envsubst`
- `docker-entrypoint.d/30-tune-worker-processes.sh` — Auto-tunes worker processes
- `templates/upstream.conf.template` — Static upstream definitions

**Proxy** (`install/docker/config/nginx/proxy/`) — mounted into the proxy container at runtime via `proxy.yml`:
- `onlyoffice-proxy.conf` — HTTP reverse proxy: forwards all traffic to the router on port 8092
- `onlyoffice-proxy-ssl.conf` — HTTPS variant with TLS termination, QUIC/HTTP3, HSTS
- `letsencrypt.conf` — ACME challenge location for Let's Encrypt certificate renewal
- `templates/proxy.upstream.conf.template` — upstream server address template

**Shared** (`install/docker/config/nginx/`):
- `nginx.conf.template` — base nginx.conf used by both the proxy and router containers

## Database Migrations

```bash
# Linux/macOS
./migrations/runMigrations.sh

# Windows
migrations/runMigrations.bat

# Windows (standalone mode)
migrations/runMigrations.standalone.bat
```

Docker-based migrations are handled by `migration-runner.yml` Compose service.

## CI/CD

### GitHub Actions

15 workflows in `.github/workflows/`:

**Build & Release:**

| Workflow | Purpose |
|----------|---------|
| `main-build.yml` | Multi-arch Docker build (dotnet, node, standalone) |
| `build_packages.yml` | DEB/RPM package building |
| `site-core-build.yml` | Site-Core build |
| `config-build.yml` | Configuration-triggered builds (its event is ignored: pushes do not start a build) |
| `cron-build.yml` | Nightly builds (20:00 UTC) of the changed branches and of those whose last nightly build failed, and packages; by day start `main-build.yml` manually |
| `release-docker.yaml` | Production release automation |
| `offline-release.yml` | Offline package building |
| `oci-release.yml` | Container registry release |

**Testing & Quality:**

| Workflow | Purpose |
|----------|---------|
| `ci-oci-docker-install.yml` | OneClickInstall Docker testing |
| `ci-oci-install.yml` | Linux package installation testing |
| `ci-oci-update.yml` | Update mechanism testing |
| `ci-windows-install.yml` | Windows installer testing |
| `trivy-scan.yml` | Vulnerability scan of the Docker images |

**Infrastructure:**

| Workflow | Purpose |
|----------|---------|
| `rebuild-boxes.yml` | VM box rebuilding |
| `readme-update.yml` | Documentation automation |

## The standalone (single-container) topology

ONLYOFFICE Apps also ships as a single-node, single-container build - the default topology for every edition, not just Community. Unlike the microservices/stack deployment, it doesn't scale out horizontally. [Check the instructions ➡️](https://github.com/ONLYOFFICE/DocSpace-buildtools/tree/master/install/docker/standalone)

## Licensing

ONLYOFFICE Apps is released under AGPLv3 license. See the LICENSE file for more information.

## Need help for developers? 

Check our [official API documentation](https://api.onlyoffice.com/docspace/).