#!/usr/bin/env python3
"""Writes the FLAC, MP3 and M4A fixtures for Get Info's sound details (PLAN.md §M46 ▸ Slice 2).

Run from the repository's root:

    python3 -I scripts/generate_sound_details_fixtures.py

Each file is a quarter second of FFmpeg's `sine` source under made-up tags, with a cover drawn from FFmpeg's
`testsrc2` at 16x16. The files depend on the tools that write them: FFmpeg 9.1 and LAME 4.0 wrote the
checked-in ones, with every bit-exact flag FFmpeg has, and wrote the same bytes twice.

- `Sound/lavf-tagged.flac`: 24-bit stereo at 48 kHz, its Vorbis comments as FFmpeg writes them (`TRACKNUMBER`
  "3/12", lower-case names for what it has no name of its own for), a Russian title, and a PNG front cover in
  a `PICTURE` block.
- `Sound/lavf-cbr.mp3`: 128 kbit/s mono at 44.1 kHz from FFmpeg's LAME, its first frame an `Info` header
  naming "Lavc", an ID3v2.4 tag in UTF-8 and an ID3v1 tag at the end.
- `Sound/lame-vbr.mp3`: LAME's own variable rate (`-V 4`) in stereo, its first frame a `Xing` header naming
  LAME with its delay and padding, an ID3v2.3 tag in UTF-16 with a JPEG cover in `APIC`, a numbered genre
  and a `TXXX`, and LAME's ID3v1 tag.
- `Sound/lavf-tagged.m4a`: AAC at 44.1 kHz, iTunes' `ilst` items (`trkn`, `disk`, `©too`) and a PNG `covr`.
- `Sound/lavf-faststart.m4a`: the same, its `moov` moved before the sound by `+faststart` with an eight-byte
  `free` after it, as an edit of the tags must move the sound and its chunk offsets (PLAN.md §M46 ▸ Slice 6).
"""

import os
import subprocess
import tempfile

ROOT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "Sound")
QUIET = ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y"]
EXACT = ["-fflags", "+bitexact", "-flags:a", "+bitexact", "-flags:v", "+bitexact"]
TONE = "sine=frequency=440:sample_rate={rate}:duration=0.25"
TAGS = {
    "title": "Track Three",
    "artist": "The Example Ensemble",
    "album": "Example Album",
    "album_artist": "Various Examples",
    "date": "2024-05-17",
    "genre": "Chamber Music",
    "composer": "A. Composer",
    "comment": "Made for Dirnex's tests",
    "copyright": "2024 Example Records",
}


def metadata(tags):
    flags = []
    for key, value in tags.items():
        flags += ["-metadata", f"{key}={value}"]
    return flags


def cover(path, codec):
    subprocess.run([
        *QUIET, "-f", "lavfi", "-i", "testsrc2=size=16x16:rate=1:duration=1", "-frames:v", "1",
        "-c:v", codec, *EXACT, path,
    ], check=True)


def main():
    os.makedirs(ROOT, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        png = os.path.join(scratch, "cover.png")
        jpeg = os.path.join(scratch, "cover.jpg")
        cover(png, "png")
        cover(jpeg, "mjpeg")
        wav = os.path.join(scratch, "tone.wav")
        subprocess.run([*QUIET, "-f", "lavfi", "-i", TONE.format(rate=44100), "-ac", "2", *EXACT, wav],
                       check=True)

        flac_tags = dict(TAGS, title="Третий трек", track="3/12", disc="1/2", ISRC="XX0000000001")
        subprocess.run([
            *QUIET, "-f", "lavfi", "-i", TONE.format(rate=48000), "-i", png,
            "-map", "0:a", "-map", "1:v", "-ac", "2", "-c:a", "flac", "-sample_fmt", "s32",
            "-bits_per_raw_sample", "24", "-c:v", "copy", "-disposition:v", "attached_pic",
            "-metadata:s:v", "comment=Cover (front)", *metadata(flac_tags), *EXACT,
            os.path.join(ROOT, "lavf-tagged.flac"),
        ], check=True)

        subprocess.run([
            *QUIET, "-f", "lavfi", "-i", TONE.format(rate=44100), "-ac", "1", "-c:a", "libmp3lame",
            "-b:a", "128k", "-id3v2_version", "4", "-write_id3v1", "1",
            *metadata(dict(TAGS, track="7/9", genre="Ambient")), *EXACT,
            os.path.join(ROOT, "lavf-cbr.mp3"),
        ], check=True)

        subprocess.run([
            "lame", "--silent", "--noreplaygain", "-V", "4", "--id3v2-utf16",
            "--tt", "Track Five", "--ta", "The Example Ensemble", "--tl", "Example Album",
            "--ty", "2023", "--tn", "5/10", "--tg", "24", "--tc", "LAME's own",
            "--tv", "TPE2=Various Examples", "--tv", "TXXX=CATALOGNUMBER=EX-0001",
            "--ti", jpeg, wav, os.path.join(ROOT, "lame-vbr.mp3"),
        ], check=True)

        subprocess.run([
            *QUIET, "-f", "lavfi", "-i", TONE.format(rate=44100), "-i", png,
            "-map", "0:a", "-map", "1:v", "-c:a", "aac", "-b:a", "64k", "-c:v", "copy",
            "-disposition:v", "attached_pic", *metadata(dict(TAGS, track="3/12", disc="1/2")), *EXACT,
            os.path.join(ROOT, "lavf-tagged.m4a"),
        ], check=True)

        subprocess.run([
            *QUIET, "-i", os.path.join(ROOT, "lavf-tagged.m4a"), "-map", "0", "-c", "copy",
            "-movflags", "+faststart", *EXACT, os.path.join(ROOT, "lavf-faststart.m4a"),
        ], check=True)


if __name__ == "__main__":
    main()
