#!/usr/bin/env python3
"""Writes the MS-MPEG-4 v3 decoder's test fixtures (PLAN.md §M45 ▸ Slice 1).

Two kinds, each an AVI file tagged `MP43` and the pictures FFmpeg's decoder makes of it, as raw 4:2:0
compressed with DEFLATE (no zlib header), which `NSData.decompressed(using: .zlib)` reads:

- `ffmpeg-*`: FFmpeg's own encoder over its `testsrc2` pattern, key pictures only. It reaches all
  three escapes, the DC escape and run-level tables 0 to 2, but always DC table 1, one slice and no
  AC prediction.
- `minted-*`: this script's own encoder of key pictures, written from docs/MSMPEG4-VIDEO.md, over
  pictures it draws itself. It reaches what neither FFmpeg's encoder nor the ASF sample on this Mac
  does: AC prediction from the left and from above, up to five slices, both DC tables, every pair of
  run-level tables, quantisers 1 to 31, and the end of a key picture with no extension and with too
  many bits for one, beside the usual one with the flip-flop alternating.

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

# FFmpeg's encoder: name, size, quantiser and picture count.
ENCODED = {
    "ffmpeg-176x144-q8": (176, 144, 8, 4),
    "ffmpeg-64x48-q2": (64, 48, 2, 4),
    "ffmpeg-50x38-q31": (50, 38, 31, 4),
    "ffmpeg-96x64-q1": (96, 64, 1, 3),
}

# The minted streams: size, and per picture the quantiser, the slice count, the DC table, the luma
# and chroma tables, how often a macroblock takes AC prediction, and how its key picture ends:
# "flip 0" or "flip 1" for the extension with that flip-flop, "none" for no extension and "long"
# for 32 bits more than one, whose flip-flop of 0 the decoder has to leave unread.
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
}

# FFmpeg's complaints about how a key picture ends, which the "none" and "long" ends ask for.
EXPECTED = {
    "none": "ext header missing",
    "long": "I-frame too long",
}


def tables():
    """The decoder's tables, by name, as lists of integers."""
    text = ""
    for path in sorted(glob.glob(os.path.join(VC1, "*.swift"))):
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


class Picture:
    """One key picture's choices, and the decoder's prediction state as the encoder keeps it."""

    def __init__(self, codes, width, height, spec, rng):
        self.codes, self.rng = codes, rng
        self.width, self.height = width, height
        self.columns, self.rows = (width + 15) // 16, (height + 15) // 16
        (self.q, slices, self.dc_table, self.luma_table, self.chroma_table, self.ac_rate,
         self.ending) = spec
        self.slice_code = 22 + slices
        self.band = self.rows // slices
        if self.band == 0:
            raise ValueError("more slices than rows")
        self.escape_rate = rng.choice([0.0, 0.2, 0.5])
        self.used = {"modes": [0, 0, 0, 0], "dc escapes": 0, "AC from left": 0, "AC from above": 0,
                     "coded": 0, "not coded": 0}

    def encode(self, planes):
        """The picture's bytes, and the encoder's own idea of the decoded picture as three planes."""
        width16, height16 = 16 * self.columns, 16 * self.rows
        luma = padded(planes[0], width16, height16)
        chroma = [padded(p, width16 // 2, height16 // 2) for p in planes[1:]]
        self.dc, self.ac, self.coded = {}, {}, {}
        self.out = [[[0] * width16 for _ in range(height16)]] + \
                   [[[0] * (width16 // 2) for _ in range(height16 // 2)] for _ in range(2)]
        bits = Bits()
        bits.put(0, 2)
        bits.put(self.q, 5)
        bits.put(self.slice_code, 5)
        for table in (self.chroma_table, self.luma_table):
            bits.put(*[(0, 1), (2, 2), (3, 2)][table])
        bits.put(self.dc_table, 1)
        for row in range(self.rows):
            for column in range(self.columns):
                self.macroblock(bits, luma, chroma, row, column)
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
        chroma_width, chroma_height = (self.width + 1) // 2, (self.height + 1) // 2
        idea = [[row[:self.width] for row in self.out[0][:self.height]]]
        idea += [[row[:chroma_width] for row in plane[:chroma_height]] for plane in self.out[1:]]
        return bits.data(), idea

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
        for component, plan in enumerate(blocks):
            self.write_block(bits, component, plan)

    def plan_block(self, component, plane, x, y, block, band_top, ac_prediction):
        """The block's DC and levels as written, and its state kept as the decoder keeps it."""
        q, rng = self.q, self.rng
        step = (self.codes.luma_step if plane == 0 else self.codes.chroma_step)[q]
        coefficients = forward(block)
        # ▸ DC ▸ The prediction, from what the blocks to the left, above-left and above kept.
        top_block = component >= 4 or component < 2
        cut = band_top and top_block

        def kept(dx, dy):
            if dy < 0 and cut:
                return 1024
            return self.dc.get((plane, x + dx, y + dy), 1024)

        left, above_left, above = ((kept(dx, dy) + step // 2) // step
                                   for dx, dy in ((-1, 0), (-1, -1), (0, -1)))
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
            magnitude = min(127, int(size + rng.choice([0.5, 0.3])))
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
            change = max(-127, min(127, levels[position] - neighbour[position]))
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
        table = (self.codes.intra[self.luma_table] if plan["luma"]
                 else self.codes.inter[self.chroma_table])
        events, run = [], 0
        for place in range(1, 64):
            level = plan["written"][plan["scan"][place]]
            if level == 0:
                run += 1
                continue
            events.append([False, run, level])
            run = 0
        events[-1][0] = True
        for last, run, level in events:
            self.write_pair(bits, table, last, run, level)

    def write_pair(self, bits, table, last, run, level):
        """▸ Coefficients ▸ Escapes: the event plainly when the code holds it, or by one of the
        escapes that can carry it."""
        magnitude, sign = abs(level), int(level < 0)
        pairs = table["pairs"]
        options = []
        if (last, run, magnitude) in pairs:
            options.append(("plain", pairs[(last, run, magnitude)]))
        smaller = magnitude - table["deltaLevel"][last][run]
        if smaller >= 1 and (last, run, smaller) in pairs:
            options.append(("level", pairs[(last, run, smaller)]))
        shorter = run - table["deltaRun"][last][magnitude]
        if shorter >= 0 and (last, shorter, magnitude) in pairs:
            options.append(("run", pairs[(last, shorter, magnitude)]))
        options.append(("fixed", None))
        if options[0][0] == "plain" and self.rng.random() >= self.escape_rate:
            choice = options[0]
        else:
            escapes = [option for option in options if option[0] != "plain"]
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
        else:
            bits.code(codes[table["escape"]])
            bits.put(0, 2)
            bits.put(int(last), 1)
            bits.put(run, 6)
            bits.put(level & 0xFF, 8)
            self.used["modes"][3] += 1


def avi(width, height, frames):
    """A one-stream AVI file of `frames`, each a key picture, tagged `MP43`, with an `idx1` index."""
    def chunk(fourcc, data):
        return fourcc + struct.pack("<I", len(data)) + data + (b"\0" if len(data) % 2 else b"")

    def riff_list(kind, data):
        return chunk(b"LIST", kind + data)

    largest = max(len(f) for f in frames)
    main = struct.pack("<10I4I", 40000, 0, 0, 0x10, len(frames), 0, 1, largest, width, height, 0, 0, 0, 0)
    header = struct.pack("<4s4sIHHIIIIIIIIhhhh", b"vids", b"MP43", 0, 0, 0, 0, 1, 25, 0, len(frames),
                         largest, 0xFFFFFFFF, 0, 0, 0, width, height)
    bitmap = struct.pack("<IiiHH4sIiiII", 40, width, height, 1, 24, b"MP43", width * height * 3, 0, 0, 0, 0)
    headers = riff_list(b"hdrl", chunk(b"avih", main) + riff_list(b"strl", chunk(b"strh", header) +
                                                                   chunk(b"strf", bitmap)))
    movie, index, offset = b"", b"", 4
    for frame in frames:
        index += struct.pack("<4sIII", b"00dc", 0x10, offset, len(frame))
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
    width, height, quantiser, count = spec
    path = os.path.join(OUT, f"{name}.avi")
    subprocess.run(
        ["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i",
         f"testsrc2=size={width}x{height}:rate=25", "-frames:v", str(count), "-c:v", "msmpeg4",
         "-g", "1", "-qscale:v", str(quantiser), "-threads", "1", "-fflags", "+bitexact",
         "-flags:v", "+bitexact", path],
        check=True)
    write_reference(name, decode(path, width, height, count))
    print(f"{name}: {os.path.getsize(path)} bytes of AVI, {count} pictures")


def encode_minted(codes, name, spec, reached):
    width, height, pictures = spec
    rng = random.Random(name)
    frames, ideas, allowed = [], [], []
    for index, choices in enumerate(pictures):
        picture = Picture(codes, width, height, choices, rng)
        data, idea = picture.encode(draw(width, height, rng))
        frames.append(data)
        ideas.append(idea)
        if picture.ending in EXPECTED:
            allowed.append(EXPECTED[picture.ending])
        print(f"{name} {index}: Q {picture.q}, slice code {picture.slice_code}, DC table "
              f"{picture.dc_table}, tables {picture.luma_table}/{picture.chroma_table}, "
              f"{picture.ending}, {picture.used}")
        reached["quantisers"].add(picture.q)
        reached["slices"].add(picture.slice_code - 22)
        reached["DC tables"].add(picture.dc_table)
        reached["table pairs"].add((picture.luma_table, picture.chroma_table))
        reached["endings"].add(picture.ending)
        for key in ("dc escapes", "AC from left", "AC from above", "not coded"):
            reached[key] += picture.used[key]
        reached["modes"] = [a + b for a, b in zip(reached["modes"], picture.used["modes"])]
    path = os.path.join(OUT, f"{name}.avi")
    with open(path, "wb") as out:
        out.write(avi(width, height, frames))
    raw = decode(path, width, height, len(frames), allowed)
    chroma_width, chroma_height = (width + 1) // 2, (height + 1) // 2
    size = width * height + 2 * chroma_width * chroma_height
    for index, idea in enumerate(ideas):
        mine = [v for plane in idea for row in plane for v in row]
        theirs = raw[index * size:(index + 1) * size]
        largest = max(abs(a - b) for a, b in zip(mine, theirs))
        if largest > 2:
            sys.exit(f"{name} {index}: FFmpeg's picture is not the encoder's, by up to {largest}")
    write_reference(name, raw)
    print(f"{name}: {os.path.getsize(path)} bytes of AVI, {len(frames)} pictures")


def main():
    if not os.path.isdir(VC1):
        sys.exit("run from the repository's root")
    codes = Codes(tables())
    os.makedirs(OUT, exist_ok=True)
    only = set(sys.argv[1:])
    for name, spec in ENCODED.items():
        if not only or name in only:
            encode_with_ffmpeg(name, spec)
    reached = {"quantisers": set(), "slices": set(), "DC tables": set(), "table pairs": set(),
               "endings": set(), "dc escapes": 0, "AC from left": 0, "AC from above": 0,
               "not coded": 0, "modes": [0, 0, 0, 0]}
    for name, spec in MINTED.items():
        if not only or name in only:
            encode_minted(codes, name, spec, reached)
    for key, value in reached.items():
        print(f"reached {key}: {sorted(value) if isinstance(value, set) else value}")


if __name__ == "__main__":
    main()
