#!/bin/bash
set -euo pipefail

# Usage: settings.sh <meet|chat>
# Prints the settings of a service for the packages and the standalone image: those it shares with its containers, then the addresses and paths from the .env file of this folder.

cd "$(dirname "$0")"
DOCKER_DIR="../../docker"
grep -hvE '^(#|$)' "${DOCKER_DIR}/config/$1/$1.env" "$1.env"

[ "$1" = "meet" ] || exit 0
# meet.yml adds the modules of recording and transcripts, which only the containers have, to these two lists
MODULES=$(sed -nE 's/^ +(XMPP_(MUC_)?MODULES): ([a-z_,]+)(\$\{[^{}]*(\$\{[^{}]*\})?\})*$/\1=\3/p' "${DOCKER_DIR}/meet.yml")
[ "$(grep -c . <<< "$MODULES")" -eq 2 ] || { echo "XMPP_MODULES and XMPP_MUC_MODULES are not found in meet.yml" >&2; exit 1; }
echo "$MODULES"
