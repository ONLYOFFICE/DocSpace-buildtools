# ONLYOFFICE Apps - Docker

Docker Compose definitions, image-build files and runtime configuration for
running **ONLYOFFICE Apps** in containers.

## Contents

- [Prerequisites](#prerequisites)
- [Directory layout](#directory-layout)
- [Quick start](#quick-start)
- [Offline installation](#offline-installation)
- [Configuration](#configuration)
- [Running with Docker Compose](#running-with-docker-compose)
- [Building images](#building-images)

## Prerequisites

- Docker Engine 24+
- Docker Compose 2.18.0+
- Docker Buildx (bundled with recent Docker) - required only to **build** images

## Directory layout

Production service files live at the root. Everything needed only to **build**
images or to run a **local development** environment lives under `build/`.

```text
install/docker/
├── *.yml                     # Production Compose files (shipped in OCI tarballs)
├── .env                      # All runtime variables (images, ports, secrets, hosts)
├── config/                   # Configs mounted into containers (nginx, mysql.cnf, fluent-bit, …)
├── build/                    # Build + local-dev assets - NOT shipped to end users
│   ├── Dockerfile            #   main multi-stage image (used by CI)
│   ├── Dockerfile.runtime    #   base runtime images (dotnet / node / router)
│   ├── Dockerfile.ffvideo    #   ffmpeg helper image
│   ├── build.hcl             #   buildx bake definition (multi-arch)
│   ├── build.yml             #   compose build definition
│   ├── meet-chat-layout.sh   #   settings of the meetings and the chat for the standalone image
│   ├── entrypoints/          #   scripts COPY'd into images at build time
│   │   ├── docker-entrypoint.py
│   │   ├── docker-identity-entrypoint.sh
│   │   ├── docker-migration-entrypoint.sh
│   │   ├── docker-healthchecks-entrypoint.sh
│   │   ├── docker-standalone-entrypoint.sh / standalone-meet-chat.sh / run-with-settings.sh / migrate-and-run.sh
│   │   ├── docker-bin-share-entrypoint.sh / docker-wait-bin-share-entrypoint.sh
│   │   └── prepare-nginx-router.sh
│   ├── dev/                  #   local-dev-only Compose overlays (build/build.backend.docker.py)
│   │   ├── db.dev.yml            #   MySQL dev overrides (exposed ports)
│   │   ├── apps.profiles.yml     #   local-dev application stack
│   │   ├── apps.overcome.yml     #   local-dev overrides
│   │   ├── dnsmasq.yml           #   local DNS for development
│   │   └── identity.dev.yml      #   ASC.Identity from the local build
│   └── supervisor/            #   supervisor configs baked into images
│       ├── stack/                 #   apps-stack.yml services (dotnet/node)
│       └── standalone*.conf       #   standalone image, its optional meetings and chat
└── standalone/               # single-container (standalone) stack
```

### Production Compose files

| File | Service |
|------|---------|
| `apps.yml` | ONLYOFFICE Apps application services (modular): the .NET hosts are roles of one image, see [below](#running-with-docker-compose) |
| `apps-stack.yml` | Same application services bundled as one stack |
| `db.yml` | MySQL |
| `ds.yml` | ONLYOFFICE Document Server |
| `meet.yml` · `chat.yml` | Meetings (`/meet/`) · team chat (`/chat/`) of the portals, optional |
| `meet-recorder.yml` | Recording of the meetings into their rooms, optional |
| `meet-tracks.yml` | Each participant's own sound of a recording, for the names in its transcript, optional |
| `meet-transcriber.yml` | Transcripts of videos on machines of their own, optional |
| `postgres.yml` | Postgres with the databases of the meetings and the team chat |
| `redis.yml` · `rabbitmq.yml` | Redis · RabbitMQ |
| `opensearch.yml` · `dashboards.yml` · `fluent.yml` | OpenSearch + Dashboards + Fluent Bit |
| `identity.yml` | OAuth2 identity service |
| `migration-runner.yml` | One-shot DB migration container |
| `proxy.yml` · `proxy-ssl.yml` | Nginx reverse proxy (HTTP · HTTPS) |

## Quick start

The one-click installer pulls the published images, generates `.env` and starts
the whole stack - the recommended path for most users:

```bash
# from the repository root
bash install/OneClickInstall/install-Docker.sh

# stack mode (single bundled application container)
bash install/OneClickInstall/install-Docker.sh -dm stack
```

> [!TIP]
> Prefer the installer for production. The manual Compose commands below are for
> custom setups and for understanding how the pieces fit together.

## Standalone deployment

A lightweight, single-container ONLYOFFICE Apps solution you bring up with a single
`docker compose` command — no extra infrastructure to wire up. See
[`standalone/`](standalone/README.md).

## Offline installation

A single script that bundles everything needed for the [standalone](standalone/README.md) deployment: the Docker Engine, Compose and CNI plugins (installed only when Docker is missing), the Apps and Document Server images, and the configuration files.

| Architecture | Archive |
|--------------|---------|
| x86_64 | `offline-apps-installation.sh` |
| ARM64 | `offline-apps-installation-arm.sh` |

Download it on a machine with internet access from `https://download.onlyoffice.com/apps/offline/<archive>`, copy it to the target host and run:

```bash
sudo bash offline-apps-installation.sh
```

The archive accepts the same flags as `install-Docker.sh` (see `-h`). Before unpacking it checks the free space for the temporary files and the Docker root directory (skip with `--skiphardwarecheck true`); `iptables` must be present if Docker is not installed.

## Configuration

All settings come from [`.env`](.env) (~200 variables: image versions, ports,
hosts, credentials). Compose reads it automatically when you run from this
directory.

Review these before the first start:

| Variable | Purpose |
|----------|---------|
| `APP_CORE_MACHINEKEY` | Internal services shared secret (required, no default) |
| `IDENTITY_ENCRYPTION_SECRET` | Identity encryption secret (required, no default) |
| `DOCUMENT_SERVER_JWT_SECRET` | Document Server JWT secret |
| `DOCUMENT_SERVER_JWT_HEADER` | Document Server JWT header name |
| `EXTERNAL_PORT` · `EXTERNAL_PORT_HTTPS` | Published HTTP / HTTPS ports |
| `REGISTRY` · `DOCKER_TAG` | Image registry prefix and tag |

> [!IMPORTANT]
> `APP_CORE_MACHINEKEY` and `IDENTITY_ENCRYPTION_SECRET` ship empty and the
> services refuse to start until they are set to unique values. An existing
> installation that still uses the old sample values only gets a warning in the
> logs, because changing these secrets makes already encrypted data unreadable. Change
> `DOCUMENT_SERVER_JWT_SECRET` from its default before exposing the instance to a network.

## Running with Docker Compose

Compose is **modular** - files are combined with `-f`. Run all commands from
`install/docker/` so that `.env` is picked up.

Before direct Compose runs, set these blank secrets in `.env`:
`MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `RABBIT_PASSWORD`,
`APP_CORE_MACHINEKEY`, `IDENTITY_ENCRYPTION_SECRET`, and
`DOCUMENT_SERVER_JWT_SECRET`. The OneClickInstall Docker installer generates
them automatically, but plain `docker compose` uses `.env` as-is.

**Modular** (individual application services):

```bash
docker compose \
  -f apps.yml -f identity.yml \
  -f dashboards.yml -f db.yml -f ds.yml -f fluent.yml -f opensearch.yml \
  -f proxy.yml -f rabbitmq.yml -f redis.yml \
  up -d
```

Seven .NET containers run one image, `<prefix>-dotnet`, and differ only in the
role that `core__hosting__roles` gives them; `onlyoffice-api-system` keeps an
image of its own:

| Container | Services |
|-----------|----------|
| `onlyoffice-api` | API, People, AI, Backup, sign-in and SSO |
| `onlyoffice-files` | Files |
| `onlyoffice-socket` | Socket.IO |
| `onlyoffice-worker` | Notifications, Telegram, webhooks, audit and other background jobs |
| `onlyoffice-files-worker` | File conversion and the AI background jobs |
| `onlyoffice-backup-worker` | Backup and restore |
| `onlyoffice-identity-api` | OAuth2 (`identity.yml`) |

The roles exchange events through RabbitMQ and share Redis, so both are required.

**Updating from a version before 4.1 with plain `docker compose`.** The installer
does this itself. The services of ten former containers now run in the hosts above,
and `onlyoffice-identity-api` serves what `onlyoffice-identity-authorization` did.
No compose file names the old containers any more, so `up` leaves them running next
to the new ones. The old and the new services must not run at the same time: they
read different queues, so both would handle every event. Before any `up`, also
that of `rabbitmq.yml`, whose recreated container may come up without its queues:

1. Stop the outer proxy, `docker stop onlyoffice-proxy`, and wait until the queues
   are empty (the second column is 0). Leave out the ones that end in `_dlx`: they
   keep the failed events, and nothing reads them.

   ```bash
   docker exec onlyoffice-rabbitmq rabbitmqctl list_queues name messages
   ```

2. Remove the old containers:

   ```bash
   OLD=$(echo onlyoffice-{studio,people-server,notify,studio-notify,telegram,clear-events,backup,ai,ai-worker,healthchecks,identity-authorization,api,files,files-worker,backup-worker})
   docker stop $OLD
   docker rm $OLD
   ```

3. Start the new `db.yml`, `rabbitmq.yml` and `redis.yml`, then migrate the database
   and check that the log ends without an error:

   ```bash
   docker compose -f migration-runner.yml up -d
   docker logs -f onlyoffice-migration-runner
   ```

After `up` of the rest, delete the old queues: nothing reads them, but they keep collecting events.

```bash
for q in ai_service backup files_service notify studio_notify telegram webstudio; do
  docker exec onlyoffice-rabbitmq rabbitmqctl delete_queue "asc_event_bus_${q}_queue"
  docker exec onlyoffice-rabbitmq rabbitmqctl delete_queue "asc_event_bus_${q}_queue_dlx"
done
```

**Stack** (application bundled in one container + dependencies):

```bash
docker compose \
  -f apps-stack.yml -f dashboards.yml -f db.yml -f ds.yml -f fluent.yml \
  -f opensearch.yml -f proxy.yml -f rabbitmq.yml -f redis.yml \
  up -d
```

### Meetings and team chat (optional)

The standalone image has both inside, see [its README](standalone/README.md#meetings-and-team-chat-optional).

`meet.yml` runs each portal's meetings under `/meet/` and `chat.yml` its team
chat under `/chat/`, on the portal's own host; a portal registers itself in
both on its first use. The OneClickInstall installer does all of the below with
`--installmeet true` / `--installchat true`. By hand:

1. Set in `.env`: `DOCSPACE_DEPLOYMENT_ID` (any UUID, kept for good), for the
   database server `POSTGRES_PASSWORD`, for the meetings `MEET_PUBLIC_URL` (the
   portal's origin, `https://example.com`), the blank `MEET_*_PASSWORD`s and
   `MEET_TRANSCRIBER_TOKEN` (`openssl rand -hex 32`), for
   the chat the blank `CHAT_*_PASSWORD`s (at least 16 characters) and
   `CHAT_ADMIN_TOKEN`. With both, `MEET_GATE_CHAT_ADMIN_URL=http://chat-server:8081`
   lets a room's meeting invite its people through the chat.
2. Copy the routes into the folder the router includes (`config/nginx/services/`,
   mounted by `apps.yml` and `apps-stack.yml`):
   `cp config/meet/router/* config/chat/router/* config/nginx/services/`.
3. `docker compose -f postgres.yml up -d --wait`, then `docker compose -f chat.yml up -d`
   and `docker compose -f meet.yml up -d`;
   a router that was already running reloads them with
   `docker exec onlyoffice-router nginx -s reload`.
4. Turn on the plugins "Meet" and "Chat" in the portal: Developer
   Tools > Plugin SDK.

To keep the databases on your own PostgreSQL 16+ server (Amazon RDS and the like),
leave `postgres.yml` out. Create the migration role and the databases there:

```sql
CREATE ROLE apps_migrator LOGIN CREATEROLE PASSWORD '...';
CREATE DATABASE gate OWNER apps_migrator;
CREATE DATABASE chat OWNER apps_migrator;
```

and set `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_USER=apps_migrator` and
`POSTGRES_PASSWORD` in `.env`. The services sign in with logins of their own,
`<prefix>_app` and `<prefix>_admin`, which the migrations create. Installations
that share a server need their own `MEET_GATE_DATABASE`, `MEET_GATE_ROLE_PREFIX`,
`CHAT_DATABASE` and `CHAT_ROLE_PREFIX`, set before the first start.

Meetings need the portal on HTTPS (camera and microphone) and the UDP port
`MEET_PORT` (10000) open in the firewall; behind NAT set the public
address in `MEET_PUBLIC_IP`, otherwise STUN finds it.

By default a recording is a file on the computer of the person who makes it. To
record on the server and save into the portal (`--meetrecording true` in the
installer), set `MEET_RECORDING=true` and `MEET_RECORDER_PASSWORD` (letters and
digits) in `.env`, then run `docker compose -f meet.yml up -d` and
`docker compose -f meet-recorder.yml up -d`, and copy the routes again (step 2).

- The recording goes into the meeting's room when the person who started it may
  add files there, otherwise into "Meeting recordings" of their documents.
- It is saved with that person's own portal session: when they leave the meeting,
  or when they next open one. After 7 days without them it is deleted.
- One recorder records one meeting at a time and takes about 2 CPUs and 2-4 GB of
  memory while it does. It works inside the Docker network: no port, name or
  certificate of its own.

"Make a transcript" in a video's menu makes a Word document with its text beside
it. The speech is recognized in the meeting server's container by models of its own
(GigaAM for Russian, Whisper for other languages): nothing is sent to anyone
else's service. It is on by default, once `MEET_TRANSCRIBER_TOKEN` is set; an empty
`MEET_TRANSCRIPTS` (`--meettranscripts false` in the installer) turns it off. For
meetings that already run, set the token (`openssl rand -hex 32`) and
`MEET_TRANSCRIPTS=true` in `.env`, then run
`docker compose -f meet.yml up -d --force-recreate onlyoffice-meet-keys`,
`docker compose -f meet.yml up -d`, and copy the routes again (step 2).

- The first transcript downloads the models from huggingface.co, 2.5 GB, into the
  volume `meet_models`, and takes that much longer. `MEET_TRANSCRIBER_MODELS_URL`
  names another server with the same paths.
- One video at a time over all portals (`MEET_TRANSCRIPTS_CONCURRENT`); the
  portals take turns. The queue survives a restart.
- It takes up to 2 CPUs and 3 GB of memory while it works, after everything else
  on the server, and does not begin with less than 3 GB free. A meeting being
  recorded goes first, for 30 minutes at most.
- The document is saved with the session of the person who asked for it: while
  they have the portal open, or when they next open it. After 7 days without them
  it is deleted. The copy of the video is deleted as soon as the text is ready.
- With recording on the server too, the transcript of a recorded meeting says who
  spoke: run `docker compose -f meet-tracks.yml up -d` and then
  `docker compose -f meet-recorder.yml up -d` (the installer does both). It takes
  up to 512 MB of memory. The recording then holds each participant's own sound as
  further audio tracks; players play the first one, the whole meeting.
- The people in a meeting should know that its recording may be transcribed.

The work can be done on other machines. On the portal's server set
`MEET_TRANSCRIBER_REMOTE=true` (`--meettranscripts remote`). On each of the
other machines put `meet-transcriber.yml` and `.env` with the same `MEET_TRANSCRIBER_TOKEN` and with
`MEET_TRANSCRIBER_GATE_URL=https://<the portal's address>`, then:

```bash
docker network create onlyoffice
docker compose -f meet-transcriber.yml up -d
```

They ask the portal for work themselves and open no port. When one is down, the
others take its work after 5 minutes.

### HTTPS / SSL

Once the stack is running, enable HTTPS with the
[`config/apps-ssl-setup`](config/apps-ssl-setup) helper. It switches the
proxy to `proxy-ssl.yml`, installs the certificate and sets up automatic
renewal - run it from `install/docker/`:

```bash
# Let's Encrypt (auto-renew); EMAIL and DOMAIN(s), comma-separated
config/apps-ssl-setup support@example.com example.com,s1.example.com

# bring your own certificate (PEM/PFX/DER/CER; key required unless PFX)
config/apps-ssl-setup --file example.com /etc/ssl/example.crt /etc/ssl/example.key

# revert to the default (HTTP) proxy configuration
config/apps-ssl-setup --default
```

> [!NOTE]
> The script must run next to `.env`, `proxy.yml` and `proxy-ssl.yml` (i.e. from
> `install/docker/`). Run `config/apps-ssl-setup` without arguments for full
> usage, including wildcard-domain (DNS-01) certificates.

> [!TIP]
> To avoid repeating long `-f` chains, export the file list once:
> ```bash
> export COMPOSE_FILE=apps.yml:identity.yml:dashboards.yml:db.yml:ds.yml:fluent.yml:opensearch.yml:proxy.yml:rabbitmq.yml:redis.yml
> docker compose up -d        # then just use plain compose commands
> ```

### OpenTelemetry (router)

The `onlyoffice-router` container can push distributed traces and
trace-correlated request logs straight to an external OpenTelemetry Collector
over OTLP/HTTP (none is bundled). Disabled by default; enable via `.env`:

| Variable | Purpose |
|----------|---------|
| `OTEL_TRACES_ENABLED` | `true` enables tracing (spans to `<endpoint>/v1/traces`) |
| `OTEL_LOGS_ENABLED` | `true` enables request logs (records to `<endpoint>/v1/logs`) |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | OTLP/HTTP collector base URL, e.g. `http://otel-collector:4318` |
| `OTEL_SERVICE_NAME` | `service.name` resource attribute (default `onlyoffice-router`) |
| `OTEL_EXPORTER_OTLP_HEADERS` | Extra export headers, `key1=value1,key2=value2` |
| `OTEL_TRACE_STATIC_ASSETS` | `true` also reports static assets (off by default, see below) |

The hooks run for every location the router serves, so static assets are
filtered out: a single page load pulls in hundreds of chunks, fonts and images
that would bury the API traces and overflow the log queue. A failing asset is
still reported, since broken app chunks are a routine router problem. Set
`OTEL_TRACE_STATIC_ASSETS=true` to report them all.

Both signals are batched in the background and never block request
processing; the `traceparent` header is propagated to the upstream DocSpace
services. With both flags on, each log record carries the `traceId`/`spanId`
of the request's server span.

The filtered nginx access log is written to `/var/log/nginx/access.log` for
Fluent Bit regardless of OpenTelemetry settings. Successful static asset and
liveness check requests are omitted.

Collector side — a single `otlp` receiver covers both pipelines:

```yaml
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318

service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [...]
    logs:
      receivers: [otlp]
      exporters: [...]
```

## Building images

Images are built with **buildx bake** from the `build/` definition. The build
clones the source repositories (buildtools / server / client) by branch inside
the image, so a local source checkout is **not** required.

Run from `install/docker/` so the adjacent `.env` is picked up:

```bash
cd install/docker

# all services
docker buildx bake -f build/build.hcl

# a single group
docker buildx bake -f build/build.hcl dotnet-services
docker buildx bake -f build/build.hcl node-services
```

Build groups: `default` (all), `dotnet-services`, `node-services`, `standalone-services`.

## Database

- `config/mysql.cnf` — MySQL server tuning, mounted into the MySQL container by `db.yml`.

## Process management

Supervisor configs baked into the images, under `build/supervisor/`:

| File | Purpose |
|------|---------|
| `stack/dotnet_services.conf` | Supervisor daemon settings, the migration runner and the one ASC.Monolith process that hosts every .NET service |
| `stack/node_services.conf` | Node.js service management |
| `standalone.conf` | Supervisor daemon + all services, for the single-container standalone image |
