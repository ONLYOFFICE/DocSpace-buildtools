#!/bin/sh
# Installed under the name of a program: one package holds its builds for all platforms, this runs the machine's own
exec "${0%/*}/bin/$(uname -m)/${0##*/}" "$@"
