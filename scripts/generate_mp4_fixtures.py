#!/usr/bin/env python3
"""Writes the MP4 and MOV fixtures for sounds and subtitles (PLAN.md §M45 ▸ Slices 6 and 7).

Run from the repository's root:

    python3 -I scripts/generate_mp4_fixtures.py

Each is 20 s of a grey 64×36 H.264 picture at 10 frames a second with AAC tones and text tracks, every line
made up. The files depend on the FFmpeg that writes them: 9.1 wrote the checked-in ones.

- `ungrouped.mp4` is laid out as four films on the development Mac's share are, which their muxer (Dolby's)
  writes: every track enabled, none in an alternate group, no edit lists, the text tracks' handler type
  `text`, and each track's name in its handler. FFmpeg writes the file, and this script then clears the
  groups, enables every track, renames the handler type and drops the edit lists (as `free` boxes), since
  FFmpeg can leave out none of them. 2 to 4 are the sounds (rus "Dub", rus "VO", eng "Original"), 5 to 8 the
  text (rus "Forced", rus "full", eng "full", eng "SDH").
- `lavf-grouped.mp4` is FFmpeg's own: sounds in one group and text in another, the first of each enabled, a
  title on one text track, the forced role (`kind`) on another, edit lists, and two chapters, whose list
  is a text track too.
- `lavf-text.mov` is the same muxer's MOV: text in QuickTime's own format, `text`, its languages as
  Macintosh numbers.

| Text track | Lines |
|---|---|
| Forced | 2 to 4 s |
| full (rus) | 1 to 3 s in part italic, 4 to 6 s over two lines, 7 to 20 s |
| full (eng) | 1 to 3 s, bold and underlined after an emoji, 5 to 8 s |
| SDH | 1 to 3 s |
"""

import os
import struct
import subprocess
import tempfile

OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "MP4")

FORCED = [(2, 4, "Надпись на стене")]
RUSSIAN = [
    (1, 3, "<i>Русская</i> строка"),
    (4, 6, "Первая строка\n<i>вторая курсивом</i>"),
    (7, 20, "Долгая строка"),
]
ENGLISH = [(1, 3, "First line"), (5, 8, "🎬 <b>Bold</b> and <u>underlined</u>")]
SDH = [(1, 3, "[DOOR CREAKS]")]

CHAPTERS = """;FFMETADATA1
[CHAPTER]
TIMEBASE=1/1
START=0
END=10
title=Opening titles
[CHAPTER]
TIMEBASE=1/1
START=10
END=20
title=The end
"""


def srt(folder, name, lines):
    path = os.path.join(folder, name)
    with open(path, "w", encoding="utf-8") as file:
        for number, (start, end, text) in enumerate(lines, 1):
            file.write(f"{number}\n00:00:{start:02d},000 --> 00:00:{end:02d},000\n{text}\n\n")
    return path


def ffmpeg(out, tones, texts, options, chapters=None):
    command = ["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=c=gray:s=64x36:r=10:d=20"]
    for frequency in tones:
        command += ["-f", "lavfi", "-i", f"sine=f={frequency}:r=16000:d=20"]
    for path in texts:
        command += ["-i", path]
    inputs = 1 + len(tones) + len(texts)
    if chapters:
        command += ["-i", chapters, "-map_chapters", str(inputs)]
    command += ["-map", "0:v"]
    command += [arg for index in range(1, inputs) for arg in ("-map", str(index))]
    command += ["-c:v", "libx264", "-g", "10", "-bf", "0", "-preset", "veryslow", "-crf", "40", "-pix_fmt", "yuv420p"]
    command += ["-c:a", "aac", "-b:a", "16k", "-c:s", "mov_text"]
    command += options + ["-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact"]
    subprocess.run(command + [out], check=True)


def language_and_handler(kind, tracks):
    options = []
    for index, (language, name) in enumerate(tracks):
        options += [f"-metadata:s:{kind}:{index}", f"language={language}"]
        if name:
            options += [f"-metadata:s:{kind}:{index}", f"handler_name={name}"]
    return options


def ungroup(path):
    """Lay the file out as the films are: see the top."""
    with open(path, "rb") as file:
        data = bytearray(file.read())
    at = -1
    while (at := data.find(b"tkhd", at + 1)) >= 0:
        assert data[at + 4] == 0, "a version 1 track header"
        data[at + 7] |= 1
        struct.pack_into(">H", data, at + 4 + 34, 0)
    at = -1
    while (at := data.find(b"hdlr", at + 1)) >= 0:
        if data[at + 12:at + 16] == b"sbtl":
            data[at + 12:at + 16] = b"text"
    for at in [i for i in range(len(data)) if data[i:i + 4] == b"edts"]:
        data[at:at + 4] = b"free"
    with open(path, "wb") as file:
        file.write(data)


def main():
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        forced = srt(folder, "forced.srt", FORCED)
        russian = srt(folder, "rus.srt", RUSSIAN)
        english = srt(folder, "eng.srt", ENGLISH)
        sdh = srt(folder, "sdh.srt", SDH)
        chapters = os.path.join(folder, "chapters.txt")
        with open(chapters, "w", encoding="utf-8") as file:
            file.write(CHAPTERS)

        ungrouped = os.path.join(OUT, "ungrouped.mp4")
        ffmpeg(
            ungrouped, [300, 500, 700], [forced, russian, english, sdh],
            language_and_handler("a", [("rus", "Dub"), ("rus", "VO"), ("eng", "Original")])
            + language_and_handler("s", [("rus", "Forced"), ("rus", "full"), ("eng", "full"), ("eng", "SDH")]),
        )
        ungroup(ungrouped)
        grouped = language_and_handler("a", [("eng", None), ("rus", None)]) + language_and_handler(
            "s", [("eng", None), ("rus", None), ("rus", None)]
        )
        grouped += ["-metadata:s:s:0", "title=Full", "-disposition:s:0", "default", "-disposition:s:1", "0"]
        grouped += ["-disposition:s:2", "forced"]
        for name in ["lavf-grouped.mp4", "lavf-text.mov"]:
            ffmpeg(os.path.join(OUT, name), [300, 500], [english, russian, forced], grouped, chapters)
    for name in sorted(os.listdir(OUT)):
        print(name, os.path.getsize(os.path.join(OUT, name)))


if __name__ == "__main__":
    main()
