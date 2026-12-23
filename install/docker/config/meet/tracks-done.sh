#!/bin/sh
# Run by the tracks service (meet-tracks.yml) with <meeting id> <directory> <format> when a meeting's sound ended: the
# recorder, uid 1000, takes the file once "done" is there, and deletes the directory.
[ -n "$2" ] && [ -d "$2" ] || exit 0
touch "$2/done"
chown -R 1000:1000 "$2"
