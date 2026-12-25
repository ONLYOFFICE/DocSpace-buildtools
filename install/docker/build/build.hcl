variable "DOCKERFILE" { default = "Dockerfile" }
variable "REGISTRY" { default = "" }
variable "REPO" {}
variable "DOCKER_IMAGE_PREFIX" {}
variable "DOCKER_TAG" {}
# From ../.env; without them the standalone image takes the defaults of the Dockerfile
variable "MEET_IMAGE_NAME" { default = "" }
variable "CHAT_IMAGE_NAME" { default = "" }

target "onlyoffice-backup-worker" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "backup_worker"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-backup-worker:${DOCKER_TAG}"]
}

target "onlyoffice-clear-events" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "clear-events"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-clear-events:${DOCKER_TAG}"]
}

target "onlyoffice-backup" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "backup"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-backup:${DOCKER_TAG}"]
}

target "onlyoffice-files" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "files"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-files:${DOCKER_TAG}"]
}

target "onlyoffice-files-worker" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "files_worker"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-files-worker:${DOCKER_TAG}"]
}

target "onlyoffice-notify" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "notify"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-notify:${DOCKER_TAG}"]
}

target "onlyoffice-people-server" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "people_server"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-people-server:${DOCKER_TAG}"]
}

target "onlyoffice-ai-chat" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "ai-chat"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-ai-chat:${DOCKER_TAG}"]
}

target "onlyoffice-studio-notify" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "studio_notify"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-studio-notify:${DOCKER_TAG}"]
}

target "onlyoffice-api" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "api"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-api:${DOCKER_TAG}"]
}

target "onlyoffice-api-system" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "api_system"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-api-system:${DOCKER_TAG}"]
}

target "onlyoffice-studio" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "studio"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-studio:${DOCKER_TAG}"]
}

target "onlyoffice-ssoauth" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "ssoauth"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-ssoauth:${DOCKER_TAG}"]
}

target "onlyoffice-ai" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "ai"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-ai:${DOCKER_TAG}"]
}

target "onlyoffice-ai-worker" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "ai_worker"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-ai-worker:${DOCKER_TAG}"]
}

target "onlyoffice-bin-share" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "bin_share"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-bin-share:${DOCKER_TAG}"]
}

target "onlyoffice-wait-bin-share" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "wait_bin_share"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-wait-bin-share:${DOCKER_TAG}"]
}

target "onlyoffice-doceditor" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "doceditor"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-doceditor:${DOCKER_TAG}"]
}

target "onlyoffice-sdk" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "sdk"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-sdk:${DOCKER_TAG}"]
}

target "onlyoffice-management" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "management"
  tags       = ["${REGISTRY}${REPO}/${DOCKER_IMAGE_PREFIX}-management:${DOCKER_TAG}"]
}

target "onlyoffice-login" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "login"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-login:${DOCKER_TAG}"]
}

target "onlyoffice-router" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "router"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-router:${DOCKER_TAG}"]
}

target "onlyoffice-migration-runner" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "onlyoffice-migration-runner"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-migration-runner:${DOCKER_TAG}"]
}

target "onlyoffice-telegram" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "telegram"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-telegram:${DOCKER_TAG}"]
}

target "onlyoffice-healthchecks" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "healthchecks"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-healthchecks:${DOCKER_TAG}"]
}

target "onlyoffice-identity-authorization" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "identity-authorization"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-identity-authorization:${DOCKER_TAG}"]
}

target "onlyoffice-identity-api" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "identity-api"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-identity-api:${DOCKER_TAG}"]
}

target "onlyoffice-dotnet-services" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "dotnet-services"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-dotnet:${DOCKER_TAG}"]
}

target "onlyoffice-site-core" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "site-core"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-site-core:${DOCKER_TAG}"]
}

target "onlyoffice-node-services" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "node-services"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}-node:${DOCKER_TAG}"]
}

target "onlyoffice-standalone" {
  context    = "build"
  dockerfile = "${DOCKERFILE}"
  target     = "standalone"
  tags       = ["${REPO}/${DOCKER_IMAGE_PREFIX}:${DOCKER_TAG}"]
  args = {
    DEPLOY_ARGS = "deploy:preview"
    MEET_IMAGE  = notequal(MEET_IMAGE_NAME, "") ? MEET_IMAGE_NAME : null
    CHAT_IMAGE  = notequal(CHAT_IMAGE_NAME, "") ? CHAT_IMAGE_NAME : null
  }
}

group "default" {
  targets = [
    "onlyoffice-ai",
    "onlyoffice-ai-worker",
    "onlyoffice-api",
    "onlyoffice-api-system",
    "onlyoffice-backup",
    "onlyoffice-backup-worker",
    "onlyoffice-bin-share",
    "onlyoffice-clear-events",
    "onlyoffice-doceditor",
    "onlyoffice-dotnet-services",
    "onlyoffice-files",
    "onlyoffice-files-worker",
    "onlyoffice-healthchecks",
    "onlyoffice-identity-api",
    "onlyoffice-identity-authorization",
    "onlyoffice-login",
    "onlyoffice-management",
    "onlyoffice-migration-runner",
    "onlyoffice-node-services",
    "onlyoffice-notify",
    "onlyoffice-people-server",
    "onlyoffice-router",
    "onlyoffice-sdk",
    "onlyoffice-ai-chat",
    "onlyoffice-ssoauth",
    "onlyoffice-studio",
    "onlyoffice-studio-notify",
    "onlyoffice-telegram",
    "onlyoffice-wait-bin-share",
    "onlyoffice-standalone",
  ]
}

group "dotnet-services" {
  targets = [
    "onlyoffice-ai",
    "onlyoffice-ai-worker",
    "onlyoffice-api",
    "onlyoffice-api-system",
    "onlyoffice-backup",
    "onlyoffice-backup-worker",
    "onlyoffice-bin-share",
    "onlyoffice-clear-events",
    "onlyoffice-dotnet-services",
    "onlyoffice-files",
    "onlyoffice-files-worker",
    "onlyoffice-healthchecks",
    "onlyoffice-identity-api",
    "onlyoffice-identity-authorization",
    "onlyoffice-migration-runner",
    "onlyoffice-notify",
    "onlyoffice-people-server",
    "onlyoffice-studio",
    "onlyoffice-studio-notify",
    "onlyoffice-telegram",
    "onlyoffice-wait-bin-share",
  ]
}

group "node-services" {
  targets = [
    "onlyoffice-node-services",
    "onlyoffice-management",
    "onlyoffice-sdk",
    "onlyoffice-doceditor",
    "onlyoffice-login",
    "onlyoffice-router",
    "onlyoffice-ai-chat",
    "onlyoffice-ssoauth",
  ]
}

# dotnet-services builds the Identity images; this group stays only for main-build.yml of master, which asks every branch for it, so it holds one light image
group "java-services" {
  targets = [
    "onlyoffice-wait-bin-share",
  ]
}

group "standalone-services" {
  targets = [
    "onlyoffice-standalone",
  ]
}

group "site-core-services" {
  targets = [
    "onlyoffice-site-core",
  ]
}
