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
LEAVES = 20  # seconds a recorder may take to leave the meeting after its recording ended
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


def mtime(path):
    """When the file was written; 0 when another recorder has just deleted it."""
    try:
        return path.stat().st_mtime
    except FileNotFoundError:
        return 0


def meeting_of(directory):
    """(the meeting's id, {participant id: name}) of the recording, by the address the recorder opened."""
    url = json.loads((directory / "metadata.json").read_text())["meeting_url"]
    path = unquote(urlsplit(url).path).strip("/").lower()
    lists = sorted(PEOPLE.glob("*.json"), key=mtime, reverse=True)
    for file in lists:
        try:
            found = json.loads(file.read_text())
        except FileNotFoundError:
            continue  # another recorder deleted it: the list of a meeting that is over
        if unquote(found["path"]).strip("/").lower() == path:
            return file.stem, found["people"]
    return None, {}


def parts_of(meeting):
    """The tracks service's directories of a meeting: one more ("-1", "-2") each time the bridge connected anew."""
    found = [TRACKS / meeting, *(TRACKS / f"{meeting}-{n}" for n in range(1, 100))]
    return [d for d in found if (d / "recording.mka").is_file()]


def span(video):
    """When the recording began and ended: the recorder closed the file when it stopped."""
    ended = video.stat().st_mtime
    return ended - float(probe(video)["format"]["duration"]), ended


def started(part):
    """When the part's sound began, which the file says from its start; `None` when it does not."""
    created = tag(probe(part / "recording.mka")["format"], "creation_time")
    return datetime.datetime.fromisoformat(created.replace("Z", "+00:00")).timestamp() if created else None


def own(meeting, began, ended):
    """The meeting's parts that belong to this recording. A meeting recorded twice in a row has those of the other
    recording as well. One part may belong to both: the sound goes on when the next recorder joins before this one
    has left."""
    mine = []
    for part in parts_of(meeting):
        try:
            at, done = started(part), part / "done"
            if at is not None and at < ended and (not done.exists() or done.stat().st_mtime > began):
                mine.append(part)
        except (OSError, ValueError, subprocess.SubprocessError):
            continue  # just deleted by the other recorder, or unreadable: left for tidy()
    return mine


def add(video, parts, people, began):
    """The participants' sound of `parts` added to `video`; how many tracks."""
    about = probe(video)
    if sum(s["codec_type"] == "audio" for s in about["streams"]) != 1:
        return 0
    inputs, maps, titles, unnamed = [], [], [], {}
    for part in parts:
        sound = probe(part / "recording.mka")
        at = started(part) - began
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
             "-ac:a", "1", "-b:a", "32k", "-compression_level", "0", *options,
             # what was said after the recording ended is not in it either
             "-t", about["format"]["duration"], "-movflags", "+faststart", "-f", "mp4", str(out)],
            check=True, timeout=1800,
        )  # fmt: skip
        shutil.copystat(video, out)
        os.replace(out, video)
    finally:
        out.unlink(missing_ok=True)
    return len(titles)


def tidy(meeting, parts, ended):
    """Deletes the sound that is in this recording now (`parts`) and the meeting's list, and what no recording took in a
    day."""
    for part in parts:
        # one that went on after this recording is the next one's too, which deletes it
        if 0 < mtime(part / "done") <= ended + LEAVES:
            shutil.rmtree(part, ignore_errors=True)
    if meeting and not parts_of(meeting):
        # one written after this recording ended is of the next recording of the same meeting
        file = PEOPLE / f"{meeting}.json"
        if 0 < mtime(file) <= ended:
            file.unlink(missing_ok=True)
    old = time.time() - KEEP
    for left in [*PEOPLE.glob("*"), *TRACKS.glob("*")]:
        if mtime(left) < old:
            shutil.rmtree(left, ignore_errors=True) if left.is_dir() else left.unlink(missing_ok=True)


def main(directory):
    meeting, taken, ended = None, [], 0
    try:
        meeting, people = meeting_of(directory)
        videos = sorted(directory.glob("*.mp4"))
        if not meeting or len(videos) != 1:
            print(f"{directory.name}: no list of participants, the recording has no tracks of theirs")
            return
        began, ended = span(videos[0])
        until = time.time() + WAIT
        while not (parts := own(meeting, began, ended)) or not all((p / "done").exists() for p in parts):
            if time.time() > until:
                break
            time.sleep(1)
        # a file still being written, for the next recording, has this one's sound by now
        count = add(videos[0], parts, people, began) if parts else 0
        print(f"{directory.name}: {count} tracks of participants")
        # sound that did not get into the recording is nowhere else: it stays for a day (KEEP)
        taken = parts if count else []
    finally:
        tidy(meeting, taken, ended)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
