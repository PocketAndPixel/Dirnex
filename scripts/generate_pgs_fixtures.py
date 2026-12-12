#!/usr/bin/env python3
"""Writes the PGS subtitle fixture (PLAN.md §M45 ▸ Slice 8): a Matroska file with two PGS tracks, and the
pictures FFmpeg's decoder makes of them.

Run from the repository's root:

    python3 -I scripts/generate_pgs_fixtures.py

FFmpeg has no PGS encoder, so this script has a small one, written from docs/PGS-SUBTITLES.md, and
everything it draws is made up. FFmpeg's muxer writes `pgs.mkv`: 12 s of a black 32×32 picture at 10 frames a
second, with a display set to a block and no compression. (mkvmerge's layout, a segment to a block behind
zlib, is built in the tests.)

| Track | Frame | Name | What it reaches |
|---|---|---|---|
| 2 | 640×600, so BT.709 | | two objects at once, one forced; an object in three segments; a normal set that changes a palette's entries and one that moves the objects alone; an acquisition point; every run code; opacities from clear to solid |
| 3 | 320×240, so BT.601 | Forced | one line, and a clear |

`pgs.frames.deflate` holds what FFmpeg shows from each set on, the frame whole as BGRA with the colours not
multiplied by the opacity, compressed with DEFLATE (no zlib header), which
`NSData.decompressed(using: .zlib)` reads: track 2's eight, then track 3's two. Every index a picture uses
is in its palette, since FFmpeg draws one that is not with whatever an earlier palette left there.

The files depend on the FFmpeg that writes them: 9.1 wrote the checked-in ones.
"""

import os
import struct
import subprocess
import sys
import tempfile
import zlib

OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "PGS")

FRAMES = {2: (640, 600), 3: (320, 240)}

EPOCH, ACQUISITION, NORMAL = 0x80, 0x40, 0x00


def segment(kind, body=b""):
    return bytes([kind]) + struct.pack(">H", len(body)) + body


def composition(size, number, state, palette, placements=()):
    """`placements` are (object, x, y, forced)."""
    body = struct.pack(">HHBHBBBB", *size, 0x10, number, state, 0, palette, len(placements))
    for thing, x, y, forced in placements:
        body += struct.pack(">HBBHH", thing, 0, 0x40 if forced else 0, x, y)
    return segment(0x16, body)


def window(size):
    return segment(0x17, struct.pack(">BBHHHH", 1, 0, 0, 0, *size))


def palette(number, version, entries):
    """`entries` are index: (Y, Cr, Cb, opacity)."""
    body = bytes([number, version])
    for index, color in sorted(entries.items()):
        body += bytes([index, *color])
    return segment(0x14, body)


def runs(rows):
    """Rows of palette indexes as run-length data, by every code the format has."""
    out = bytearray()
    for row in rows:
        at = 0
        while at < len(row):
            end = at
            while end < len(row) and row[end] == row[at] and end - at < 0x3FFF:
                end += 1
            count, color = end - at, row[at]
            if color == 0:
                out += bytes([0, count] if count < 0x40 else [0, 0x40 | count >> 8, count & 0xFF])
            elif count < 3:
                out += bytes([color] * count)
            elif count < 0x40:
                out += bytes([0, 0x80 | count, color])
            else:
                out += bytes([0, 0xC0 | count >> 8, count & 0xFF, color])
            at = end
        out += b"\0\0"
    return bytes(out)


def objects(number, version, rows, parts=1):
    """The object's segments: its data cut into `parts`."""
    data = runs(rows)
    cut = [data[len(data) * i // parts:len(data) * (i + 1) // parts] for i in range(parts)]
    out = b""
    for index, part in enumerate(cut):
        place = (0x80 if index == 0 else 0) | (0x40 if index == parts - 1 else 0)
        body = struct.pack(">HBB", number, version, place)
        if index == 0:
            body += struct.pack(">I", len(data) + 4)[1:] + struct.pack(">HH", len(rows[0]), len(rows))
        out += segment(0x15, body + part)
    return out


END = segment(0x80)


def bars(width, height, first, count):
    """Diagonal bars of `count` colours from index `first`, with a clear border."""
    return [
        [
            0 if x in (0, width - 1) or y in (0, height - 1) else first + (x // 5 + y) % count
            for x in range(width)
        ]
        for y in range(height)
    ]


def blocks(width, height, colors):
    """Wide blocks of each colour in turn, so the rows hold runs past 63 pixels, clear ones too."""
    return [
        [colors[(x * len(colors) // width + y // 4) % len(colors)] for x in range(width)]
        for y in range(height)
    ]


# White, black and colours well off grey, so the matrix shows, from clear to solid.
RAMP = {
    0: (16, 128, 128, 0), 1: (235, 128, 128, 255), 2: (16, 128, 128, 255), 3: (173, 138, 40, 255),
    4: (81, 240, 90, 255), 5: (145, 34, 54, 220), 6: (41, 110, 240, 180), 7: (210, 146, 16, 128),
    8: (126, 128, 128, 64), 9: (180, 100, 150, 16), 10: (235, 128, 128, 1), 11: (60, 200, 100, 254),
}


def track2():
    size = FRAMES[2]
    back = {index: (y, 256 - cr, cb, 255) for index, (y, cr, cb, _) in RAMP.items() if index}
    return [
        (1, composition(size, 0, EPOCH, 0, [(0, 100, 520, False)]) + window(size)
            + palette(0, 0, RAMP) + objects(0, 0, bars(64, 32, 1, 11)) + END),
        (2, composition(size, 1, NORMAL, 0) + window(size) + END),
        (3, composition(size, 2, EPOCH, 0, [(0, 40, 30, False), (1, 200, 540, True)]) + window(size)
            + palette(0, 0, RAMP) + objects(0, 0, bars(48, 20, 1, 4))
            + objects(1, 0, bars(160, 40, 5, 7), parts=3) + END),
        (4, composition(size, 3, NORMAL, 0, [(0, 60, 50, False)]) + window(size)
            + palette(0, 1, {1: (120, 90, 200, 255), 3: (200, 60, 60, 90)}) + END),
        (5, composition(size, 4, NORMAL, 0, [(1, 0, 0, False), (0, 592, 580, True)]) + END),
        (6, composition(size, 5, NORMAL, 0) + window(size) + END),
        (7, composition(size, 6, ACQUISITION, 3, [(7, 0, 300, False)]) + window(size)
            + palette(3, 0, {0: RAMP[0], **back}) + objects(7, 2, blocks(640, 24, [0, 1, 0, 5, 11])) + END),
        (8, composition(size, 7, NORMAL, 3) + window(size) + END),
    ]


def track3():
    size = FRAMES[3]
    return [
        (2, composition(size, 0, EPOCH, 0, [(0, 20, 200, True)]) + window(size)
            + palette(0, 0, RAMP) + objects(0, 0, bars(280, 24, 1, 11)) + END),
        (4, composition(size, 1, NORMAL, 0) + window(size) + END),
    ]


def sup(sets):
    """The sets as a `.sup` stream: each segment after `PG` and its two times, in 90 kHz."""
    out = b""
    for seconds, data in sets:
        at = 0
        while at < len(data):
            end = at + 3 + struct.unpack_from(">H", data, at + 1)[0]
            out += b"PG" + struct.pack(">II", seconds * 90000, 0) + data[at:end]
            at = end
    return out


def ffmpeg(*arguments, **options):
    return subprocess.run(
        ["ffmpeg", "-nostdin", "-loglevel", "error", "-y", *arguments], check=True, **options
    )


def frames(path, track, sets):
    """What FFmpeg shows from each of the track's sets on. It hands out a frame at each set's time, a second
    apart here, and repeats the last one a microsecond before the next, which is passed over."""
    width, height = FRAMES[track]
    raw = ffmpeg(
        "-i", path, "-filter_complex",
        f"[0:s:{track - 2}]format=bgra,select='gte(t,1)*lt(t,12)*eq(t,floor(t))'[out]",
        "-map", "[out]", "-fps_mode", "passthrough", "-f", "rawvideo", "-",
        stdout=subprocess.PIPE,
    ).stdout
    if len(raw) != width * height * 4 * len(sets):
        sys.exit(f"track {track}: FFmpeg gave {len(raw) / (width * height * 4)} frames for {len(sets)} sets")
    return raw


def main():
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "pgs.mkv")
    tracks = {2: track2(), 3: track3()}
    with tempfile.TemporaryDirectory() as folder:
        inputs = []
        for number, sets in tracks.items():
            inputs += ["-i", os.path.join(folder, f"{number}.sup")]
            with open(inputs[-1], "wb") as file:
                file.write(sup(sets))
        ffmpeg(
            "-copyts", "-f", "lavfi", "-i", "color=c=black:s=32x32:r=10:d=12", *inputs,
            "-map", "0:v", "-map", "1:s", "-map", "2:s",
            "-c:v", "mpeg4", "-g", "10", "-q:v", "31", "-c:s", "copy",
            "-metadata:s:s:0", "language=eng", "-metadata:s:s:1", "language=rus",
            "-metadata:s:s:1", "title=Forced", "-disposition:s:0", "0", "-disposition:s:1", "0",
            "-fflags", "+bitexact", "-flags:v", "+bitexact", path,
        )
    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
    shown = b"".join(frames(path, number, sets) for number, sets in tracks.items())
    with open(os.path.join(OUT, "pgs.frames.deflate"), "wb") as out:
        out.write(compressor.compress(shown) + compressor.flush())
    for name in sorted(os.listdir(OUT)):
        print(name, os.path.getsize(os.path.join(OUT, name)))


if __name__ == "__main__":
    main()
