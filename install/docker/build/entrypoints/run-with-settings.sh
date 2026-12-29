#!/bin/bash
# Usage: run-with-settings.sh <settings file> <account> <program> [arguments]
# Starts a program with the settings of its file only: the environment of the container holds the secrets of the other services.
# Runs as root up to the program: a shell of the same account would show that environment to the programs that already run.
SETTINGS_FILE=$1 ACCOUNT=$2
shift 2
for NAME in $(compgen -e); do [ "$NAME" = PATH ] || unset "$NAME"; done
while IFS= read -r SETTING; do export "${SETTING?}"; done < "$SETTINGS_FILE" || exit 1
exec setpriv --reuid="$ACCOUNT" --regid="$(id -g "$ACCOUNT")" --init-groups "$@"
