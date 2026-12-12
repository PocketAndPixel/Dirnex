#!/usr/bin/env python3
"""Writes the Matroska subtitle fixture (PLAN.md §M45 ▸ Slice 4).

Run from the repository's root:

    python3 -I scripts/generate_subtitle_fixtures.py

`lavf-subtitles.mkv` is 12 s of a black 32×32 picture at 10 frames a second with four subtitle tracks,
the subtitles copied into FFmpeg's Matroska muxer as written below, so each block holds the text a file
from a release would: SubRip's cue text with its tags, and ASS's event fields after its times.

| Track | Codec | Language | Name | Flags |
|---|---|---|---|---|
| 2 | `S_TEXT/UTF8` | eng | | default |
| 3 | `S_TEXT/ASS` | eng | Full | |
| 4 | `S_TEXT/UTF8` | rus | Forced | none: forced by its name alone, as most files on this Mac are |
| 5 | `S_TEXT/UTF8` | eng | SDH | hearing impaired |

Every line is made up. The ASS track takes what the core drops: a style of its own that is bold and
italic, positions and fades, a drawing, a comment, and its `\\N`, `\\n` and `\\h` escapes. The file
depends on the FFmpeg that writes it: 9.1 wrote the checked-in one.
"""

import os
import subprocess
import tempfile

OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "Matroska", "lavf-subtitles.mkv")

ENGLISH = """1
00:00:01,000 --> 00:00:03,000
First line
<i>second in italics</i>

2
00:00:04,000 --> 00:00:06,500
<b>Bold</b> and <u>underlined</u>, <font color="#ffff00">yellow</font>

3
00:00:08,000 --> 00:00:09,000
{\\an8}At the top, which is dropped

4
00:00:10,000 --> 00:00:11,500
Less <than> nothing, <3
"""

ASS = """[Script Info]
ScriptType: v4.00+
PlayResX: 640
PlayResY: 360

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, \
Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, \
MarginL, MarginR, MarginV, Encoding
Style: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1
Style: Sign,Arial,16,&H0000FFFF,&H000000FF,&H00000000,&H00000000,-1,-1,0,0,100,100,0,0,1,1,0,8,10,10,10,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.50,0:00:03.00,Default,,0,0,0,,Hello, world,\\Nwith commas
Dialogue: 0,0:00:02.00,0:00:05.00,Sign,,0,0,0,,{\\pos(320,40)\\fad(200,200)}A sign in its style
Dialogue: 0,0:00:06.00,0:00:07.50,Default,,0,0,0,,{\\i1}Italic{\\i0} then {\\b1}bold{\\b0}
Dialogue: 0,0:00:08.00,0:00:09.00,Default,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100 0 100{\\p0}
Dialogue: 0,0:00:10.00,0:00:11.00,Default,,0,0,0,,{a comment}Soft\\nbreak and\\hhard space
"""

FORCED = """1
00:00:03,000 --> 00:00:04,000
Надпись на стене
"""

SDH = """1
00:00:01,000 --> 00:00:03,000
[DOOR CREAKS]
First line
"""


def main():
    with tempfile.TemporaryDirectory() as folder:
        inputs = []
        for name, text in [("eng.srt", ENGLISH), ("full.ass", ASS), ("forced.srt", FORCED), ("sdh.srt", SDH)]:
            path = os.path.join(folder, name)
            with open(path, "w", encoding="utf-8") as file:
                file.write(text)
            inputs.append(path)
        command = [
            "ffmpeg", "-nostdin", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "color=c=black:s=32x32:r=10:d=12",
        ]
        for path in inputs:
            command += ["-i", path]
        command += ["-map", "0:v"] + [arg for index in range(1, 5) for arg in ("-map", f"{index}:s")]
        command += [
            "-c:v", "mpeg4", "-g", "10", "-q:v", "31", "-c:s", "copy",
            "-metadata:s:s:0", "language=eng",
            "-metadata:s:s:1", "language=eng", "-metadata:s:s:1", "title=Full",
            "-metadata:s:s:2", "language=rus", "-metadata:s:s:2", "title=Forced",
            "-metadata:s:s:3", "language=eng", "-metadata:s:s:3", "title=SDH",
            "-disposition:s:0", "default", "-disposition:s:1", "0",
            "-disposition:s:2", "0", "-disposition:s:3", "hearing_impaired",
            "-fflags", "+bitexact", "-flags:v", "+bitexact",
            OUT,
        ]
        subprocess.run(command, check=True)
    print(OUT, os.path.getsize(OUT))


if __name__ == "__main__":
    main()
