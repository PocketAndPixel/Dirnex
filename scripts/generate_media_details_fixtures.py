#!/usr/bin/env python3
"""Writes the MP4 and Matroska fixtures for Get Info's film details (PLAN.md §M46 ▸ Slice 1).

Run from the repository's root:

    python3 -I scripts/generate_media_details_fixtures.py

A quarter second of FFmpeg's `testsrc2` at 64×36 and 24000/1001 frames a second, coded by x265 in Main 10
with HDR10's colour (BT.2020, PQ), then two tones: E-AC-3 5.1 at 384 kbps tagged `rus` and AC-3 stereo at
192 kbps tagged `eng`, under the title "Test Pattern". The MP4 is FFmpeg's own, its header in front; the
Matroska file is the same streams copied out of it. The files depend on the FFmpeg and x265 that write
them: FFmpeg 9.1 and x265 4.3 wrote the checked-in ones, with every bit-exact flag set, and wrote the same
bytes twice.

- `MP4/lavf-hevc-hdr.mp4`: the `hvcC` with its parameter sets, `colr` (nclx), `btrt` with no average,
  `dec3` and `dac3`, and a movie header with no creation time.
- `Matroska/lavf-hevc-hdr.mkv`: `CodecPrivate` holding the same `hvcC`, `Colour`, `FlagInterlaced`, a
  `BitDepth` of 32 on both sounds, which is FFmpeg's decoder speaking rather than the stream, and `Tags`
  with each track's `DURATION` but none of mkvmerge's statistics.
"""

import os
import subprocess

ROOT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures")
EXACT = ["-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact"]


def main():
    mp4 = os.path.join(ROOT, "MP4", "lavf-hevc-hdr.mp4")
    mkv = os.path.join(ROOT, "Matroska", "lavf-hevc-hdr.mkv")
    picture = "testsrc2=size=64x36:rate=24000/1001:duration=0.25"
    tones = "[1:a]pan=5.1|FL=c0|FR=c0|FC=c0|LFE=c0|BL=c0|BR=c0[six];[2:a]pan=stereo|FL=c0|FR=c0[two]"
    x265 = "log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:hdr10=1:info=0"
    subprocess.run([
        "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", picture,
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=0.25",
        "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=48000:duration=0.25",
        "-filter_complex", tones, "-map", "0:v", "-map", "[six]", "-map", "[two]",
        "-c:v", "libx265", "-pix_fmt", "yuv420p10le", "-x265-params", x265, "-tag:v", "hvc1",
        "-c:a:0", "eac3", "-b:a:0", "384k", "-c:a:1", "ac3", "-b:a:1", "192k",
        "-metadata:s:a:0", "language=rus", "-metadata:s:a:1", "language=eng",
        "-metadata", "title=Test Pattern", *EXACT, "-movflags", "+faststart", mp4,
    ], check=True)
    subprocess.run([
        "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-i", mp4,
        "-map", "0", "-c", "copy", "-fflags", "+bitexact", mkv,
    ], check=True)


if __name__ == "__main__":
    main()
