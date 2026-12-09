#!/usr/bin/env python3
"""Writes the VC-1 decoder's test fixtures (PLAN.md §M44 ▸ Slice 3).

FFmpeg has no VC-1 encoder, so this script is one: a small encoder of simple- and main-profile
I-pictures, written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Tests), over pictures it draws
itself. Each fixture is an RCV file (ST 421 Annex L), which FFmpeg's `vc1test` demuxer reads, and the
pictures FFmpeg's decoder makes of it, as raw 4:2:0 compressed with DEFLATE (no zlib header), which
`NSData.decompressed(using: .zlib)` reads. Run from the repository's root:

    python3 -I scripts/generate_vc1_fixtures.py

The encoder reads its codes from the decoder's own tables (`DirnexCore/Sources/VC1Video`), whose
numbers are FFmpeg's (NOTICE). It does not have to be right about anything but the syntax: the test
holds the decoder to what FFmpeg makes of the same bits, and this script checks that FFmpeg reads
every picture without an error and that what it makes is close to the picture drawn, which a stream
FFmpeg read differently from the encoder's intent would not be.

The encoder chooses at random, from a seed per fixture, among the codings the standard allows, so the
fixtures reach what the WMV sample on this Mac does not (PLAN.md §M44 ▸ Slice 3): PQUANT 1 and from 8
up, the explicit, uniform and non-uniform quantizers, all eight coding sets, both DC tables, the DC
escape, all three AC escape modes with both ends of each level-size table, the simple profile, the
loop filter off, and sizes of no whole macroblocks. It prints what each picture reached. The pictures
depend on the FFmpeg that decodes them: 9.1 wrote the checked-in ones.
"""

import glob
import math
import os
import random
import re
import struct
import subprocess
import sys
import zlib

SOURCES = os.path.join("DirnexCore", "Sources", "VC1Video")
OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "VC1")

SETS = [
    "highMotionIntra", "highMotionInter", "lowMotionIntra", "lowMotionInter",
    "midRateIntra", "midRateInter", "highRateIntra", "highRateInter",
]

# The inverse transform's matrix (ST 421 §8.1.3.10): row i is the i-th basis function.
T8 = [
    [12, 12, 12, 12, 12, 12, 12, 12],
    [16, 15, 9, 4, -4, -9, -15, -16],
    [16, 6, -6, -16, -16, -6, 6, 16],
    [15, -4, -16, -9, 9, 16, 4, -15],
    [12, -12, -12, 12, 12, -12, -12, 12],
    [9, -16, 4, 15, -15, -4, 16, -9],
    [6, -16, 16, -6, -6, 16, -16, 6],
    [4, -9, 15, -16, 16, -15, 9, -4],
]
NORMS = [sum(t * t for t in row) for row in T8]

# Each fixture: profile, size, loop filter, QUANTIZER (0 implicit, 1 explicit, 2 non-uniform,
# 3 uniform), EXTENDED_MV, FINTERPFLAG, and each picture's PQINDEX.
FIXTURES = {
    # PQUANT 1 to 8 under the implicit quantizer: uniform, HALFQP, the high-rate sets.
    "main-low-steps": ("main", 96, 64, True, 0, True, True, [1, 1, 2, 2, 3, 4, 6, 8]),
    # PQUANT 6 to 31, non-uniform: the low-motion sets, ESCLVLSZ's efficient table.
    "main-high-steps": ("main", 80, 48, True, 0, False, False, [9, 12, 15, 18, 22, 26, 29, 31]),
    # The simple profile, no loop filter, the uniform quantizer at any PQINDEX, 50 × 38.
    "simple-odd": ("simple", 50, 38, False, 3, False, False, [1, 2, 5, 8, 9, 16, 24, 31]),
    # PQUANTIZER in each picture, 41 × 23, so a chroma plane of odd size.
    "main-explicit-odd": ("main", 41, 23, True, 1, True, False, [1, 3, 7, 8, 10, 14, 20, 30]),
    # The non-uniform quantizer at low steps, with HALFQP.
    "main-nonuniform": ("main", 64, 48, True, 2, False, True, [1, 2, 3, 4, 5, 6, 7, 8]),
}


def tables():
    """The decoder's tables, by name, as lists of integers."""
    text = ""
    for path in sorted(glob.glob(os.path.join(SOURCES, "VC1*.swift"))):
        with open(path, encoding="utf-8") as source:
            text += source.read()
    found = {}
    for match in re.finditer(r"static let (\w+): \[(\w+)\] = \[(.*?)\]", text, re.S):
        found[match.group(1)] = [int(v, 0) for v in re.findall(r"0x[0-9A-Fa-f]+|\d+", match.group(3))]
    for match in re.finditer(r"static let (\w+) = VC1CodingSetTables\((.*?)\)", text, re.S):
        found[match.group(1) + "FirstLast"] = int(re.search(r"firstLast: (\d+)", match.group(2)).group(1))
    return found


class Bits:
    """Bits written most significant first, padded with zeros to a byte (ST 421 Annex L.3)."""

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

    def data(self):
        bits = "".join(self.parts)
        bits += "0" * (-len(bits) % 8)
        return int(bits, 2).to_bytes(len(bits) // 8, "big") if bits else b""


class Codes:
    """The codes the encoder writes, from the decoder's tables."""

    def __init__(self, t):
        self.pattern = list(zip(t["intraPatternCodes"], t["intraPatternLengths"]))
        self.dc = [
            list(zip(t[f"{name}DCCodes"], t[f"{name}DCLengths"]))
            for name in ["lowMotionLuma", "lowMotionChroma", "highMotionLuma", "highMotionChroma"]
        ]
        self.scans = [t["intraNormalScan"], t["intraHorizontalScan"], t["intraVerticalScan"]]
        self.implicit = t["implicitQuantizer"]
        self.sets = []
        for index, name in enumerate(SETS):
            codes = list(zip(t[f"{name}ACCodes"], t[f"{name}ACLengths"]))
            first_last = t[f"{name}FirstLast"]
            pairs = {}
            for symbol, packed in enumerate(t[f"{name}RunLevel"]):
                pairs[(symbol >= first_last, packed >> 8, packed & 0xFF)] = symbol
            self.sets.append({
                "codes": codes,
                "escape": len(codes) - 1,
                "pairs": pairs,
                "deltaLevel": {False: t[f"{name}DeltaLevel"], True: t[f"{name}LastDeltaLevel"]},
                "deltaRun": {False: t[f"{name}DeltaRun"], True: t[f"{name}LastDeltaRun"]},
            })


def structure_c(profile, loop_filter, quantizer, extended_mv, interpolation):
    """STRUCT_C (ST 421 Annex J.2, Table 263) for a sequence without the tools the decoder refuses."""
    fields = [
        (0 if profile == "simple" else 4, 4),  # PROFILE
        (7, 3), (31, 5),  # FRMRTQ_POSTPROC, BITRTQ_POSTPROC
        (int(loop_filter), 1), (0, 1),  # LOOPFILTER, reserved
        (0, 1), (1, 1),  # MULTIRES, reserved
        (1, 1), (int(extended_mv), 1),  # FASTUVMC, EXTENDED_MV
        (0, 2), (1, 1), (0, 1),  # DQUANT, VSTRANSFORM, reserved
        (0, 1), (0, 1), (0, 1),  # OVERLAP, SYNCMARKER, RANGERED
        (0, 3), (quantizer, 2), (int(interpolation), 1), (1, 1),  # MAXBFRAMES, QUANTIZER, FINTERPFLAG
    ]
    value = 0
    for field, width in fields:
        value = value << width | field
    return value.to_bytes(4, "big")


def draw(width, height, rng, calm):
    """A picture of three planes, each rows of samples: a gradient with a ripple, rectangles at the
    extremes, a block-aligned checkerboard and a patch of noise, so DC steps, edges and dense AC. A
    calm one has the gradient alone, whose small levels let a picture's escape sizes stay small."""
    planes = []
    chroma = ((width + 1) // 2, (height + 1) // 2)
    for plane, (w, h) in enumerate([(width, height), chroma, chroma]):
        base = rng.uniform(40, 200)
        slope_x, slope_y = rng.uniform(-2, 2), rng.uniform(-2, 2)
        ripple, fx, fy = rng.uniform(0, 40), rng.uniform(0.05, 0.6), rng.uniform(0.05, 0.6)
        rows = [[base + slope_x * x + slope_y * y + ripple * math.sin(fx * x) * math.cos(fy * y)
                 for x in range(w)] for y in range(h)]
        if calm:
            planes.append([[min(255, max(0, round(v))) for v in row] for row in rows])
            continue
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


def forward(block):
    """The coefficients the inverse transform turns back into `block` (ST 421 §8.1.3.10), as reals."""
    product = [[sum(T8[i][k] * block[k][j] for k in range(8)) for j in range(8)] for i in range(8)]
    return [[1024 * sum(product[i][j] * T8[c][j] for j in range(8)) / (NORMS[i] * NORMS[c])
             for c in range(8)] for i in range(8)]


class Picture:
    """One I-picture's choices, and the decoder's prediction state as the encoder keeps it."""

    def __init__(self, codes, sequence, pqindex, rng, index):
        self.codes, self.rng = codes, rng
        _, self.width, self.height, _, quantizer, extended_mv, interpolation, _ = sequence
        self.columns, self.rows = (self.width + 15) // 16, (self.height + 15) // 16
        self.pqindex = pqindex
        self.pquant = codes.implicit[pqindex] if quantizer == 0 else pqindex
        self.halfqp = pqindex <= 8 and rng.random() < 0.5
        self.explicit = quantizer == 1
        self.uniform = {0: pqindex <= 8, 1: rng.random() < 0.5, 2: False, 3: True}[quantizer]
        self.extended_mv, self.interpolation = extended_mv, interpolation
        self.luma_set, self.chroma_set = index % 3, (index // 3 + 2 * index) % 3
        self.high_dc = rng.random() < 0.5
        self.ac_rate = rng.choice([0.0, 0.5, 1.0])
        self.escape_rate = rng.choice([0.0, 0.15, 0.4])
        self.dc_escape_rate = rng.choice([0.0, 0.1])
        q = self.pquant
        self.dc_step = 2 * q if q <= 2 else 8 if q <= 4 else q // 2 + 6
        self.double_quant = 2 * q + int(self.halfqp)
        self.scale = 0 if self.uniform else q
        # ESCLVLSZ's table: the conservative one below PQUANT 8, which reaches 11 bits.
        self.level_limit = 11 if q < 8 else 8
        self.used = {"modes": [0, 0, 0, 0], "dc escapes": 0, "AC prediction": 0,
                     "sets": {SETS[self.luma_set_index(True)], SETS[self.luma_set_index(False)]},
                     "DC": "high" if self.high_dc else "low", "uniform": self.uniform}

    def luma_set_index(self, intra):
        family = [3 if self.pqindex <= 8 else 1, 0, 2][self.luma_set if intra else self.chroma_set]
        return 2 * family + (0 if intra else 1)

    def quantize(self, block):
        """The block's DC and AC levels (row × 8 + column), dequantizing within 12 bits."""
        coefficients = forward(block)
        dc = round(coefficients[0][0] / self.dc_step)
        levels = [0] * 64
        largest = (2047 - self.scale) // self.double_quant
        for position in range(1, 64):
            value = coefficients[position // 8][position % 8]
            size = max(0.0, abs(value) - self.scale) / self.double_quant
            level = min(largest, int(size + self.rng.choice([0.5, 0.3])))
            levels[position] = -level if value < 0 else level
        return dc, levels

    def encode(self, planes):
        width16, height16 = 16 * self.columns, 16 * self.rows
        luma = padded(planes[0], width16, height16)
        chroma = [padded(p, width16 // 2, height16 // 2) for p in planes[1:]]
        self.state = {
            "luma": ({}, {}, {}),  # DC, first row and column, coded flag, by (x, y)
            "cb": ({}, {}, {}),
            "cr": ({}, {}, {}),
        }
        macroblocks = []
        for row in range(self.rows):
            for column in range(self.columns):
                macroblocks.append(self.plan_macroblock(luma, chroma, row, column))
        return self.write(macroblocks)

    def predict_dc(self, store, x, y):
        dc, _, _ = store
        absent = (1024 + self.dc_step // 2) // self.dc_step
        top = dc.get((x, y - 1), absent)
        left = dc.get((x - 1, y), absent)
        top_left = dc.get((x - 1, y - 1), absent) if y > 0 and x > 0 else absent
        from_left = abs(top_left - top) <= abs(top_left - left)
        return (left if from_left else top), from_left

    def plan_block(self, store, samples, x, y):
        dc_store, ac_store, _ = store
        block = [samples[8 * y + r][8 * x:8 * x + 8] for r in range(8)]
        dc, levels = self.quantize(block)
        predicted, from_left = self.predict_dc(store, x, y)
        dc_store[(x, y)] = dc
        with_prediction = levels[:]
        neighbour = ac_store.get((x - 1, y) if from_left else (x, y - 1))
        if neighbour is not None:
            if from_left:
                for r in range(1, 8):
                    with_prediction[8 * r] -= neighbour[1][r - 1]
            else:
                for c in range(1, 8):
                    with_prediction[c] -= neighbour[0][c - 1]
        ac_store[(x, y)] = (levels[1:8], [levels[8 * r] for r in range(1, 8)])
        return {"dc": dc - predicted, "from_left": from_left, "plain": levels,
                "predicted": with_prediction}

    def plan_macroblock(self, luma, chroma, row, column):
        blocks = []
        for k in range(4):
            x, y = 2 * column + (k & 1), 2 * row + (k >> 1)
            blocks.append(("luma", x, y, self.plan_block(self.state["luma"], luma, x, y)))
        for name, plane in zip(["cb", "cr"], chroma):
            blocks.append((name, column, row, self.plan_block(self.state[name], plane, column, row)))
        limit = (1 << self.level_limit) - 1
        prediction = self.rng.random() < self.ac_rate and all(
            abs(v) <= limit for _, _, _, b in blocks for v in b["predicted"])
        pattern = 0
        planned = []
        for k, (name, x, y, block) in enumerate(blocks):
            levels = block["predicted"] if prediction else block["plain"]
            coded = any(levels[1:])
            scan = self.codes.scans[0 if not prediction else 2 if block["from_left"] else 1]
            events = []
            run = 0
            for position in range(1, 64):
                level = levels[scan[position]]
                if level == 0:
                    run += 1
                    continue
                events.append([run, level])
                run = 0
            bit = int(coded)
            if k < 4:
                flags = self.state["luma"][2]
                left, top_left, top = (flags.get((x - 1, y), 0), flags.get((x - 1, y - 1), 0),
                                       flags.get((x, y - 1), 0))
                bit ^= left if top_left == top else top
                flags[(x, y)] = int(coded)
            pattern |= bit << (5 - k)
            planned.append((name, block["dc"], events))
        self.used["AC prediction"] += int(prediction)
        return pattern, prediction, planned

    def choose_mode(self, ac, last, run, level, level_size, run_size):
        """How one run-level pair is written: 0 plainly, or escape mode 1, 2 or 3 (Figure 41). Mode 3
        is a choice only for a pair that fits the picture's sizes so far, and the answer for one that
        nothing else can carry."""
        size = abs(level)
        options = []
        if (last, run, size) in ac["pairs"]:
            options.append(0)
        deltas = ac["deltaLevel"][last]
        if run < len(deltas) and (last, run, size - deltas[run]) in ac["pairs"] and size - deltas[run] > 0:
            options.append(1)
        deltas = ac["deltaRun"][last]
        if size < len(deltas) and (last, run - deltas[size] - 1, size) in ac["pairs"]:
            options.append(2)
        if not options or (size < 1 << level_size and run < 1 << run_size):
            if size >= 1 << self.level_limit:
                raise ValueError(f"a level of {level} at PQUANT {self.pquant}")
            options.append(3)
        if options[0] == 0 and (len(options) == 1 or self.rng.random() >= self.escape_rate):
            return 0
        return self.rng.choice([o for o in options if o != 0] or options)

    def write(self, macroblocks):
        # First the modes, so the picture's ESCLVLSZ and ESCRUNSZ fit every mode-3 pair: sizes drawn
        # at random, grown for a pair only mode 3 can carry.
        level_size = self.rng.randint(1, 11) if self.pquant < 8 else self.rng.randint(2, 8)
        run_size = self.rng.randint(3, 6)
        for _, _, planned in macroblocks:
            for k, (name, _, events) in enumerate(planned):
                ac = self.codes.sets[self.luma_set_index(k < 4)]
                for e, event in enumerate(events):
                    mode = self.choose_mode(ac, e == len(events) - 1, *event, level_size, run_size)
                    event.append(mode)
                    if mode == 3:
                        level_size = max(level_size, abs(event[1]).bit_length())
                        run_size = max(run_size, event[0].bit_length())
        bits = Bits()
        if self.interpolation:
            bits.put(self.rng.randrange(2), 1)  # INTERPFRM
        bits.put(self.rng.randrange(4), 2)  # FRMCNT
        bits.put(0, 1)  # PTYPE: I, with no B-pictures in the sequence (Table 33)
        bits.put(self.rng.randrange(128), 7)  # BF
        bits.put(self.pqindex, 5)
        if self.pqindex <= 8:
            bits.put(int(self.halfqp), 1)
        if self.explicit:
            bits.put(int(self.uniform), 1)  # PQUANTIZER
        if self.extended_mv:
            # MVRANGE (Table 37): 0b, 10b, 110b or 111b.
            bits.put(*self.rng.choice([(0, 1), (2, 2), (6, 3), (7, 3)]))
        for index in [self.chroma_set, self.luma_set]:  # TRANSACFRM, TRANSACFRM2 (Table 39)
            bits.put([0, 2, 3][index], [1, 2, 2][index])
        bits.put(int(self.high_dc), 1)  # TRANSDCTAB
        first_mode3 = True
        for pattern, prediction, planned in macroblocks:
            bits.put(*self.codes.pattern[pattern])  # CBPCY
            bits.put(int(prediction), 1)
            for k, (name, difference, events) in enumerate(planned):
                self.write_dc(bits, k < 4, difference)
                if not events:
                    continue
                ac = self.codes.sets[self.luma_set_index(k < 4)]
                for e, (run, level, mode) in enumerate(events):
                    last = e == len(events) - 1
                    first_mode3 = self.write_pair(bits, ac, last, run, level, mode, first_mode3,
                                                  level_size, run_size)
        self.used["level size"], self.used["run size"] = level_size, run_size
        return bits.data()

    def write_dc(self, bits, luma, difference):
        code = self.codes.dc[(2 if self.high_dc else 0) + (0 if luma else 1)]
        size, q = abs(difference), self.pquant
        if size == 0:
            bits.put(*code[0])
            return
        escape_bits = 10 if q == 1 else 9 if q == 2 else 8
        if q == 1:
            symbol, extra, extra_bits = (size + 3) // 4, (size + 3) % 4, 2
        elif q == 2:
            symbol, extra, extra_bits = (size + 1) // 2, (size + 1) % 2, 1
        else:
            symbol, extra, extra_bits = size, 0, 0
        if symbol >= 119 or self.rng.random() < self.dc_escape_rate:
            if size >= 1 << escape_bits:
                raise ValueError(f"a DC difference of {difference} at PQUANT {q}")
            bits.put(*code[119])
            bits.put(size, escape_bits)
            self.used["dc escapes"] += 1
        else:
            bits.put(*code[symbol])
            bits.put(extra, extra_bits)
        bits.put(int(difference < 0), 1)

    def write_pair(self, bits, ac, last, run, level, mode, first_mode3, level_size, run_size):
        size, sign = abs(level), int(level < 0)
        self.used["modes"][mode] += 1
        if mode == 0:
            bits.put(*ac["codes"][ac["pairs"][(last, run, size)]])
            bits.put(sign, 1)
            return first_mode3
        bits.put(*ac["codes"][ac["escape"]])
        if mode == 1:
            bits.put(1, 1)
            bits.put(*ac["codes"][ac["pairs"][(last, run, size - ac["deltaLevel"][last][run])]])
            bits.put(sign, 1)
        elif mode == 2:
            bits.put(1, 2)
            bits.put(*ac["codes"][ac["pairs"][(last, run - ac["deltaRun"][last][size] - 1, size)]])
            bits.put(sign, 1)
        else:
            bits.put(0, 2)
            bits.put(int(last), 1)
            if first_mode3:
                if self.pquant < 8:  # Table 59
                    if level_size < 8:
                        bits.put(level_size, 3)
                    else:
                        bits.put(0, 3)
                        bits.put(level_size - 8, 2)
                else:  # Table 60
                    zeros = level_size - 2
                    if zeros < 6:
                        bits.put(1, zeros + 1)
                    else:
                        bits.put(0, 6)
                bits.put(run_size - 3, 2)  # ESCRUNSZ
            bits.put(run, run_size)
            bits.put(sign, 1)
            bits.put(size, level_size)
        return first_mode3 and mode != 3


def rcv(structure, width, height, frames):
    """An RCV file (ST 421 Annex L): the sequence layer, then each frame as a key frame 40 ms on."""
    data = struct.pack("<I", 0xC5 << 24 | len(frames)) + struct.pack("<I", 4) + structure
    data += struct.pack("<III", height, width, 0xC) + struct.pack("<III", 0, 0, 0xFFFFFFFF)
    for index, frame in enumerate(frames):
        data += struct.pack("<II", 1 << 31 | len(frame), 40 * index) + frame
    return data


def psnr(ours, theirs):
    error = sum((a - b) ** 2 for a, b in zip(ours, theirs)) / len(ours)
    return 99.0 if error == 0 else 10 * math.log10(255 * 255 / error)


def main():
    if not os.path.isdir(SOURCES):
        sys.exit("run from the repository's root")
    codes = Codes(tables())
    os.makedirs(OUT, exist_ok=True)
    reached = {"sets": set(), "level sizes": set(), "run sizes": set(), "PQUANT": set(), "DC": set(),
               "uniform": set(), "modes": [0, 0, 0, 0], "dc escapes": 0}
    for name, sequence in FIXTURES.items():
        profile, width, height, loop_filter, quantizer, extended_mv, interpolation, steps = sequence
        rng = random.Random(name)
        drawn, frames, used = [], [], []
        for index, pqindex in enumerate(steps):
            planes = draw(width, height, rng, calm=index % 4 == 3)
            picture = Picture(codes, sequence, pqindex, rng, index)
            frames.append(picture.encode(planes))
            drawn.append(planes)
            used.append(picture.used)
            reached["sets"] |= picture.used["sets"]
            reached["PQUANT"].add(picture.pquant)
            reached["DC"].add(picture.used["DC"])
            reached["uniform"].add(picture.uniform)
            reached["dc escapes"] += picture.used["dc escapes"]
            reached["modes"] = [a + b for a, b in zip(reached["modes"], picture.used["modes"])]
            if picture.used["modes"][3]:
                table = 59 if picture.pquant < 8 else 60
                reached["level sizes"].add((table, picture.used["level size"]))
                reached["run sizes"].add(picture.used["run size"])
        stream = rcv(structure_c(profile, loop_filter, quantizer, extended_mv, interpolation),
                     width, height, frames)
        path = os.path.join(OUT, f"{name}.rcv")
        with open(path, "wb") as out:
            out.write(stream)
        decoded = subprocess.run(
            ["ffmpeg", "-nostdin", "-loglevel", "error", "-threads", "1", "-f", "vc1test", "-i", path,
             "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-"],
            capture_output=True, check=True)
        if decoded.stderr:
            sys.exit(f"{name}: FFmpeg said {decoded.stderr.decode(errors='replace')}")
        chroma = ((width + 1) // 2) * ((height + 1) // 2)
        picture_size = width * height + 2 * chroma
        if len(decoded.stdout) != picture_size * len(steps):
            sys.exit(f"{name}: FFmpeg gave {len(decoded.stdout) / picture_size} pictures")
        for index, planes in enumerate(drawn):
            theirs = decoded.stdout[index * picture_size:(index + 1) * picture_size]
            luma = [v for row in planes[0] for v in row]
            quality = psnr(luma, theirs[:width * height])
            print(f"{name} {index}: PQINDEX {steps[index]}, {quality:.1f} dB, {used[index]}")
            if quality < 14:
                sys.exit(f"{name} {index}: FFmpeg's picture is not the one drawn")
        compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
        with open(os.path.join(OUT, f"{name}.yuv.deflate"), "wb") as out:
            out.write(compressor.compress(decoded.stdout) + compressor.flush())
        print(f"{name}: {len(stream)} bytes of stream, {len(steps)} pictures")
    for key, value in reached.items():
        print(f"reached {key}: {sorted(value) if isinstance(value, set) else value}")


if __name__ == "__main__":
    main()
