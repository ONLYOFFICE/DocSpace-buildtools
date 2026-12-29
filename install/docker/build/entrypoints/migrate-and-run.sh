#!/bin/bash
# Usage: migrate-and-run.sh <settings file> <program>
# Updates the database of a program with the settings of <settings file>.migrate, then starts the program with its own.
# A database that is not ready yet fails the start, and supervisor repeats it.
# The update has another account than the programs: they must not read the administrator of PostgreSQL in its environment
/usr/bin/run-with-settings.sh "$1.migrate" nobody "$2" migrate || exit 1
exec /usr/bin/run-with-settings.sh "$1" nonroot "$2"
