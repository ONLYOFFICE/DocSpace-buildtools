#!/usr/bin/env python3
"""Puts each participant's own sound into a finished recording, for a transcript that says who spoke.

Run by recorder-finalize.sh with the recording's directory, before the gate is told of it. The tracks service
(meet-tracks.yml) wrote /tracks/<meeting id>/recording.mka, the recorder's page told the gate who is who
(/recordings/.people/<meeting id>.json). The video and the meeting's sound stay the first tracks, the ones players
play; the others are titled "participant:<name>", which the transcriber knows. Whatever goes wrong, the recording
stays as it was.
"""

import datetime
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import unquote, urlsplit

RECORDINGS = Path(os.environ.get("RECORDINGS_DIR", "/recordings"))
TRACKS = Path(os.environ.get("TRACKS_DIR", "/tracks"))
PEOPLE = RECORDINGS / ".people"
WAIT = 45  # seconds for the tracks service to close its file after the recorder has left
KEEP = 86400  # seconds after which what no recording took is deleted
TITLE = "participant:"


def probe(path):
    done = subprocess.run(
        ["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(path)],
        capture_output=True, check=True, timeout=120,
    )
    return json.loads(done.stdout)


def tag(of, name):
    return next((v for k, v in (of.get("tags") or {}).items() if k.lower() == name), "")


def meeting_of(directory):
    """(the meeting's id, {participant id: name}) of the recording, by the address the recorder opened."""
    url = json.loads((directory / "metadata.json").read_text())["meeting_url"]
    path = unquote(urlsplit(url).path).strip("/").lower()
    lists = sorted(PEOPLE.glob("*.json"), key=lambda f: f.stat().st_mtime, reverse=True)
    for file in lists:
        found = json.loads(file.read_text())
        if unquote(found["path"]).strip("/").lower() == path:
            return file.stem, found["people"]
    return None, {}


def parts_of(meeting):
    """The tracks service's directories of a meeting: one more ("-1", "-2") each time the bridge connected anew."""
    found = [TRACKS / meeting, *(TRACKS / f"{meeting}-{n}" for n in range(1, 100))]
    return [d for d in found if (d / "recording.mka").is_file()]


def add(video, parts, people):
    """The participants' sound of `parts` added to `video`; how many tracks."""
    about = probe(video)
    if sum(s["codec_type"] == "audio" for s in about["streams"]) != 1:
        return 0
    # the recorder closed the file when it stopped: it began its length earlier
    began = video.stat().st_mtime - float(about["format"]["duration"])
    inputs, maps, titles, unnamed = [], [], [], {}
    for part in parts:
        sound = probe(part / "recording.mka")
        created = tag(sound["format"], "creation_time")
        if not created:
            continue
        at = datetime.datetime.fromisoformat(created.replace("Z", "+00:00")).timestamp() - began
        number = len(inputs) // 4 + 1
        # what was said before the recording began is not in it
        inputs += (["-itsoffset", f"{at:.3f}"] if at >= 0 else ["-ss", f"{-at:.3f}"]) + ["-i", str(part / "recording.mka")]
        for stream in sound["streams"]:
            if stream["codec_type"] != "audio":
                continue
            who = tag(stream, "endpoint_id")
            name = people.get(who) or unnamed.setdefault(who, f"Participant {len(unnamed) + 1}")
            maps += ["-map", f"{number}:{stream['index']}"]
            titles.append(TITLE + name)
    if not titles:
        return 0
    options = []
    for n, title in enumerate(titles, 1):
        options += [f"-metadata:s:a:{n}", f"title={title}", f"-metadata:s:a:{n}", f"handler_name={title}"]
        options += [f"-disposition:a:{n}", "0"]
    out = video.with_name(f".{video.name}.part")
    try:
        # encoded anew, some seconds of work for an hour: the service's file has no Opus header, which an .mp4 needs
        subprocess.run(
            ["nice", "-n", "10", "ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(video), *inputs,
             "-map", "0:v", "-map", "0:a", *maps, "-c", "copy", *sum(([f"-c:a:{n}", "libopus"] for n in range(1, len(titles) + 1)), []),
             "-ac:a", "1", "-b:a", "32k", "-compression_level", "0", *options, "-movflags", "+faststart", "-f", "mp4", str(out)],
            check=True, timeout=1800,
        )  # fmt: skip
        shutil.copystat(video, out)
        os.replace(out, video)
    finally:
        out.unlink(missing_ok=True)
    return len(titles)


def tidy(meeting):
    """Deletes the meeting's sound and list, and those of meetings no recording took."""
    old = time.time() - KEEP
    if meeting:
        (PEOPLE / f"{meeting}.json").unlink(missing_ok=True)
        for part in parts_of(meeting):
            shutil.rmtree(part, ignore_errors=True)
    for left in [*PEOPLE.glob("*"), *TRACKS.glob("*")]:
        if left.stat().st_mtime < old:
            shutil.rmtree(left, ignore_errors=True) if left.is_dir() else left.unlink(missing_ok=True)


def main(directory):
    meeting = None
    try:
        meeting, people = meeting_of(directory)
        videos = sorted(directory.glob("*.mp4"))
        if not meeting or len(videos) != 1:
            print(f"{directory.name}: no list of participants, the recording has no tracks of theirs")
            return
        until = time.time() + WAIT
        while not (parts := parts_of(meeting)) or not all((p / "done").exists() for p in parts):
            if time.time() > until:
                break
            time.sleep(1)
        # a file still being written is left out
        parts = [p for p in parts if (p / "done").exists()]
        print(f"{directory.name}: {add(videos[0], parts, people) if parts else 0} tracks of participants")
    finally:
        tidy(meeting)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
