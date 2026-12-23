#!/bin/sh
# Run by the recorder (meet-recorder.yml) with the directory of a finished recording. Tells the gate, which reads the
# recording from the same volume and saves it into the portal with the session of the person who started it. The gate
# does not look for recordings itself, so one that is restarting is asked again for about two minutes.
[ -n "$1" ] || exit 0
# each participant's own sound, for a transcript with names (meet-tracks.yml); without it the recording is as it is
if [ -n "$MEET_TRANSCRIPTS" ]; then
    python3 /recorder-tracks.py "$1" || echo "The participants' sound was not added to $1" >&2
fi
for _ in $(seq 1 24); do
    CODE=$(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' -X POST http://meet-gate:8101/gate/v1/recordings \
        -H 'Content-Type: application/json' --data "{\"directory\":\"$(basename "$1")\"}")
    case "$CODE" in
        2*) exit 0 ;;
        4*) break ;;
    esac
    sleep 5
done
echo "The gate did not take the recording $1: ${CODE}" >&2
exit 0
