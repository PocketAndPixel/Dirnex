#!/usr/bin/env python3
"""Writes the MS-MPEG-4 v3 and WMV1 decoder's test fixtures (PLAN.md §M45 ▸ Slices 1 to 3).

Two kinds, each an AVI file tagged `MP43` or `WMV1` and the pictures FFmpeg's decoder makes of it, as
raw 4:2:0 compressed with DEFLATE (no zlib header), which `NSData.decompressed(using: .zlib)` reads:

- `ffmpeg-*`: FFmpeg's own encoder over its `testsrc2` pattern, key pictures only, and `ffmpeg-p-*`
  with P-pictures. They reach all three escapes, the DC escape and run-level tables 0 to 2, but
  always DC table 1, one slice and no AC prediction, and in P-pictures always the skip bit and vector
  table 1.
- `minted-*`: this script's own encoder, written from docs/MSMPEG4-VIDEO.md, over pictures it draws
  itself. It reaches what neither FFmpeg's encoder nor the ASF sample on this Mac does: AC prediction
  from the left and from above, up to five slices, both DC tables, every pair of run-level tables,
  quantisers 1 to 31, and the end of a key picture with no extension and with too many bits for one,
  beside the usual one with the flip-flop alternating. In P-pictures, `minted-motion*` reach both
  vector tables, vector escapes and wraps, vectors reaching past the edge, no skip bit, intra
  macroblocks with AC prediction beside inter ones, bands below the first, and both roundings.
- `wmv1-*`: the same two kinds for WMV1 (docs/MSMPEG4-VIDEO.md ▸ WMV1). FFmpeg's encoder writes them at
  three bit rates, which turn the bit for each macroblock's own table and inter-intra prediction on
  and off, but it never sets that bit, takes only direction 0 and writes the `00` escape's lengths as
  8 and 6. The minted ones reach each macroblock's own table in key pictures and P-pictures, all four
  directions, every length the `00` escape can name, AC prediction, and several slices, across whose
  tops WMV1 predicts.

Run from the repository's root:

    python3 -I scripts/generate_msmpeg4_fixtures.py [fixture name ...]

Names write those fixtures alone; with none it writes them all.

The encoder reads its codes from the decoder's own tables (`DirnexCore/Sources/VC1Video` and the
scans in `DirnexCore/Sources/MPEG4Video`), whose numbers are FFmpeg's and Android's (NOTICE). It
does not have to be right about anything but the syntax: the test holds the decoder to what FFmpeg
makes of the same bits, and this script stops unless FFmpeg reads every picture with no complaint but
the expected ones, and what it makes is within a few levels of the encoder's own idea of the picture,
which a stream FFmpeg read differently from the encoder's intent would not be. The pictures depend
on the FFmpeg that decodes them: 9.1 wrote the checked-in ones.
"""

import glob
import math
import os
import random
import re
import struct
import subprocess
import sys
import tempfile
import zlib

VC1 = os.path.join("DirnexCore", "Sources", "VC1Video")
MPEG4 = os.path.join("DirnexCore", "Sources", "MPEG4Video", "MPEG4Tables.swift")
OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "MSMPEG4")

# FFmpeg's encoder: name, size, quantiser, picture count, pictures from one key picture to the next,
# and the pattern's frame rate, which sets how far it moves between pictures.
ENCODED = {
    "ffmpeg-176x144-q8": (176, 144, 8, 4, 1, 25),
    "ffmpeg-64x48-q2": (64, 48, 2, 4, 1, 25),
    "ffmpeg-50x38-q31": (50, 38, 31, 4, 1, 25),
    "ffmpeg-96x64-q1": (96, 64, 1, 3, 1, 25),
    "ffmpeg-p-112x80-q4": (112, 80, 4, 12, 12, 25),
    "ffmpeg-p-50x38-q9": (50, 38, 9, 10, 5, 5),
}

# FFmpeg's WMV1 encoder: the same, and the bit rate in bits a second, which the key pictures carry in
# KiB: 39 leaves out the bit for each macroblock's own table and turns inter-intra prediction on, 97
# writes that bit with it on, 195 writes the bit with it off. 320 × 240 is too large for it at any rate.
WMV1_ENCODED = {
    "wmv1-ffmpeg-176x144-q8": (176, 144, 8, 4, 1, 25, 200000),
    "wmv1-ffmpeg-50x38-q3": (50, 38, 3, 3, 1, 25, 40000),
    "wmv1-ffmpeg-p-112x80-q4": (112, 80, 4, 12, 12, 25, 40000),
    "wmv1-ffmpeg-p-50x38-q9": (50, 38, 9, 10, 5, 5, 100000),
    "wmv1-ffmpeg-p-96x64-q6": (96, 64, 6, 8, 8, 25, 200000),
    "wmv1-ffmpeg-p-320x240-q12": (320, 240, 12, 3, 3, 25, 40000),
    # At one picture a second the pattern moves far enough for the encoder to code intra macroblocks
    # in P-pictures, which inter-intra prediction reaches only there.
    "wmv1-ffmpeg-p-112x80-q6": (112, 80, 6, 8, 8, 1, 40000),
}

# FFmpeg's streams also written into ASF, for the player's ASF path. FFmpeg's pictures of the ASF have
# to be its pictures of the AVI, so the two share the AVI's reference.
IN_ASF = {"ffmpeg-p-112x80-q4", "wmv1-ffmpeg-p-112x80-q4"}

# The minted streams: size, and per picture the quantiser, the slice count, the DC table, the luma
# and chroma tables, how often a macroblock takes AC prediction, and how its key picture ends:
# "flip 0" or "flip 1" for the extension with that flip-flop, "none" for no extension and "long"
# for 32 bits more than one, whose flip-flop of 0 the decoder has to leave unread.
#
# A P-picture is "P", its quantiser, its skip flag, its run-level table, its DC table, its vector table,
# and how often a macroblock is skipped, is intra, takes AC prediction when intra, and has a vector
# chosen anywhere rather than near the picture's motion.
MINTED = {
    "minted-slices": (80, 112, [
        (5, 1, 0, 0, 0, 1.0, "flip 1"),
        (8, 2, 1, 1, 2, 0.5, "flip 0"),
        (3, 3, 0, 2, 1, 1.0, "flip 1"),
        (13, 5, 1, 0, 2, 0.7, "none"),
        (1, 4, 0, 1, 0, 1.0, "flip 1"),
        (31, 2, 1, 2, 0, 0.5, "long"),
        (4, 5, 0, 2, 2, 1.0, "flip 0"),
        (20, 1, 1, 1, 1, 0.3, "flip 1"),
        (2, 3, 1, 0, 1, 1.0, "flip 0"),
    ]),
    "minted-odd": (38, 26, [
        (1, 2, 0, 1, 1, 1.0, "flip 1"),
        (6, 1, 1, 2, 0, 0.5, "flip 0"),
        (17, 2, 0, 0, 2, 1.0, "flip 1"),
        (2, 1, 1, 0, 0, 0.0, "flip 0"),
    ]),
    "minted-motion": (80, 64, [
        (5, 2, 0, 0, 0, 1.0, "flip 1"),
        ("P", 5, 1, 0, 0, 0, 0.2, 0.15, 0.5, 0.3),
        ("P", 8, 1, 1, 1, 1, 0.2, 0.15, 0.5, 0.3),
        ("P", 3, 0, 2, 0, 0, 0.0, 0.2, 1.0, 0.3),
        ("P", 12, 1, 2, 1, 1, 0.1, 0.1, 0.0, 0.5),
        (8, 4, 1, 1, 2, 0.5, "flip 0"),
        ("P", 4, 1, 1, 0, 0, 0.1, 0.3, 1.0, 0.3),
        ("P", 20, 0, 0, 1, 1, 0.0, 0.1, 0.5, 0.3),
        (6, 1, 0, 2, 1, 0.7, "none"),
        ("P", 2, 1, 0, 1, 0, 0.2, 0.1, 1.0, 0.2),
        (10, 1, 1, 0, 0, 1.0, "flip 1"),
        (7, 3, 0, 1, 1, 0.5, "long"),
        ("P", 6, 1, 1, 0, 1, 0.1, 0.2, 0.5, 0.3),
        ("P", 9, 0, 2, 1, 0, 0.0, 0.2, 1.0, 0.3),
        ("P", 31, 1, 0, 0, 1, 0.3, 0.1, 0.5, 0.3),
    ]),
    "minted-motion-odd": (42, 30, [
        (4, 2, 0, 1, 0, 1.0, "flip 1"),
        ("P", 4, 1, 1, 0, 0, 0.1, 0.1, 1.0, 0.8),
        ("P", 6, 0, 0, 1, 1, 0.0, 0.2, 0.5, 0.8),
        ("P", 2, 1, 2, 0, 1, 0.1, 0.1, 1.0, 0.8),
        ("P", 10, 1, 1, 1, 0, 0.1, 0.1, 0.0, 0.8),
    ]),
}

# The minted WMV1 streams. A key picture is its quantiser, slice count, DC table, luma and chroma
# tables, AC prediction rate, then its bit rate in KiB, its flip-flop, and whether each macroblock
# names its own table, which a bit rate of 50 or less cannot say. A P-picture is as in version 3, then
# whether each macroblock names its own table. The P-pictures predict intra DC from the picture itself
# when the latest key picture's bit rate is 128 or less, these pictures all being small enough.
WMV1_MINTED = {
    "wmv1-minted-slices": (80, 112, [
        (5, 3, 0, 0, 0, 1.0, 50, 1, False),
        (9, 2, 1, 1, 2, 0.5, 97, 0, True),
        (3, 5, 0, 2, 1, 1.0, 200, 1, False),
        (13, 4, 1, 0, 2, 0.7, 60, 0, True),
        (1, 1, 0, 1, 0, 1.0, 51, 1, False),
        (31, 2, 1, 2, 0, 0.5, 2047, 0, True),
        (7, 3, 0, 1, 1, 1.0, 120, 1, True),
        (2, 5, 1, 0, 1, 1.0, 10, 0, False),
    ]),
    "wmv1-minted-motion": (80, 64, [
        (5, 2, 0, 0, 0, 1.0, 40, 1, False),
        ("P", 5, 1, 0, 0, 0, 0.2, 0.3, 0.5, 0.3, False),
        ("P", 8, 1, 1, 1, 1, 0.2, 0.3, 0.5, 0.3, False),
        ("P", 3, 0, 2, 0, 0, 0.0, 0.4, 1.0, 0.3, False),
        (8, 3, 1, 1, 2, 0.5, 128, 1, True),
        ("P", 4, 1, 1, 0, 0, 0.1, 0.3, 1.0, 0.3, True),
        ("P", 12, 0, 0, 1, 1, 0.0, 0.3, 0.5, 0.3, False),
        ("P", 2, 1, 2, 1, 0, 0.1, 0.3, 0.0, 0.3, True),
        (6, 1, 0, 2, 1, 0.7, 200, 0, True),
        ("P", 6, 1, 1, 0, 1, 0.1, 0.3, 0.5, 0.3, True),
        ("P", 9, 0, 2, 1, 0, 0.0, 0.3, 1.0, 0.3, False),
        (10, 2, 1, 0, 0, 1.0, 129, 1, False),
        ("P", 7, 1, 0, 0, 1, 0.2, 0.3, 0.5, 0.3, True),
        ("P", 31, 1, 2, 1, 1, 0.1, 0.3, 1.0, 0.3, False),
    ]),
    "wmv1-minted-motion-odd": (42, 30, [
        (4, 2, 0, 1, 0, 1.0, 50, 1, False),
        ("P", 4, 1, 1, 0, 0, 0.1, 0.4, 1.0, 0.8, False),
        ("P", 10, 0, 0, 1, 1, 0.0, 0.4, 0.5, 0.8, False),
        (6, 1, 1, 2, 2, 1.0, 64, 0, True),
        ("P", 2, 1, 2, 0, 1, 0.1, 0.4, 1.0, 0.8, True),
        ("P", 15, 1, 1, 1, 0, 0.1, 0.4, 0.0, 0.8, True),
    ]),
}

# FFmpeg's complaints about how a key picture ends, which the "none" and "long" ends ask for.
EXPECTED = {
    "none": "ext header missing",
    "long": "I-frame too long",
}


def tables():
    """The decoder's tables, by name, as lists of integers. VC-1's tables and MS-MPEG-4's share some
    names in different enums (`motionVector0Codes`), so MS-MPEG-4's files are read last and win."""
    text = ""
    paths = sorted(glob.glob(os.path.join(VC1, "*.swift")),
                   key=lambda path: (os.path.basename(path).startswith("MSMPEG4"), path))
    for path in paths:
        with open(path, encoding="utf-8") as source:
            text += source.read()
    found = {}
    for match in re.finditer(r"static let (\w+): \[(\w+)\] = \[(.*?)\]", text, re.S):
        found[match.group(1)] = [int(v, 0) for v in re.findall(r"0x[0-9A-Fa-f]+|\d+", match.group(3))]
    for match in re.finditer(r"static let (\w+) = VC1CodingSetTables\((.*?)\)", text, re.S):
        found[match.group(1) + "FirstLast"] = int(re.search(r"firstLast: (\d+)", match.group(2)).group(1))
    with open(MPEG4, encoding="utf-8") as source:
        scans = re.search(r"static let scans: \[Int32\] = \[(.*?)\]", source.read(), re.S)
    found["scans"] = [int(v) for v in re.findall(r"\d+", scans.group(1))]
    if sorted(found["scans"]) != sorted(list(range(64)) * 3):
        sys.exit("the scans are not three permutations of 0 to 63")
    return found


class Bits:
    """Bits written most significant first, padded with zeros to a byte."""

    def __init__(self):
        self.parts = []
        self.count = 0

    def put(self, value, length):
        if length == 0:
            return
        if not 0 <= value < 1 << length:
            raise ValueError(f"{value} does not fit {length} bits")
        self.parts.append(format(value, f"0{length}b"))
        self.count += length

    def code(self, pair):
        self.put(*pair)

    def data(self):
        bits = "".join(self.parts)
        bits += "0" * (-len(bits) % 8)
        return int(bits, 2).to_bytes(len(bits) // 8, "big") if bits else b""


class Codes:
    """The codes the encoder writes, from the decoder's tables (docs/MSMPEG4-VIDEO.md ▸ Tables)."""

    def __init__(self, t):
        self.pattern = list(zip(t["intraPatternCodes"], t["intraPatternLengths"]))
        # By DC table, then luma and chroma: ▸ DC.
        self.dc = [[list(zip(t[f"{speed}{part}DCCodes"], t[f"{speed}{part}DCLengths"]))
                    for part in ("Luma", "Chroma")] for speed in ("lowMotion", "highMotion")]
        scans = t["scans"]
        self.zigzag, self.vertical, self.horizontal = scans[0:64], scans[64:128], scans[128:192]
        self.luma_step, self.chroma_step = t["lumaDCStep"], t["chromaDCStep"]
        # ▸ Coefficients: table 0 is the low-motion set, 1 the high-motion one, 2 the mid-rate one.
        self.intra, self.inter = [], []
        for family in ("lowMotion", "highMotion", "midRate"):
            for kind, out in (("Intra", self.intra), ("Inter", self.inter)):
                name = family + kind
                codes = list(zip(t[f"{name}ACCodes"], t[f"{name}ACLengths"]))
                first_last = t[f"{name}FirstLast"]
                pairs = {}
                for symbol, packed in enumerate(t[f"{name}RunLevel"]):
                    pairs[(symbol >= first_last, packed >> 8, packed & 0xFF)] = symbol
                out.append({
                    "codes": codes,
                    "escape": len(codes) - 1,
                    "pairs": pairs,
                    # Padded to 256 with zeros, as the decoder pads them.
                    "deltaLevel": {last: (t[f"{name}{prefix}DeltaLevel"] + [0] * 256)[:256]
                                   for last, prefix in ((False, ""), (True, "Last"))},
                    "deltaRun": {last: (t[f"{name}{prefix}DeltaRun"] + [0] * 256)[:256]
                                 for last, prefix in ((False, ""), (True, "Last"))},
                })
        # ▸ P-pictures ▸ The macroblock: by symbol, bit 6 set for inter, the pattern below it.
        self.inter_macroblock = list(zip(t["interMacroblockCodes"], t["interMacroblockLengths"]))
        # ▸ WMV1: its luma DC steps, its four scans and its inter-intra direction code.
        self.wmv1_luma_step = t["wmv1LumaDCStep"]
        self.wmv1_scans = {"plain": t["intraNormalScan"], "left": t["intraVerticalScan"],
                           "above": t["intraHorizontalScan"], "inter": t["interScan8x8"]}
        for scan in self.wmv1_scans.values():
            if sorted(scan) != list(range(64)):
                sys.exit("a WMV1 scan is not a permutation of 0 to 63")
        self.inter_intra = list(zip(t["interIntraCodes"], t["interIntraLengths"]))
        # ▸ Vectors: each table's code by its pair x × 256 + y, and the escape's code.
        self.vectors = []
        for table in (0, 1):
            entry = {"codes": {}, "escape": None}
            for value, code, length in zip(t[f"motionVector{table}Symbols"], t[f"motionVector{table}Codes"],
                                           t[f"motionVector{table}Lengths"]):
                if value == 0:
                    entry["escape"] = (code, length)
                else:
                    entry["codes"][value] = (code, length)
            self.vectors.append(entry)


def draw(width, height, rng):
    """A picture of three planes, each rows of samples: a gradient with a ripple, rectangles at the
    extremes, a block-aligned checkerboard and a patch of noise, so DC steps, edges and dense AC."""
    planes = []
    chroma = ((width + 1) // 2, (height + 1) // 2)
    for plane, (w, h) in enumerate([(width, height), chroma, chroma]):
        base = rng.uniform(40, 200)
        slope_x, slope_y = rng.uniform(-2, 2), rng.uniform(-2, 2)
        ripple, fx, fy = rng.uniform(0, 40), rng.uniform(0.05, 0.6), rng.uniform(0.05, 0.6)
        rows = [[base + slope_x * x + slope_y * y + ripple * math.sin(fx * x) * math.cos(fy * y)
                 for x in range(w)] for y in range(h)]
        for _ in range(rng.randint(1, 4)):
            x0, y0 = rng.randrange(w), rng.randrange(h)
            x1, y1 = min(w, x0 + rng.randint(2, w)), min(h, y0 + rng.randint(2, h))
            value = rng.choice([0, 255, rng.uniform(0, 255)])
            for y in range(y0, y1):
                for x in range(x0, x1):
                    rows[y][x] = value
        cell = 8 if plane == 0 else 4
        x0, y0 = rng.randrange(0, w, cell), rng.randrange(0, h, cell)
        for y in range(y0, min(h, y0 + 4 * cell)):
            for x in range(x0, min(w, x0 + 4 * cell)):
                rows[y][x] = 255 if (x // cell + y // cell) % 2 else 0
        x0, y0 = rng.randrange(w), rng.randrange(h)
        for y in range(y0, min(h, y0 + rng.randint(4, 24))):
            for x in range(x0, min(w, x0 + rng.randint(4, 24))):
                rows[y][x] = rng.uniform(0, 255)
        planes.append([[min(255, max(0, round(v))) for v in row] for row in rows])
    return planes


def padded(rows, width, height):
    """`rows` grown to width × height by repeating its last column and row."""
    grown = [row + [row[-1]] * (width - len(row)) for row in rows]
    return grown + [grown[-1][:] for _ in range(height - len(grown))]


COSINES = [[(math.sqrt(0.5) if u == 0 else 1.0) * math.cos((2 * x + 1) * u * math.pi / 16)
            for x in range(8)] for u in range(8)]


def forward(block):
    """The 8×8 DCT of `block` as MPEG-4 scales it, the DC eight times the mean, by row × 8 + column."""
    return [sum(COSINES[v][y] * COSINES[u][x] * block[y][x] for y in range(8) for x in range(8)) / 4
            for v in range(8) for u in range(8)]


def inverse(coefficients):
    """The samples the real inverse DCT makes of `coefficients`, rounded and held to 0 to 255."""
    return [[min(255, max(0, round(sum(COSINES[v][y] * COSINES[u][x] * coefficients[v * 8 + u]
                                       for v in range(8) for u in range(8)) / 4)))
             for x in range(8)] for y in range(8)]


def residual(coefficients):
    """The samples the real inverse DCT makes of `coefficients`, rounded, for adding to a prediction."""
    return [[round(sum(COSINES[v][y] * COSINES[u][x] * coefficients[v * 8 + u]
                       for v in range(8) for u in range(8)) / 4)
             for x in range(8)] for y in range(8)]


def moved(planes, motion, rng):
    """`planes` moved by `motion` whole luma samples, half that in chroma, with a new patch of noise,
    so a P-picture has motion to find and something it cannot."""
    out = []
    for index, plane in enumerate(planes):
        h, w = len(plane), len(plane[0])
        dx, dy = (motion[0], motion[1]) if index == 0 else (motion[0] // 2, motion[1] // 2)
        rows = [[plane[min(max(y - dy, 0), h - 1)][min(max(x - dx, 0), w - 1)] for x in range(w)]
                for y in range(h)]
        x0, y0 = rng.randrange(w), rng.randrange(h)
        for y in range(y0, min(h, y0 + rng.randint(2, 12))):
            for x in range(x0, min(w, x0 + rng.randint(2, 12))):
                rows[y][x] = rng.randrange(256)
        out.append(rows)
    return out


def wrap(component):
    """▸ Vectors ▸ The vector: −64 or less gains 64, 64 or more loses it."""
    return component + 64 if component <= -64 else (component - 64 if component >= 64 else component)


def chroma_vector(component):
    """▸ Prediction ▸ Chroma: half the luma component, a half sample when it is not a multiple of 4."""
    return component >> 1 if component & 3 == 0 else (component >> 1) | 1


def half_sample(plane, x2, y2, rounding):
    """The sample of `plane` at `(x2, y2)` in half samples, any read outside taking the nearest
    sample inside (▸ Prediction ▸ Edges)."""
    h, w = len(plane), len(plane[0])
    x, y = x2 >> 1, y2 >> 1

    def at(xx, yy):
        return plane[min(max(yy, 0), h - 1)][min(max(xx, 0), w - 1)]

    if x2 & 1 and y2 & 1:
        return (at(x, y) + at(x + 1, y) + at(x, y + 1) + at(x + 1, y + 1) + rounding + 1) >> 2
    if x2 & 1:
        return (at(x, y) + at(x + 1, y) + rounding) >> 1
    if y2 & 1:
        return (at(x, y) + at(x, y + 1) + rounding) >> 1
    return at(x, y)


class Retry(Exception):
    """A WMV1 picture met a coefficient only the `00` escape can carry, past the lengths it chose."""


class Picture:
    """One picture's choices, and the decoder's prediction state as the encoder keeps it. A P-picture
    also takes `context`: the latest key picture's band, the picture before as the encoder decoded
    it, whether it rounds, and the motion its picture was drawn with."""

    def __init__(self, codes, width, height, spec, rng, context=None, wmv1=False):
        self.codes, self.rng, self.wmv1 = codes, rng, wmv1
        self.width, self.height = width, height
        self.columns, self.rows = (width + 15) // 16, (height + 15) // 16
        self.kind = "P" if spec[0] == "P" else "I"
        # ▸ WMV1 ▸ Its header: each macroblock's own table, and inter-intra prediction.
        self.per_macroblock, self.inter_intra = False, False
        if wmv1:
            if self.kind == "P":
                self.rate = context["rate"]
                spec, self.per_macroblock = spec[:-1], spec[-1] and self.rate > 50
                self.inter_intra = width * height < 320 * 240 and self.rate <= 128
            else:
                spec, (self.rate, self.flip, self.per_macroblock) = spec[:-3] + (None,), spec[-3:]
                if self.per_macroblock and self.rate <= 50:
                    raise ValueError("a bit rate of 50 or less cannot name each macroblock's table")
        if self.kind == "P":
            (_, self.q, self.skip_flag, self.luma_table, self.dc_table, self.vector_table,
             self.skip_rate, self.intra_rate, self.ac_rate, self.far_rate) = spec
            self.chroma_table = self.luma_table
            self.band = context["band"]
            self.reference, self.rounding = context["reference"], context["rounding"]
            self.motion = context["motion"]
            # Far values lean to one end, so the predictions climb until a vector wraps.
            self.lean = rng.choice([range(0, 6), range(58, 64)])
            self.ending = None
        else:
            (self.q, slices, self.dc_table, self.luma_table, self.chroma_table, self.ac_rate,
             self.ending) = spec
            self.slice_code = 22 + slices
            self.band = self.rows // slices
            if self.band == 0:
                raise ValueError("more slices than rows")
        self.escape_rate = rng.choice([0.0, 0.2, 0.5])
        self.tables = (self.luma_table, self.chroma_table)
        self.luma_steps = codes.wmv1_luma_step if wmv1 else codes.luma_step
        self.largest = 127
        self.lengths = None
        if wmv1:
            # ▸ WMV1 ▸ Its coefficients ▸ The `00` escape: lengths the picture names at its first one.
            self.level_bits = rng.choice(range(1, 10) if self.q < 8 else range(2, 9))
            self.run_bits = rng.randint(3, 6)
            self.largest = min(127, (1 << self.level_bits) - 1)
            self.direction = 0
        self.used = {"modes": [0, 0, 0, 0], "dc escapes": 0, "AC from left": 0, "AC from above": 0,
                     "coded": 0, "not coded": 0, "skipped": 0, "intra": 0, "inter": 0,
                     "vector escapes": 0, "wraps": 0, "past the edge": 0, "half samples": set(),
                     "band tops below the first": 0, "own tables": 0, "directions": set(),
                     "escape lengths": None}

    def encode(self, planes):
        """The picture's bytes, and the encoder's own idea of the decoded picture as three planes."""
        width16, height16 = 16 * self.columns, 16 * self.rows
        luma = padded(planes[0], width16, height16)
        chroma = [padded(p, width16 // 2, height16 // 2) for p in planes[1:]]
        self.dc, self.ac, self.coded, self.vectors = {}, {}, {}, {}
        self.out = [[[0] * width16 for _ in range(height16)]] + \
                   [[[0] * (width16 // 2) for _ in range(height16 // 2)] for _ in range(2)]
        bits = Bits()
        if self.kind == "P":
            self.write_predicted(bits, luma, chroma)
        else:
            self.write_key(bits, luma, chroma)
        chroma_width, chroma_height = (self.width + 1) // 2, (self.height + 1) // 2
        idea = [[row[:self.width] for row in self.out[0][:self.height]]]
        idea += [[row[:chroma_width] for row in plane[:chroma_height]] for plane in self.out[1:]]
        return bits.data(), idea

    def write_key(self, bits, luma, chroma):
        bits.put(0, 2)
        bits.put(self.q, 5)
        bits.put(self.slice_code, 5)
        if self.wmv1:
            bits.put(25, 5)
            bits.put(self.rate, 11)
            bits.put(self.flip, 1)
            if self.rate > 50:
                bits.put(int(self.per_macroblock), 1)
        if not self.per_macroblock:
            for table in (self.chroma_table, self.luma_table):
                bits.put(*[(0, 1), (2, 2), (3, 2)][table])
        bits.put(self.dc_table, 1)
        for row in range(self.rows):
            for column in range(self.columns):
                self.macroblock(bits, luma, chroma, row, column)
        if self.wmv1:
            return
        if self.ending.startswith("flip"):
            bits.put(25, 5)
            bits.put(200, 11)
            bits.put(int(self.ending[-1]), 1)
        elif self.ending == "long":
            # A flip-flop of 0 after a picture that left it on, so reading this extension shows.
            bits.put(25, 5)
            bits.put(200, 11)
            bits.put(0, 1)
            bits.put(0x5A5A5A5A, 32)

    def write_predicted(self, bits, luma, chroma):
        """▸ The picture header for a P-picture, then ▸ P-pictures ▸ The macroblock for each."""
        bits.put(1, 2)
        bits.put(self.q, 5)
        bits.put(self.skip_flag, 1)
        if self.wmv1 and self.rate > 50:
            bits.put(int(self.per_macroblock), 1)
        if not self.per_macroblock:
            bits.put(*[(0, 1), (2, 2), (3, 2)][self.luma_table])
        bits.put(self.dc_table, 1)
        bits.put(self.vector_table, 1)
        for row in range(self.rows):
            for column in range(self.columns):
                self.predicted_macroblock(bits, luma, chroma, row, column)

    def predicted_macroblock(self, bits, luma, chroma, row, column):
        rng = self.rng
        band_top = row % self.band == 0
        if band_top and row > 0:
            self.used["band tops below the first"] += 1
        if self.skip_flag:
            skipped = rng.random() < self.skip_rate
            bits.put(int(skipped), 1)
            if skipped:
                self.vectors[(row, column)] = (0, 0)
                self.predict(row, column, (0, 0))
                self.used["skipped"] += 1
                return
        intra = rng.random() < self.intra_rate
        if intra and self.inter_intra:
            # ▸ WMV1 ▸ Its DC: a direction whose sample means lie clear of a step's edge, so that
            # FFmpeg's transform and this script's make the same prediction; else no intra here.
            directions = [d for d in rng.sample(range(4), 4) if self.inter_intra_clear(row, column, d)]
            intra = bool(directions)
            if intra:
                self.direction = directions[0]
        if intra:
            self.vectors[(row, column)] = (0, 0)
            ac_prediction = rng.random() < self.ac_rate
            blocks = []
            for component in range(6):
                plane, x, y = self.place(component, row, column)
                samples = luma if plane == 0 else chroma[plane - 1]
                block = [samples[8 * y + j][8 * x:8 * x + 8] for j in range(8)]
                blocks.append(self.plan_block(component, plane, x, y, block, band_top, ac_prediction))
            pattern = sum(int(plan["coded"]) << (5 - component) for component, plan in enumerate(blocks))
            bits.code(self.codes.inter_macroblock[pattern])
            bits.put(int(ac_prediction), 1)
            if self.inter_intra:
                bits.code(self.codes.inter_intra[self.direction])
                self.used["directions"].add(self.direction)
            self.own_table(bits, pattern)
            for component, plan in enumerate(blocks):
                self.write_block(bits, component, plan)
            self.used["intra"] += 1
            return
        predicted = self.predict_vector(row, column, band_top)
        vector, value = self.choose_vector(predicted)
        self.vectors[(row, column)] = vector
        self.predict(row, column, vector)
        blocks = []
        for component in range(6):
            plane, x, y = self.place(component, row, column)
            samples = luma if plane == 0 else chroma[plane - 1]
            blocks.append(self.plan_inter_block(plane, x, y, [samples[8 * y + j][8 * x:8 * x + 8]
                                                              for j in range(8)]))
        pattern = sum(int(any(levels)) << (5 - component) for component, levels in enumerate(blocks))
        bits.code(self.codes.inter_macroblock[0x40 | pattern])
        self.own_table(bits, pattern)
        self.write_vector(bits, value)
        scan = self.codes.wmv1_scans["inter"] if self.wmv1 else self.codes.zigzag
        for levels in blocks:
            if any(levels):
                self.write_levels(bits, self.codes.inter[self.tables[1]], levels, scan, first=0,
                                  intra=False)
        self.used["inter"] += 1

    def predict_vector(self, row, column, band_top):
        """▸ Vectors ▸ The prediction."""
        if band_top:
            return self.vectors[(row, column - 1)] if column > 0 else (0, 0)
        left = self.vectors.get((row, column - 1), (0, 0))
        above = self.vectors[(row - 1, column)]
        right = self.vectors.get((row - 1, column + 1), (0, 0))
        return tuple(sorted((left[axis], above[axis], right[axis]))[1] for axis in range(2))

    def choose_vector(self, predicted):
        """A vector and the value that codes it: near the picture's motion when the value reaches,
        else anywhere the value reaches, half the time at the picture's lean."""
        rng = self.rng
        near = rng.random() >= self.far_rate
        vector, value = [], []
        for axis in range(2):
            choices = list(range(64)) if near or rng.random() < 0.5 else list(self.lean)
            if near:
                want = 2 * self.motion[axis] + rng.randint(-1, 1)
                fits = [d for d in choices if wrap(d + predicted[axis] - 32) == want]
                choices = fits or choices
            d = rng.choice(choices)
            if not -64 < d + predicted[axis] - 32 < 64:
                self.used["wraps"] += 1
            value.append(d)
            vector.append(wrap(d + predicted[axis] - 32))
        return tuple(vector), tuple(value)

    def write_vector(self, bits, value):
        """▸ Vectors ▸ The code: the pair's code, or the escape and both values in 6 bits."""
        table = self.codes.vectors[self.vector_table]
        packed = value[0] << 8 | value[1]
        if packed in table["codes"] and self.rng.random() >= 0.1:
            bits.code(table["codes"][packed])
        else:
            bits.code(table["escape"])
            bits.put(value[0], 6)
            bits.put(value[1], 6)
            self.used["vector escapes"] += 1

    def predict(self, row, column, vector):
        """▸ Prediction: the macroblock's samples from the picture before, moved by `vector`."""
        vx, vy = vector
        self.used["half samples"].add((vx & 1, vy & 1))
        width16, height16 = 16 * self.columns, 16 * self.rows
        left, top = 16 * column + (vx >> 1), 16 * row + (vy >> 1)
        if left < 0 or top < 0 or left + 16 + (vx & 1) > width16 or top + 16 + (vy & 1) > height16:
            self.used["past the edge"] += 1
        for y in range(16):
            for x in range(16):
                self.out[0][16 * row + y][16 * column + x] = half_sample(
                    self.reference[0], 2 * (16 * column + x) + vx, 2 * (16 * row + y) + vy, self.rounding)
        cx, cy = chroma_vector(vx), chroma_vector(vy)
        for plane in (1, 2):
            for y in range(8):
                for x in range(8):
                    self.out[plane][8 * row + y][8 * column + x] = half_sample(
                        self.reference[plane], 2 * (8 * column + x) + cx, 2 * (8 * row + y) + cy,
                        self.rounding)

    def plan_inter_block(self, plane, x, y, block):
        """The block's levels against its prediction, already in the picture, which they are added to."""
        q, rng = self.q, self.rng
        target = self.out[plane]
        prediction = [target[8 * y + j][8 * x:8 * x + 8] for j in range(8)]
        coefficients = forward([[block[j][i] - prediction[j][i] for i in range(8)] for j in range(8)])
        doubled, odd = 2 * q, (q - 1) | 1
        levels = []
        for value in coefficients:
            size = max(0.0, abs(value) - odd) / doubled
            magnitude = min(self.largest, int(size + rng.choice([0.5, 0.3])))
            levels.append(-magnitude if value < 0 else magnitude)
        if any(levels):
            self.used["coded"] += 1
            dequantized = [0 if v == 0 else (v * doubled + odd if v > 0 else v * doubled - odd) for v in levels]
            added = residual(dequantized)
            for j in range(8):
                for i in range(8):
                    target[8 * y + j][8 * x + i] = min(255, max(0, prediction[j][i] + added[j][i]))
        else:
            self.used["not coded"] += 1
        return levels

    def place(self, component, row, column):
        """The block's plane, 0 to 2, and its place in that plane counted in blocks."""
        if component < 4:
            return 0, 2 * column + (component & 1), 2 * row + (component >> 1)
        return component - 3, column, row

    def macroblock(self, bits, luma, chroma, row, column):
        band_top = row % self.band == 0
        ac_prediction = self.rng.random() < self.ac_rate
        blocks = []
        for component in range(6):
            plane, x, y = self.place(component, row, column)
            samples = luma if plane == 0 else chroma[plane - 1]
            block = [samples[8 * y + j][8 * x:8 * x + 8] for j in range(8)]
            blocks.append(self.plan_block(component, plane, x, y, block, band_top, ac_prediction))
        symbol = 0
        for component, plan in enumerate(blocks):
            bit = int(plan["coded"])
            if component < 4:
                _, x, y = self.place(component, row, column)
                left, above_left, above = (self.coded.get((x - 1, y), 0),
                                           self.coded.get((x - 1, y - 1), 0),
                                           self.coded.get((x, y - 1), 0))
                self.coded[(x, y)] = bit
                bit ^= left if above_left == above else above
            symbol |= bit << (5 - component)
        bits.code(self.codes.pattern[symbol])
        bits.put(int(ac_prediction), 1)
        self.own_table(bits, sum(int(plan["coded"]) << (5 - component)
                                 for component, plan in enumerate(blocks)))
        for component, plan in enumerate(blocks):
            self.write_block(bits, component, plan)

    def own_table(self, bits, pattern):
        """▸ WMV1 ▸ Its coefficients: a macroblock with coefficients names its table, when the picture
        says each does."""
        if self.per_macroblock and pattern:
            table = self.rng.randrange(3)
            bits.put(*[(0, 1), (2, 2), (3, 2)][table])
            self.tables = (table, table)
            self.used["own tables"] += 1

    def inter_intra_clear(self, row, column, direction):
        """Whether the sample means a WMV1 macroblock's blocks 0, 4 and 5 take in `direction` lie at
        least 12 from a step's edge (▸ WMV1 ▸ Its DC)."""
        for component in (0, 4, 5):
            plane, x, y = self.place(component, row, column)
            step = (self.luma_steps if plane == 0 else self.codes.chroma_step)[self.q]
            from_left = [True, component != 0, component == 0, False][direction]
            if (column if from_left else row) == 0:
                continue
            rows = self.out[plane]
            if from_left:
                total = sum(rows[8 * y + j][8 * x - 8 + i] for j in range(8) for i in range(8))
            else:
                total = sum(rows[8 * y - 8 + j][8 * x + i] for j in range(8) for i in range(8))
            remainder = (total + 4 * step) % (8 * step)
            if remainder < 12 or remainder >= 8 * step - 12:
                return False
        return True

    def inter_intra_dc(self, component, plane, x, y, step):
        """▸ WMV1 ▸ Its DC ▸ Inter-intra prediction for every block but 3: the predicted level, and
        whether it came from the left."""
        half = step // 2
        if component in (1, 2):
            dx, dy = (-1, 0) if component == 1 else (0, -1)
            return (self.dc[(plane, x + dx, y + dy)] + half) // step, component == 1
        column, row = (x // 2, y // 2) if plane == 0 else (x, y)
        from_left = [True, component != 0, component == 0, False][self.direction]
        if (column if from_left else row) == 0:
            return (1024 + half) // step, from_left
        rows = self.out[plane]
        if from_left:
            total = sum(rows[8 * y + j][8 * x - 8 + i] for j in range(8) for i in range(8))
        else:
            total = sum(rows[8 * y - 8 + j][8 * x + i] for j in range(8) for i in range(8))
        return (total + 4 * step) // (8 * step), from_left

    def plan_block(self, component, plane, x, y, block, band_top, ac_prediction):
        """The block's DC and levels as written, and its state kept as the decoder keeps it."""
        q, rng = self.q, self.rng
        step = (self.luma_steps if plane == 0 else self.codes.chroma_step)[q]
        coefficients = forward(block)
        # ▸ DC ▸ The prediction, from what the blocks to the left, above-left and above kept. WMV1
        # cuts nothing at a band's top and sends a tie left (▸ WMV1 ▸ Its DC).
        top_block = component >= 4 or component < 2
        cut = band_top and top_block and not self.wmv1

        def kept(dx, dy):
            if dy < 0 and cut:
                return 1024
            return self.dc.get((plane, x + dx, y + dy), 1024)

        if self.inter_intra and component != 3:
            predicted, from_left = self.inter_intra_dc(component, plane, x, y, step)
        else:
            left, above_left, above = ((kept(dx, dy) + step // 2) // step
                                       for dx, dy in ((-1, 0), (-1, -1), (0, -1)))
            if self.wmv1:
                from_left = not abs(left - above_left) < abs(above_left - above)
            else:
                from_left = abs(left - above_left) > abs(above_left - above)
            predicted = left if from_left else above
        level = max(0, min(255, round(coefficients[0] / step)))
        difference = level - predicted
        self.dc[(plane, x, y)] = level * step
        # The levels the block ends with, then what is written after AC prediction.
        doubled, odd = 2 * q, (q - 1) | 1
        levels = [0] * 64
        for position in range(1, 64):
            value = coefficients[position]
            size = max(0.0, abs(value) - odd) / doubled
            magnitude = min(self.largest, int(size + rng.choice([0.5, 0.3])))
            levels[position] = -magnitude if value < 0 else magnitude
        neighbour = [0] * 64
        if ac_prediction:
            if from_left:
                kept_ac = self.ac.get((plane, x - 1, y))
                if kept_ac:
                    for k in range(1, 8):
                        neighbour[8 * k] = kept_ac[0][k - 1]
                    self.used["AC from left"] += 1
            elif not cut:
                kept_ac = self.ac.get((plane, x, y - 1))
                if kept_ac:
                    for k in range(1, 8):
                        neighbour[k] = kept_ac[1][k - 1]
                    self.used["AC from above"] += 1
        written = [0] * 64
        for position in range(1, 64):
            change = max(-self.largest, min(self.largest, levels[position] - neighbour[position]))
            written[position] = change
            levels[position] = neighbour[position] + change
        self.ac[(plane, x, y)] = ([levels[8 * k] for k in range(1, 8)], [levels[k] for k in range(1, 8)])
        # ▸ Inverse quantisation and the transform, as the encoder's idea of the picture.
        dequantized = [level * step] + [
            0 if v == 0 else (v * doubled + odd if v > 0 else v * doubled - odd) for v in levels[1:]]
        samples = inverse(dequantized)
        target = self.out[plane]
        for j in range(8):
            target[8 * y + j][8 * x:8 * x + 8] = samples[j]
        if self.wmv1:
            scans = self.codes.wmv1_scans
            scan = scans["plain"]
            if ac_prediction:
                scan = scans["left"] if from_left else scans["above"]
        else:
            scan = self.codes.zigzag
            if ac_prediction:
                scan = self.codes.vertical if from_left else self.codes.horizontal
        coded = any(written[1:])
        self.used["coded" if coded else "not coded"] += 1
        return {"difference": difference, "luma": plane == 0, "written": written, "scan": scan,
                "coded": coded}

    def write_block(self, bits, component, plan):
        difference = plan["difference"]
        dc = self.codes.dc[self.dc_table][0 if plan["luma"] else 1]
        if abs(difference) >= 119 or (difference and self.rng.random() < 0.03):
            bits.code(dc[119])
            bits.put(abs(difference), 8)
            bits.put(int(difference < 0), 1)
            self.used["dc escapes"] += 1
        else:
            bits.code(dc[abs(difference)])
            if difference:
                bits.put(int(difference < 0), 1)
        if not plan["coded"]:
            return
        table = (self.codes.intra[self.tables[0]] if plan["luma"]
                 else self.codes.inter[self.tables[1]])
        self.write_levels(bits, table, plan["written"], plan["scan"], first=1, intra=True)

    def write_levels(self, bits, table, levels, scan, first, intra):
        """The block's events in `scan` from place `first`: 1 after an intra block's DC, 0 for inter."""
        events, run = [], 0
        for place in range(first, 64):
            level = levels[scan[place]]
            if level == 0:
                run += 1
                continue
            events.append([False, run, level])
            run = 0
        events[-1][0] = True
        for last, run, level in events:
            self.write_pair(bits, table, last, run, level, intra)

    def write_pair(self, bits, table, last, run, level, intra):
        """▸ Coefficients ▸ Escapes: the event plainly when the code holds it, or by one of the
        escapes that can carry it. The run escape adds one more in an inter macroblock."""
        magnitude, sign = abs(level), int(level < 0)
        pairs = table["pairs"]
        options = []
        if (last, run, magnitude) in pairs:
            options.append(("plain", pairs[(last, run, magnitude)]))
        smaller = magnitude - table["deltaLevel"][last][run]
        if smaller >= 1 and (last, run, smaller) in pairs:
            options.append(("level", pairs[(last, run, smaller)]))
        shorter = run - table["deltaRun"][last][magnitude] - (0 if intra and not self.wmv1 else 1)
        if shorter >= 0 and (last, shorter, magnitude) in pairs:
            options.append(("run", pairs[(last, shorter, magnitude)]))
        if not self.wmv1 or (magnitude < 1 << self.level_bits and run < 1 << self.run_bits):
            options.append(("fixed", None))
        if not options:
            raise Retry()
        escapes = [option for option in options if option[0] != "plain"]
        if options[0][0] == "plain" and (not escapes or self.rng.random() >= self.escape_rate):
            choice = options[0]
        else:
            choice = self.rng.choice(escapes)
        kind, symbol = choice
        codes = table["codes"]
        if kind == "plain":
            bits.code(codes[symbol])
            bits.put(sign, 1)
            self.used["modes"][0] += 1
        elif kind == "level":
            bits.code(codes[table["escape"]])
            bits.put(1, 1)
            bits.code(codes[symbol])
            bits.put(sign, 1)
            self.used["modes"][1] += 1
        elif kind == "run":
            bits.code(codes[table["escape"]])
            bits.put(1, 2)
            bits.code(codes[symbol])
            bits.put(sign, 1)
            self.used["modes"][2] += 1
        elif self.wmv1:
            bits.code(codes[table["escape"]])
            bits.put(0, 2)
            bits.put(int(last), 1)
            if self.lengths is None:
                # ▸ WMV1 ▸ Its coefficients ▸ The `00` escape's lengths, at the picture's first.
                self.lengths = (self.level_bits, self.run_bits)
                self.used["escape lengths"] = self.lengths
                if self.q < 8:
                    bits.put(self.level_bits if self.level_bits < 8 else 0, 3)
                    if self.level_bits >= 8:
                        bits.put(self.level_bits - 8, 1)
                else:
                    bits.put(0, self.level_bits - 2)
                    if self.level_bits < 8:
                        bits.put(1, 1)
                bits.put(self.run_bits - 3, 2)
            bits.put(run, self.run_bits)
            bits.put(sign, 1)
            bits.put(magnitude, self.level_bits)
            self.used["modes"][3] += 1
        else:
            bits.code(codes[table["escape"]])
            bits.put(0, 2)
            bits.put(int(last), 1)
            bits.put(run, 6)
            bits.put(level & 0xFF, 8)
            self.used["modes"][3] += 1


def avi(width, height, frames, keys, tag=b"MP43"):
    """A one-stream AVI file of `frames`, tagged `tag`, with an `idx1` index marking the key pictures
    `keys` says are."""
    def chunk(fourcc, data):
        return fourcc + struct.pack("<I", len(data)) + data + (b"\0" if len(data) % 2 else b"")

    def riff_list(kind, data):
        return chunk(b"LIST", kind + data)

    largest = max(len(f) for f in frames)
    main = struct.pack("<10I4I", 40000, 0, 0, 0x10, len(frames), 0, 1, largest, width, height, 0, 0, 0, 0)
    header = struct.pack("<4s4sIHHIIIIIIIIhhhh", b"vids", tag, 0, 0, 0, 0, 1, 25, 0, len(frames),
                         largest, 0xFFFFFFFF, 0, 0, 0, width, height)
    bitmap = struct.pack("<IiiHH4sIiiII", 40, width, height, 1, 24, tag, width * height * 3, 0, 0, 0, 0)
    headers = riff_list(b"hdrl", chunk(b"avih", main) + riff_list(b"strl", chunk(b"strh", header) +
                                                                   chunk(b"strf", bitmap)))
    movie, index, offset = b"", b"", 4
    for frame, key in zip(frames, keys):
        index += struct.pack("<4sIII", b"00dc", 0x10 if key else 0, offset, len(frame))
        piece = chunk(b"00dc", frame)
        movie += piece
        offset += len(piece)
    body = b"AVI " + headers + riff_list(b"movi", movie) + chunk(b"idx1", index)
    return b"RIFF" + struct.pack("<I", len(body)) + body


def decode(path, width, height, count, allowed=()):
    """FFmpeg's pictures of the AVI at `path`, as raw 4:2:0, checked to be `count` and to come with no
    complaint but `allowed`."""
    decoded = subprocess.run(
        ["ffmpeg", "-nostdin", "-loglevel", "error", "-threads", "1", "-i", path,
         "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-"],
        capture_output=True, check=True)
    for line in decoded.stderr.decode(errors="replace").splitlines():
        if not any(text in line for text in allowed):
            sys.exit(f"{path}: FFmpeg said {line}")
    size = width * height + 2 * ((width + 1) // 2) * ((height + 1) // 2)
    if len(decoded.stdout) != size * count:
        sys.exit(f"{path}: FFmpeg gave {len(decoded.stdout) / size} pictures")
    return decoded.stdout


def write_reference(name, raw):
    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
    with open(os.path.join(OUT, f"{name}.yuv.deflate"), "wb") as out:
        out.write(compressor.compress(raw) + compressor.flush())


def encode_with_ffmpeg(name, spec):
    width, height, quantiser, count, group, rate = spec[:6]
    # A WMV1 stream's bit rate, which its key pictures carry.
    codec = ["-c:v", "wmv1", "-b:v", str(spec[6])] if len(spec) > 6 else ["-c:v", "msmpeg4"]
    raw = None
    for extension in ("avi", "asf") if name in IN_ASF else ("avi",):
        path = os.path.join(OUT, f"{name}.{extension}")
        subprocess.run(
            ["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
             f"testsrc2=size={width}x{height}:rate={rate}", "-frames:v", str(count), *codec,
             "-g", str(group), "-qscale:v", str(quantiser), "-threads", "1", "-fflags",
             "+bitexact", "-flags:v", "+bitexact", path],
            check=True)
        pictures = decode(path, width, height, count)
        if raw is not None and pictures != raw:
            sys.exit(f"{name}: FFmpeg's pictures of the ASF are not those of the AVI")
        raw = pictures
        print(f"{name}: {os.path.getsize(path)} bytes of {extension.upper()}, {count} pictures")
    write_reference(name, raw)


def encode_minted(codes, name, spec, reached, wmv1=False):
    width, height, pictures = spec
    rng = random.Random(name)
    frames, keys, ideas, allowed, limits = [], [], [], [], []
    # ▸ Prediction ▸ Rounding: a key picture turns rounding off for the turn, and its end sets the
    # flip-flop, which a "long" end leaves as it was.
    context, flip_flop, without_rounding, since_key = {}, False, True, 0
    for index, choices in enumerate(pictures):
        if choices[0] == "P":
            without_rounding = (not without_rounding) if flip_flop else False
            context["rounding"] = 0 if without_rounding else 1
            context["motion"] = (rng.randint(-4, 4), rng.randint(-4, 4))
            picture = Picture(codes, width, height, choices, rng, context, wmv1)
            source = moved(context["source"], context["motion"], rng)
            since_key += 1
        else:
            picture = Picture(codes, width, height, choices, rng, wmv1=wmv1)
            source = draw(width, height, rng)
            without_rounding, since_key = True, 0
        # A WMV1 picture whose `00` escape lengths cannot carry a coefficient is made again with new
        # ones, from the same source.
        while True:
            try:
                data, idea = picture.encode(source)
                break
            except Retry:
                print(f"{name} {index}: lengths {picture.level_bits}/{picture.run_bits} too short, again")
                picture = Picture(codes, width, height, choices, rng,
                                  context if choices[0] == "P" else None, wmv1)
        context.update(band=picture.band, reference=picture.out, source=source)
        frames.append(data)
        keys.append(picture.kind == "I")
        ideas.append(idea)
        # The encoder's transform is not FFmpeg's, and P-pictures add the difference up.
        limits.append(2 + 2 * since_key)
        used = picture.used
        if picture.kind == "I" and wmv1:
            flip_flop = bool(picture.flip)
            context["rate"] = picture.rate
            print(f"{name} {index}: I, Q {picture.q}, slice code {picture.slice_code}, DC table "
                  f"{picture.dc_table}, tables {picture.luma_table}/{picture.chroma_table}, rate "
                  f"{picture.rate}, flip-flop {picture.flip}, own tables {picture.per_macroblock}")
            reached["slices"].add(picture.slice_code - 22)
            reached["table pairs"].add((picture.luma_table, picture.chroma_table))
        elif picture.kind == "I":
            if picture.ending in EXPECTED:
                allowed.append(EXPECTED[picture.ending])
            if picture.ending != "long":
                flip_flop = picture.ending == "flip 1"
            print(f"{name} {index}: I, Q {picture.q}, slice code {picture.slice_code}, DC table "
                  f"{picture.dc_table}, tables {picture.luma_table}/{picture.chroma_table}, "
                  f"{picture.ending}")
            reached["slices"].add(picture.slice_code - 22)
            reached["table pairs"].add((picture.luma_table, picture.chroma_table))
            reached["endings"].add(picture.ending)
        else:
            print(f"{name} {index}: P, Q {picture.q}, skip flag {picture.skip_flag}, table "
                  f"{picture.luma_table}, DC table {picture.dc_table}, vector table "
                  f"{picture.vector_table}, rounding {picture.rounding}"
                  + (f", own tables {picture.per_macroblock}, inter-intra {picture.inter_intra}"
                     if wmv1 else ""))
            reached["vector tables"].add(picture.vector_table)
            reached["skip flags"].add(picture.skip_flag)
            reached["roundings"].add(picture.rounding)
            reached["P tables"].add(picture.luma_table)
            reached["half samples"] |= used["half samples"]
        print(f"    {dict((k, v) for k, v in used.items() if k != 'half samples')}")
        reached["quantisers"].add(picture.q)
        reached["DC tables"].add(picture.dc_table)
        for key in ("dc escapes", "AC from left", "AC from above", "not coded", "skipped", "intra",
                    "inter", "vector escapes", "wraps", "past the edge", "band tops below the first"):
            reached[key] += used[key]
        reached["modes"] = [a + b for a, b in zip(reached["modes"], used["modes"])]
        if wmv1:
            reached["own tables"] += used["own tables"]
            reached["directions"] |= used["directions"]
            if used["escape lengths"]:
                reached["escape lengths"].add((picture.q < 8,) + used["escape lengths"])
    path = os.path.join(OUT, f"{name}.avi")
    with open(path, "wb") as out:
        out.write(avi(width, height, frames, keys, b"WMV1" if wmv1 else b"MP43"))
    raw = decode(path, width, height, len(frames), allowed)
    chroma_width, chroma_height = (width + 1) // 2, (height + 1) // 2
    size = width * height + 2 * chroma_width * chroma_height
    for index, idea in enumerate(ideas):
        mine = [v for plane in idea for row in plane for v in row]
        theirs = raw[index * size:(index + 1) * size]
        largest = max(abs(a - b) for a, b in zip(mine, theirs))
        if largest > limits[index]:
            sys.exit(f"{name} {index}: FFmpeg's picture is not the encoder's, by up to {largest}")
        print(f"{name} {index}: FFmpeg's picture is the encoder's within {largest}")
    write_reference(name, raw)
    print(f"{name}: {os.path.getsize(path)} bytes of AVI, {len(frames)} pictures")


def main():
    if not os.path.isdir(VC1):
        sys.exit("run from the repository's root")
    codes = Codes(tables())
    os.makedirs(OUT, exist_ok=True)
    only = set(sys.argv[1:])
    for name, spec in list(ENCODED.items()) + list(WMV1_ENCODED.items()):
        if not only or name in only:
            encode_with_ffmpeg(name, spec)
    reached = {"quantisers": set(), "slices": set(), "DC tables": set(), "table pairs": set(),
               "endings": set(), "dc escapes": 0, "AC from left": 0, "AC from above": 0,
               "not coded": 0, "modes": [0, 0, 0, 0], "vector tables": set(), "skip flags": set(),
               "roundings": set(), "P tables": set(), "half samples": set(), "skipped": 0,
               "intra": 0, "inter": 0, "vector escapes": 0, "wraps": 0, "past the edge": 0,
               "band tops below the first": 0}
    for name, spec in MINTED.items():
        if not only or name in only:
            encode_minted(codes, name, spec, reached)
    for key, value in reached.items():
        print(f"reached {key}: {sorted(value) if isinstance(value, set) else value}")
    reached = {key: type(value)() for key, value in reached.items()}
    reached["modes"] = [0, 0, 0, 0]
    reached.update({"own tables": 0, "directions": set(), "escape lengths": set()})
    for name, spec in WMV1_MINTED.items():
        if not only or name in only:
            encode_minted(codes, name, spec, reached, wmv1=True)
    for key, value in reached.items():
        print(f"WMV1 reached {key}: {sorted(value) if isinstance(value, set) else value}")


if __name__ == "__main__":
    main()
