#!/usr/bin/env python3
"""Writes the VC-1 decoder's test fixtures (PLAN.md §M44 ▸ Slices 3 to 5).

FFmpeg has no VC-1 encoder, so this script is one: a small encoder of simple- and main-profile I-, P-,
B- and BI-pictures, written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Tests), over pictures it draws
itself. Each fixture is an RCV file (ST 421 Annex L), which FFmpeg's `vc1test` demuxer reads, and the
pictures FFmpeg's decoder makes of it, as raw 4:2:0 compressed with DEFLATE (no zlib header), which
`NSData.decompressed(using: .zlib)` reads. Run from the repository's root:

    python3 -I scripts/generate_vc1_fixtures.py [fixture name ...]

Names write those fixtures alone; with none it writes them all.

The encoder reads its codes from the decoder's own tables (`DirnexCore/Sources/VC1Video`), whose
numbers are FFmpeg's (NOTICE). It does not have to be right about anything but the syntax: the test
holds the decoder to what FFmpeg makes of the same bits, and this script checks that FFmpeg reads
every picture without an error and that what it makes is close to the picture drawn, which a stream
FFmpeg read differently from the encoder's intent would not be. A P- or B-picture is predicted from
FFmpeg's own pictures of the anchors, so the encoder's references are the decoder's. Where no loop
filter runs, a B-picture's macroblocks with no residual must also equal FFmpeg's picture exactly, or
the script stops.

The encoder chooses at random, from a seed per fixture, among the codings the standard allows, so the
fixtures reach what the WMV sample on this Mac does not (PLAN.md §M44 ▸ Slices 3 and 4). In
I-pictures: PQUANT 1 and from 8 up, the explicit, uniform and non-uniform quantizers, all eight coding
sets, both DC tables, the DC escape, all three AC escape modes with both ends of each level-size
table, the simple profile, the loop filter off, and sizes of no whole macroblocks. In P-pictures: all
four motion modes, every bitplane coding, the four vector ranges, every transform type at the frame,
macroblock and block levels, escaped vector differences, HYBRIDPRED, four-vector macroblocks with
intra blocks, skipped macroblocks of both kinds, and a picture one macroblock wide. And Slice 5's
tools (docs/VC1-VIDEO.md ▸ Main-profile tools): overlap smoothing, every VOPDQUANT profile and edge
with MQDIFF and ABSMQ under DQUANT 1 and DQUANT 2, range reduction, intensity compensation, and B-
and BI-pictures: every BFRACTION, both B modes, every bitplane coding for DIRECTMB and SKIPMB, and
direct, forward, backward, interpolated and intra macroblocks, skipped and not. It prints what each
picture reached.

It keeps clear of what FFmpeg 9.1 on this Mac decodes otherwise than ST 421 (docs/VC1-VIDEO.md ▸
Tests and ▸ Main-profile tools): an inter residual past 9 bits; a four-vector macroblock with inter
chroma in a picture 32 samples wide or less; range reduction under the loop filter, after a
range-reduced P-picture, or in a P-picture with intra blocks; DQUANT 2, whose pictures FFmpeg
decodes from the stream's twin under DQUANT 1 with all four edges; and in B-pictures, an anchor's
vector that Figure 68 would pull back, an odd backward chroma vector under FASTUVMC in a direct or
interpolated macroblock, and range reduction (docs/VC1-VIDEO.md ▸ B-pictures). The pictures depend on
the FFmpeg that decodes them: 9.1 wrote the checked-in ones.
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

# Each P fixture (PLAN.md §M44 ▸ Slice 4): profile, size, loop filter, QUANTIZER, EXTENDED_MV,
# FINTERPFLAG, VSTRANSFORM, FASTUVMC, and each picture's kind (I, or a P-picture's MVMODE) and
# PQINDEX. What the WMV sample on this Mac never asks for is the point: the half-sample bicubic mode,
# vector ranges past the first, FASTUVMC, frame and block transforms other than 8×8, PQUANT past 8,
# the non-uniform quantizer, raw bitplanes, VSTRANSFORM off, the simple profile, sizes of no whole
# macroblocks and a picture one macroblock wide.
PFIXTURES = {
    # Every MVMODE, both MVMODE tables (PQUANT to 12 and past it), every TTMB table.
    "p-main-modes": ("main", 96, 64, True, 0, True, True, True, True,
                     [("I", 3), ("mixed", 2), ("1mv", 5), ("half", 8), ("bilinear", 14), ("mixed", 18),
                      ("1mv", 24), ("half", 31)]),
    # 41 × 23 under the explicit quantizer, without FASTUVMC: vectors that reach past the edge.
    "p-main-odd": ("main", 41, 23, True, 1, True, False, True, False,
                   [("I", 4), ("mixed", 1), ("mixed", 3), ("bilinear", 7), ("half", 10), ("1mv", 13),
                    ("mixed", 20), ("mixed", 26)]),
    # The simple profile: no loop filter, no extended vectors, and an I-picture mid-stream, after
    # which the rounding starts over.
    "p-simple": ("simple", 50, 38, False, 3, False, False, True, True,
                 [("I", 2), ("1mv", 1), ("half", 5), ("bilinear", 9), ("I", 16), ("1mv", 24),
                  ("half", 31), ("bilinear", 8)]),
    # The non-uniform quantizer, whose level 0 still counts, and VSTRANSFORM off.
    "p-main-nonuniform": ("main", 64, 48, True, 2, False, False, False, True,
                          [("I", 6), ("mixed", 1), ("mixed", 2), ("1mv", 3), ("mixed", 6), ("half", 9),
                           ("mixed", 12), ("bilinear", 30)]),
    # RANGEREDFRM on and off after I- and P-pictures, where FFmpeg can say (§8.3.4.11, and
    # docs/VC1-VIDEO.md ▸ Range reduction): no loop filter, no intra block in a range-reduced
    # P-picture, and an I-picture after one.
    "p-main-range": ("main", 64, 48, False, 0, True, False, True, False,
                     [("I", 5, {"rr": 1}), ("1mv", 4, {"rr": 1, "intra": 0.0}), ("I", 9, {"rr": 0}),
                      ("half", 12, {"rr": 0}), ("mixed", 6, {"rr": 1, "intra": 0.0, "ic": (20, 60)}), ("I", 3, {"rr": 1}),
                      ("bilinear", 7, {"rr": 0}), ("1mv", 10, {"rr": 1, "intra": 0.0})], {"rangered": True}),
    # Intensity compensation (§8.3.8) under every MVMODE2, LUMSCALE 0 and LUMSHIFT past 31 among them.
    "p-main-intensity": ("main", 64, 48, True, 0, True, True, True, True,
                         [("I", 4), ("1mv", 3, {"ic": (40, 5)}), ("mixed", 6, {"ic": (20, 60)}),
                          ("half", 14, {"ic": (0, 10)}), ("bilinear", 9, {"ic": (63, 33)}),
                          ("mixed", 20, {"ic": (0, 40)}), ("1mv", 2), ("half", 5, {"ic": (31, 0)})]),
    # Overlap smoothing (§8.5.1): I-pictures from PQUANT 9 and below it, and P-pictures thick with
    # intra macroblocks and intra blocks of four-vector ones, at PQUANT 9 and up and below.
    "p-main-overlap": ("main", 64, 48, True, 0, True, False, True, True,
                       [("I", 14), ("mixed", 16, {"intra": 0.5}), ("1mv", 20, {"intra": 0.6}), ("I", 6),
                        ("mixed", 8, {"intra": 0.5}), ("half", 25, {"intra": 0.4}),
                        ("mixed", 31, {"intra": 0.6}), ("I", 12)], {"overlap": True}),
    # The simple profile, no loop filter, the uniform quantizer and 50 × 38, under overlap smoothing.
    "p-simple-overlap": ("simple", 50, 38, False, 3, False, False, True, True,
                         [("I", 9), ("1mv", 12, {"intra": 0.5}), ("half", 20, {"intra": 0.6}),
                          ("bilinear", 5, {"intra": 0.5}), ("1mv", 31, {"intra": 0.4}), ("I", 24),
                          ("half", 10, {"intra": 0.7}), ("1mv", 9, {"intra": 0.5})], {"overlap": True}),
    # DQUANT 1 (§7.1.1.31): every DQPROFILE, each edge, DQBILEVEL both ways, PQDIFF and ABSPQ, MQDIFF
    # and ABSMQ, with HALFQP and the non-uniform quantizer, and intra blocks to rescale predictors for.
    "p-main-dquant": ("main", 64, 48, True, 0, True, True, True, True,
                      [("I", 4), ("mixed", 3, {"dq": ("all", 0), "intra": 0.5}),
                       ("1mv", 7, {"dq": ("all", 1, 2, 0), "intra": 0.5}),
                       ("mixed", 12, {"dq": ("four", 7, 30), "intra": 0.3}),
                       ("half", 5, {"dq": ("double", 1, 0, 0), "intra": 0.4}),
                       ("mixed", 20, {"dq": ("single", 3, 4, 0), "intra": 0.4}),
                       ("bilinear", 11, {"dq": ("off",), "intra": 0.3}),
                       ("mixed", 9, {"dq": ("all", 0), "intra": 0.6})], {"dquant": 1}),
    # The other edges of DQUANT 1 at 77 × 59, where the right and bottom macroblocks are partly
    # outside the picture, under the explicit quantizer, and every macroblock's MQDIFF with no intra
    # blocks.
    "p-main-dquant-edges": ("main", 77, 59, True, 1, True, False, True, False,
                            [("I", 8), ("mixed", 6, {"dq": ("single", 0, 3, 0), "intra": 0.5}),
                             ("1mv", 14, {"dq": ("single", 1, 7, 2), "intra": 0.5}),
                             ("half", 3, {"dq": ("single", 2, 0, 0), "intra": 0.4}),
                             ("mixed", 25, {"dq": ("double", 0, 7, 31), "intra": 0.5}), ("I", 20),
                             ("bilinear", 8, {"dq": ("double", 2, 5, 0), "intra": 0.5}),
                             ("mixed", 4, {"dq": ("double", 3, 1, 0), "intra": 0.6}),
                             ("1mv", 7, {"dq": ("all", 1, 7, 7), "intra": 0.5}),
                             # No intra blocks, so four-vector macroblocks with nothing coded, which
                             # read no MQDIFF.
                             ("mixed", 10, {"dq": ("all", 0), "intra": 0.0}),
                             ("mixed", 5, {"dq": ("all", 1, 3, 0), "intra": 0.0})], {"dquant": 1}),
    # DQUANT 2: the four edges at ALTPQUANT, from PQDIFF or ABSPQ, with HALFQP inside them.
    "p-main-dquant2": ("main", 50, 38, True, 0, True, True, True, True,
                       [("I", 6), ("mixed", 6, {"dq": (3, 0), "intra": 0.5}),
                        ("1mv", 14, {"dq": (7, 2), "intra": 0.5}), ("half", 3, {"dq": (0, 0), "intra": 0.4}),
                        ("mixed", 25, {"dq": (7, 31), "intra": 0.5}), ("I", 20),
                        ("bilinear", 8, {"dq": (5, 0), "intra": 0.5}), ("mixed", 1, {"dq": (6, 0), "intra": 0.6})],
                       {"dquant": 2}),
    # One macroblock wide, so one vector has no B, and a one-vector macroblock under a four-vector one
    # takes A from its block 2 alone.
    "p-main-narrow": ("main", 12, 40, True, 0, True, False, True, False,
                      [("I", 5), ("mixed", 3), ("half", 5), ("mixed", 7), ("bilinear", 10), ("mixed", 4),
                       ("1mv", 16), ("mixed", 8)]),
}

# Each B fixture: a P fixture's fields, its plan in the order the pictures are coded, and the
# sequence's tools, MAXBFRAMES among them (encode_b_fixture). A B-picture names its MVMODE and its
# BFRACTION, an index into BFRACTIONS; the five reach all 21.
def B(mode, pqindex, fraction, **tools):
    return "B", pqindex, dict(tools, mode=mode, fraction=fraction)


BFIXTURES = {
    # Both MVMODEs at PQUANT 1 to 31, two and three B-pictures between anchors, an anchor of four-vector
    # macroblocks, the vector ranges, INTERPFRM, and a B-picture before an I-picture, whose direct mode
    # takes no vectors.
    "b-main-modes": ("main", 96, 64, True, 0, True, True, True, True,
                     [("I", 5), ("1mv", 4), B("1mv", 4, 0), B("1mv", 6, 1), ("mixed", 6), B("bilinear", 8, 2),
                      B("1mv", 10, 3), B("1mv", 14, 4), ("half", 12), B("bilinear", 18, 5), ("bilinear", 9),
                      B("1mv", 24, 6), ("I", 8), B("bilinear", 31, 7), ("1mv", 3), B("1mv", 2, 0)],
                     {"maxb": 3}),
    # 77 × 59 under the explicit quantizer, no loop filter and no FASTUVMC, with intensity compensation
    # in two anchors, which remaps the forward reference of the B-pictures after them too.
    "b-main-odd": ("main", 77, 59, False, 1, True, False, True, False,
                   [("I", 4), ("mixed", 3), B("1mv", 3, 8), B("bilinear", 5, 9), ("1mv", 6, {"ic": (40, 5)}),
                    B("1mv", 7, 10), ("half", 9), B("bilinear", 10, 11), B("1mv", 12, 12),
                    ("mixed", 14, {"ic": (36, 10)}), B("1mv", 16, 13), ("bilinear", 20), B("bilinear", 22, 14),
                    B("1mv", 26, 0)],
                   {"maxb": 2}),
    # DQUANT 1 in B-pictures: every DQPROFILE, DQBILEVEL both ways, PQDIFF and ABSPQ, MQDIFF and
    # ABSMQ, with intra macroblocks to rescale predictors for, some with nothing coded, whose MQDIFF
    # comes before ACPRED.
    "b-main-dquant": ("main", 64, 48, True, 0, True, True, True, True,
                      [("I", 4), ("1mv", 3, {"dq": ("all", 0)}), B("1mv", 4, 15, dq=("all", 0), intra=0.4),
                       ("mixed", 7, {"dq": ("four", 7, 30)}), B("bilinear", 7, 16, dq=("all", 1, 2, 0), intra=0.4),
                       ("half", 12, {"dq": ("off",)}), B("1mv", 12, 17, dq=("four", 7, 30), intra=0.3),
                       ("1mv", 5, {"dq": ("double", 1, 0, 0)}), B("1mv", 5, 18, dq=("double", 2, 0, 0), intra=0.4),
                       ("bilinear", 20, {"dq": ("single", 3, 4, 0)}),
                       B("bilinear", 20, 19, dq=("single", 0, 3, 0), intra=0.4), ("1mv", 9, {"dq": ("off",)}),
                       B("1mv", 9, 20, dq=("off",), intra=0.3), B("1mv", 11, 1, dq=("all", 1, 7, 7), intra=0.5),
                       ("1mv", 14, {"dq": ("all", 0)}), B("1mv", 31, 2, dq=("all", 0), intra=0.9)],
                      {"maxb": 1, "dquant": 1}),
    # BI-pictures under overlap smoothing, from PQUANT 9 and below it, and B-pictures thick with intra
    # macroblocks, which are not smoothed; RANGERED, with every RANGEREDFRM 0; MAXBFRAMES 7.
    "b-main-bi": ("main", 64, 48, True, 0, False, False, True, True,
                  [("I", 12), ("1mv", 10), ("BI", 14), B("1mv", 10, 2, intra=0.5), ("BI", 6), ("half", 16),
                   B("bilinear", 18, 4, intra=0.5), ("BI", 20), ("mixed", 9), B("1mv", 9, 6, intra=0.6),
                   B("bilinear", 25, 9, intra=0.4), ("I", 24), ("BI", 31), B("1mv", 11, 12), ("1mv", 4),
                   B("1mv", 4, 16, intra=0.5)],
                  {"maxb": 7, "overlap": True, "rangered": True}),
    # One macroblock wide, so a B-picture's vectors are predicted from the macroblock above alone, under
    # the non-uniform quantizer with VSTRANSFORM off and no loop filter.
    "b-main-narrow": ("main", 16, 48, False, 2, False, False, False, False,
                      [("I", 6), ("1mv", 3), B("1mv", 3, 3), ("half", 6), B("bilinear", 6, 7), ("mixed", 9),
                       B("1mv", 12, 11), ("bilinear", 14), B("bilinear", 20, 15), ("1mv", 8), B("1mv", 8, 19)],
                      {"maxb": 1}),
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
        self.vector = [list(zip(t[f"motionVector{i}Codes"], t[f"motionVector{i}Lengths"])) for i in range(4)]
        self.inter_pattern = [list(zip(t[f"interPattern{i}Codes"], t[f"interPattern{i}Lengths"]))
                              for i in range(4)]
        self.mb_transform = [list(zip(t[f"macroblockTransform{i}Codes"], t[f"macroblockTransform{i}Lengths"]))
                             for i in range(3)]
        self.block_transform = [list(zip(t[f"blockTransform{i}Codes"], t[f"blockTransform{i}Lengths"]))
                                for i in range(3)]
        self.subblock = [list(zip(t[f"subblockPattern{i}Codes"], t[f"subblockPattern{i}Lengths"]))
                         for i in range(3)]
        self.normal6 = list(zip(t["normal6Codes"], t["normal6Lengths"]))
        self.inter_scans = [t["interScan8x8"], t["interScan8x4"], t["interScan4x8"], t["interScan4x4"]]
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


def structure_c(profile, loop_filter, quantizer, extended_mv, interpolation, vstransform=True, fastuvmc=True,
                dquant=0, overlap=False, rangered=False, maximum_b=0):
    """STRUCT_C (ST 421 Annex J.2, Table 263) for a sequence without the tools the decoder refuses."""
    fields = [
        (0 if profile == "simple" else 4, 4),  # PROFILE
        (7, 3), (31, 5),  # FRMRTQ_POSTPROC, BITRTQ_POSTPROC
        (int(loop_filter), 1), (0, 1),  # LOOPFILTER, reserved
        (0, 1), (1, 1),  # MULTIRES, reserved
        (int(fastuvmc), 1), (int(extended_mv), 1),  # FASTUVMC, EXTENDED_MV
        (dquant, 2), (int(vstransform), 1), (0, 1),  # DQUANT, VSTRANSFORM, reserved
        (int(overlap), 1), (0, 1), (int(rangered), 1),  # OVERLAP, SYNCMARKER, RANGERED
        (maximum_b, 3), (quantizer, 2), (int(interpolation), 1), (1, 1),  # MAXBFRAMES, QUANTIZER, FINTERPFLAG
    ]
    value = 0
    for field, width in fields:
        value = value << width | field
    return value.to_bytes(4, "big")


# DQScale (ST 421 Table 74): 2^18 over the index, rounded.
DQSCALE = [0] + [int(2 ** 18 / i + 0.5) for i in range(1, 64)]


def rescale(value, step, current):
    """A predictor's coefficient at quantizer step `step` for a block at step `current` (§8.1.3.9)."""
    return value if step == current else (value * step * DQSCALE[current] + 0x20000) >> 18


def dc_step(quant):
    """DCStepSize (§8.1.3.3) for MQUANT `quant`."""
    return 2 * quant if quant <= 2 else 8 if quant <= 4 else quant // 2 + 6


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

    def __init__(self, codes, sequence, pqindex, rng, index, tools=None):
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
        # Slice 5's tools (docs/VC1-VIDEO.md ▸ Main-profile tools): RANGERED and this picture's
        # RANGEREDFRM, overlap smoothing, which is on from PQUANT 9, and DQUANT.
        tools = tools or {}
        self.rangered, self.range_reduced = tools.get("rangered", False), tools.get("rr", 0)
        self.overlapped = tools.get("overlap", False) and self.pquant >= 9
        self.dquant = tools.get("dquant", 0)
        # MAXBFRAMES, which gives PTYPE its second bit, and whether this I-picture is a BI-picture.
        self.maximum_b, self.bi = tools.get("maxb", 0), tools.get("bi", False)
        # ESCLVLSZ's table: the conservative one below PQUANT 8, or where the quantizer may vary in
        # the picture, which reaches 11 bits.
        self.conservative = self.pquant < 8
        self.quantize_at(self.pquant, derived=False)
        self.used = {"modes": [0, 0, 0, 0], "dc escapes": 0, "AC prediction": 0,
                     "sets": {SETS[self.luma_set_index(True)], SETS[self.luma_set_index(False)]},
                     "DC": "high" if self.high_dc else "low", "uniform": self.uniform}

    def quantize_at(self, quant, derived):
        """Quantizes with MQUANT `quant` from here on: HALFQP is added only to PQUANT itself, never to a
        quantizer VOPDQUANT gives (§8.1.3.8)."""
        q = self.quant = quant
        self.dc_step = dc_step(q)
        self.double_quant = 2 * q + (0 if derived else int(self.halfqp))
        self.scale = 0 if self.uniform else q
        self.level_limit = 11 if self.conservative else 8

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
        # With overlap smoothing the samples carry no 128, so an absent neighbour predicts 0 (Figure 39).
        absent = 0 if self.overlapped else (1024 + self.dc_step // 2) // self.dc_step
        top = dc.get((x, y - 1), absent)
        left = dc.get((x - 1, y), absent)
        top_left = dc.get((x - 1, y - 1), absent) if y > 0 and x > 0 else absent
        from_left = abs(top_left - top) <= abs(top_left - left)
        return (left if from_left else top), from_left

    def plan_block(self, store, samples, x, y):
        dc_store, ac_store, _ = store
        block = [samples[8 * y + r][8 * x:8 * x + 8] for r in range(8)]
        if self.overlapped:  # the decoder adds the 128 after smoothing (§8.5)
            block = [[v - 128 for v in line] for line in block]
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
        level_size = self.rng.randint(1, 11) if self.conservative else self.rng.randint(2, 8)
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
        if self.rangered:
            bits.put(self.range_reduced, 1)  # RANGEREDFRM
        if self.bi:
            bits.put(0, 2)  # PTYPE: B or BI (Table 34)
            bits.put(127, 7)  # BFRACTION 1111111b: BI (Table 40)
        elif self.maximum_b:
            bits.put(1, 2)  # PTYPE: I, with B-pictures in the sequence (Table 34)
        else:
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

    def write_dc(self, bits, luma, difference, quant=None):
        """DCCOEF and what follows it (Figure 37), its extra bits by MQUANT `quant`, PQUANT unless given."""
        code = self.codes.dc[(2 if self.high_dc else 0) + (0 if luma else 1)]
        size, q = abs(difference), quant or self.pquant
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
                if self.conservative:  # Table 59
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


# The 4-point inverse transform's matrix (ST 421 Annex A, Figure 158).
T4 = [[17, 17, 17, 17], [22, 10, -10, -22], [17, -17, -17, 17], [10, -22, 22, -10]]


def forward_part(rows, vertical, horizontal):
    """The coefficients the inverse transform of a part turns back into `rows` (Annex A), as reals:
    `vertical` is the matrix down its columns and `horizontal` along its rows."""
    height, width = len(vertical), len(horizontal)
    norms_v = [sum(t * t for t in row) for row in vertical]
    norms_h = [sum(t * t for t in row) for row in horizontal]
    product = [[sum(vertical[i][k] * rows[k][j] for k in range(height)) for j in range(width)]
               for i in range(height)]
    return [[1024 * sum(product[i][j] * horizontal[c][j] for j in range(width)) / (norms_v[i] * norms_h[c])
             for c in range(width)] for i in range(height)]


def inverse_part(coefficients, vertical, horizontal):
    """A part's residual as a decoder makes it (Annex A): rows, then columns, in integers."""
    height, width = len(vertical), len(horizontal)
    rows = [[(sum(horizontal[k][c] * coefficients[r][k] for k in range(width)) + 4) >> 3 for c in range(width)]
            for r in range(height)]
    return [[(sum(vertical[k][r] * rows[k][c] for k in range(height)) + 64
              + (1 if height == 8 and r >= 4 else 0)) >> 7 for c in range(width)] for r in range(height)]


def wrap(value, limit):
    """`value` wrapped into −limit to limit − 1 (smod, §8.3.5.2)."""
    return ((value + limit) & (2 * limit - 1)) - limit


def median3(a, b, c):
    return max(min(a, b), min(max(a, b), c))


def halve_toward_zero(value):
    return -((-value) // 2) if value < 0 else value // 2


class Plane:
    """A reference plane, macroblock-aligned, a sample outside it the nearest edge sample (§8.3.2)."""

    def __init__(self, rows):
        self.rows, self.height, self.width = rows, len(rows), len(rows[0])

    def at(self, x, y):
        return self.rows[min(max(y, 0), self.height - 1)][min(max(x, 0), self.width - 1)]


def bicubic_taps(fraction, a, b, c, d):
    return {1: -4 * a + 53 * b + 18 * c - 3 * d, 2: -a + 9 * b + 9 * c - d, 3: -3 * a + 18 * b + 53 * c - 4 * d}[fraction]


def predict_luma(plane, x, y, vector, size, bilinear, rnd):
    """The luma prediction of a `size` × `size` block at (x, y) (§8.3.6.5, docs/VC1-VIDEO.md ▸ Motion
    compensation), as rows."""
    left = min(max(x + (vector[0] >> 2), -16), plane.width)
    top = min(max(y + (vector[1] >> 2), -16), plane.height)
    fx, fy = vector[0] & 3, vector[1] & 3

    def at(column, row):
        return plane.at(left + column, top + row)
    clip = lambda v: min(max(v, 0), 255)
    out = [[0] * size for _ in range(size)]
    for row in range(size):
        for column in range(size):
            if bilinear:
                a, b, c, d = at(column, row), at(column + 1, row), at(column, row + 1), at(column + 1, row + 1)
                if fx & 2 and fy & 2:
                    value = (a + b + c + d + 2 - rnd) >> 2
                elif fx & 2:
                    value = (a + b + 1 - rnd) >> 1
                elif fy & 2:
                    value = (a + c + 1 - rnd) >> 1
                else:
                    value = a
            elif fx and fy:
                shift = ((1 if fx == 2 else 5) + (1 if fy == 2 else 5)) >> 1
                first = (1 << (shift - 1)) + rnd - 1
                middle = [(bicubic_taps(fy, *(at(column + k, row + j) for j in range(-1, 3))) + first) >> shift
                          for k in range(-1, 3)]
                value = clip((bicubic_taps(fx, *middle) + 64 - rnd) >> 7)
            elif fy:
                r = 1 - rnd
                total = bicubic_taps(fy, *(at(column, row + j) for j in range(-1, 3)))
                value = clip((total + 8 - r) >> 4 if fy == 2 else (total + 32 - r) >> 6)
            elif fx:
                total = bicubic_taps(fx, *(at(column + j, row) for j in range(-1, 3)))
                value = clip((total + 8 - rnd) >> 4 if fx == 2 else (total + 32 - rnd) >> 6)
            else:
                value = at(column, row)
            out[row][column] = value
    return out


def predict_chroma(plane, x, y, vector, rnd):
    """An 8 × 8 chroma prediction at chroma vector `vector`, bilinear at a quarter sample."""
    left = min(max(x + (vector[0] >> 2), -8), plane.width)
    top = min(max(y + (vector[1] >> 2), -8), plane.height)
    fx, fy = vector[0] & 3, vector[1] & 3
    return [[((4 - fx) * (4 - fy) * plane.at(left + c, top + r) + fx * (4 - fy) * plane.at(left + c + 1, top + r)
              + (4 - fx) * fy * plane.at(left + c, top + r + 1) + fx * fy * plane.at(left + c + 1, top + r + 1)
              + 8 - rnd) >> 4 for c in range(8)] for r in range(8)]


# How a type (TTMB's row of Table 54, TTBLK's) is made from a shape and its coded parts (bit 1 the
# first, bit 0 the second): 8×8, 8×4, 4×8 and 4×4.
SHAPES = ["8x8", "8x4", "4x8", "4x4"]


def transform_type(shape, parts):
    if shape == "8x8":
        return 0
    if shape == "4x4":
        return 7
    return (1 if shape == "8x4" else 4) + {1: 0, 2: 1, 3: 2}[parts]


class PPicture(Picture):
    """One P-picture's choices (docs/VC1-VIDEO.md ▸ P-pictures), and the decoder's state as the encoder
    keeps it: each block's vector, whether it is intra, and its DC and AC predictors. Its syntax is
    planned macroblock by macroblock as a list of operations, then written once the picture's escape
    sizes are known."""

    def __init__(self, codes, sequence, extras, pqindex, mode, rng, index, rounding, tools=None):
        super().__init__(codes, sequence, pqindex, rng, index, tools)
        tools = tools or {}
        self.vstransform, self.fastuvmc = extras
        # Intensity compensation's LUMSCALE and LUMSHIFT, or None.
        self.intensity = tools.get("ic")
        self.choose_vopdquant(tools.get("dq"))
        self.mode, self.rounding = mode, rounding
        self.quarter = mode in ("1mv", "mixed")
        # An anchor a B-picture follows keeps its vectors inside Figure 68's bounds (direct_fit).
        self.anchor = tools.get("anchor", False)
        self.mvrange = rng.randrange(4) if self.extended_mv else 0
        self.kx = self.mvrange + 9 + (self.mvrange >> 1)
        self.ky = self.mvrange + 8
        self.rx, self.ry = 1 << (self.kx - 1), 1 << (self.ky - 1)
        self.mvtab, self.cbptab = rng.randrange(4), rng.randrange(4)
        self.ttmbf = not self.vstransform or rng.random() < 0.3
        self.ttfrm = rng.choice(SHAPES) if self.vstransform else "8x8"
        self.rate = (self.pquant > 4) + (self.pquant > 12)
        self.skip_rate = rng.choice([0.0, 0.2, 0.5])
        self.intra_rate = (tools or {}).get("intra", rng.choice([0.0, 0.1, 0.3]))
        self.four_rate = rng.choice([0.3, 0.6]) if mode == "mixed" else 0.0
        # FFmpeg's four-vector chroma is wrong in a picture this narrow (docs/VC1-VIDEO.md ▸ Tests),
        # so here a four-vector macroblock is never skipped and has three intra blocks: intra chroma.
        self.narrow = self.width <= 32
        self.far_rate = rng.choice([0.05, 0.2])
        self.zero_level_rate = 0.0 if self.uniform else 0.05
        self.used = {"mode": mode, "range": self.mvrange, "TTMBF": self.ttmbf, "macroblocks": {},
                     "rr": self.range_reduced, "ic": self.intensity, "dq": self.dq_profile, "MQUANT": set(),
                     "planes": [], "types": [0] * 8, "MB-level": 0, "escapes": 0, "hybrid": 0,
                     "zero levels": 0, "modes": [0, 0, 0, 0], "dc escapes": 0, "AC prediction": 0,
                     "sets": set(), "DC": "high" if self.high_dc else "low", "uniform": self.uniform}

    def choose_vopdquant(self, spec):
        """VOPDQUANT (Table 24) from `spec`: ("off",), or a profile ("four", "double", "single" or "all")
        with its edge or DQBILEVEL, then PQDIFF and ABSPQ. Sets the operations that write it, ALTPQUANT,
        and whether the quantizer may vary in the picture."""
        self.vopdquant, self.dq_profile, self.edges, self.bilevel, self.altpquant = [], None, 0, False, None
        self.block_quant = {}
        if not self.dquant:
            return
        ops = self.vopdquant
        profile = spec[0] if self.dquant == 1 else "four"
        if self.dquant == 1:
            ops.append(("put", int(profile != "off"), 1))  # DQUANTFRM
            if profile == "off":
                return
            ops.append(("put", ["four", "double", "single", "all"].index(profile), 2))  # DQPROFILE
        rest = spec[1:] if self.dquant == 1 else spec
        if profile in ("double", "single"):
            edge, rest = rest[0], rest[1:]
            ops.append(("put", edge, 2))  # DQDBEDGE or DQSBEDGE (Tables 44 and 45)
            self.edges = [1 << edge, [3, 6, 12, 9][edge]][profile == "double"]
        elif profile == "four":
            self.edges = 15
        else:
            self.bilevel, rest = bool(rest[0]), rest[1:]
            ops.append(("put", int(self.bilevel), 1))  # DQBILEVEL
        if profile != "all" or self.bilevel:
            difference, absolute = rest
            ops.append(("put", difference, 3))  # PQDIFF
            if difference == 7:
                ops.append(("put", absolute, 5))  # ABSPQ
            self.altpquant = absolute if difference == 7 else self.pquant + difference + 1
            assert 1 <= self.altpquant <= 31
        self.dq_profile = (profile,) + tuple(spec[1:] if self.dquant == 1 else spec)
        self.conservative = True
        self.quantize_at(self.pquant, derived=False)

    def macroblock_quant(self, row, column):
        """The macroblock's MQUANT, whether VOPDQUANT gave it, and the MQDIFF and ABSMQ that say so
        (§7.1.3.4): an edge's ALTPQUANT, or under the all-macroblocks profile a choice at random."""
        if self.altpquant is None and not self.bilevel and self.dq_profile is None:
            return self.pquant, False, []
        if self.dq_profile is not None and self.dq_profile[0] == "all":
            if self.bilevel:
                bit = self.rng.randrange(2)
                return (self.altpquant, True, [("put", 1, 1)]) if bit else (self.pquant, False, [("put", 0, 1)])
            difference = self.rng.randrange(8)
            if difference < 7 and self.pquant + difference <= 31:
                return self.pquant + difference, True, [("put", difference, 3)]
            absolute = self.rng.randint(1, 31)
            return absolute, True, [("put", 7, 3), ("put", absolute, 5)]
        on_edge = [column == 0, row == 0, column == self.columns - 1, row == self.rows - 1]
        if any(on_edge[k] and self.edges >> k & 1 for k in range(4)):
            return self.altpquant, True, []
        return self.pquant, False, []

    def set_index(self, intra):
        family = [3 if self.pqindex <= 8 else 1, 0, 2][self.chroma_set]
        return 2 * family + (0 if intra else 1)

    def count(self, what):
        self.used["macroblocks"][what] = self.used["macroblocks"].get(what, 0) + 1

    # The picture.

    def encode_p(self, planes, reference, motion):
        width16, height16 = 16 * self.columns, 16 * self.rows
        self.target = [padded(planes[0], width16, height16)] + [
            padded(p, width16 // 2, height16 // 2) for p in planes[1:]]
        self.reference = [Plane(padded(reference[0], width16, height16))] + [
            Plane(padded(p, width16 // 2, height16 // 2)) for p in reference[1:]]
        self.motion = motion
        self.vectors, self.intra = {}, {}
        # Each macroblock's vector as a B-picture's direct mode buffers it (§8.4.5.4).
        self.direct = {}
        self.dc = {"luma": {}, "cb": {}, "cr": {}}
        self.ac = {"luma": {}, "cb": {}, "cr": {}}
        cols, rows = self.columns, self.rows
        self.four = [[int(self.rng.random() < self.four_rate) for _ in range(cols)] for _ in range(rows)]
        self.skip = [[0] * cols for _ in range(rows)]
        codings = ["raw", "norm2", "norm6", "rowskip", "colskip", "diff2", "diff6"]
        four_coding = self.rng.choice(codings) if self.mode == "mixed" else None
        skip_coding = self.rng.choice(codings)
        self.four_raw, self.skip_raw = four_coding == "raw", skip_coding == "raw"
        # The macroblocks first, since whether one is skipped depends on its prediction.
        operations = []
        for row in range(rows):
            for column in range(cols):
                self.plan_p_macroblock(row, column, operations)
        header = []
        self.write_header(header)
        if four_coding:
            self.write_bitplane(header, self.four, four_coding)
        self.write_bitplane(header, self.skip, skip_coding)
        header.append(("put", self.mvtab, 2))
        header.append(("put", self.cbptab, 2))
        self.vopdquant_at = sum(op[2] if op[0] == "put" else op[1][1] for op in header)
        header.extend(self.vopdquant)
        if self.vstransform:
            header.append(("put", int(self.ttmbf), 1))
            if self.ttmbf:
                header.append(("put", SHAPES.index(self.ttfrm), 2))
        header.append(("put", *[(0, 1), (2, 2), (3, 2)][self.chroma_set]))  # TRANSACFRM
        header.append(("put", int(self.high_dc), 1))  # TRANSDCTAB
        self.used["sets"] = {SETS[self.set_index(True)], SETS[self.set_index(False)]}
        return self.write_operations(header + operations)

    def four_edges_twin(self, data):
        """The picture as DQUANT 1 writes it with DQUANTFRM 1 and all four edges (DQPROFILE 00b): the
        same picture, since DQUANT 2 quantizes those edges at ALTPQUANT too (§7.1.1.31)."""
        bits = "".join(format(byte, "08b") for byte in data)
        bits = bits[:self.vopdquant_at] + "100" + bits[self.vopdquant_at:]
        bits += "0" * (-len(bits) % 8)
        return int(bits, 2).to_bytes(len(bits) // 8, "big")

    def write_header(self, ops):
        if self.interpolation:
            ops.append(("put", self.rng.randrange(2), 1))  # INTERPFRM
        ops.append(("put", self.rng.randrange(4), 2))  # FRMCNT
        if self.rangered:
            ops.append(("put", self.range_reduced, 1))  # RANGEREDFRM
        ops.append(("put", 1, 1))  # PTYPE: P (Tables 33 and 34)
        ops.append(("put", self.pqindex, 5))
        if self.pqindex <= 8:
            ops.append(("put", int(self.halfqp), 1))
        if self.explicit:
            ops.append(("put", int(self.uniform), 1))  # PQUANTIZER
        if self.extended_mv:
            ops.append(("put", *[(0, 1), (2, 2), (6, 3), (7, 3)][self.mvrange]))  # MVRANGE
        # MVMODE (Tables 46 and 47): the count of 0 bits before a 1, at most four.
        modes = (["1mv", "mixed", "half", "ic", "bilinear"] if self.pquant <= 12
                 else ["bilinear", "1mv", "half", "ic", "mixed"])
        if self.intensity is not None:
            # 0001b, then MVMODE2 (Tables 49 and 50), LUMSCALE and LUMSHIFT.
            ops.append(("put", 1, 4))
            modes = (["1mv", "mixed", "half", "bilinear"] if self.pquant <= 12
                     else ["bilinear", "1mv", "half", "mixed"])
            zeros = modes.index(self.mode)
            ops.append(("put", 1, zeros + 1) if zeros < 3 else ("put", 0, 3))
            ops.append(("put", self.intensity[0], 6))
            ops.append(("put", self.intensity[1], 6))
            return
        zeros = modes.index(self.mode)
        ops.append(("put", 1, zeros + 1) if zeros < 4 else ("put", 0, 4))

    def write_bitplane(self, ops, plane, coding):
        """Writes a bitplane in `coding` (§8.7); a raw one's bits are written in each macroblock."""
        self.used["planes"].append(coding)
        invert = self.rng.randrange(2)
        ops.append(("put", invert, 1))
        ops.append(("put", *{"norm2": (2, 2), "norm6": (3, 2), "rowskip": (2, 3), "colskip": (3, 3),
                             "diff2": (1, 3), "diff6": (1, 4), "raw": (0, 4)}[coding]))
        if coding == "raw":
            return
        rows, cols = len(plane), len(plane[0])
        if coding.startswith("diff"):
            coded = [[0] * cols for _ in range(rows)]
            for r in range(rows):
                for c in range(cols):
                    if r == 0 and c == 0:
                        prediction = invert
                    elif r == 0:
                        prediction = plane[0][c - 1]
                    elif c == 0:
                        prediction = plane[r - 1][0]
                    else:
                        left, above = plane[r][c - 1], plane[r - 1][c]
                        prediction = left if left == above else invert
                    coded[r][c] = plane[r][c] ^ prediction
        else:
            coded = [[bit ^ invert for bit in row] for row in plane]
        if coding in ("norm2", "diff2"):
            flat = [bit for row in coded for bit in row]
            start = len(flat) & 1
            if start:
                ops.append(("put", flat[0], 1))
            for i in range(start, len(flat), 2):
                ops.append(("put", *{(0, 0): (0, 1), (1, 0): (4, 3), (0, 1): (5, 3), (1, 1): (3, 2)}[
                    (flat[i], flat[i + 1])]))
        elif coding in ("norm6", "diff6"):
            self.write_normal6(ops, coded)
        elif coding == "rowskip":
            self.write_skip(ops, [row[:] for row in coded])
        else:
            self.write_skip(ops, [list(column) for column in zip(*coded)])

    def write_normal6(self, ops, coded):
        rows, cols = len(coded), len(coded[0])
        if rows % 3 == 0 and cols % 3 != 0:
            for r in range(0, rows, 3):
                for c in range(cols & 1, cols, 2):
                    tile = sum(coded[r + b // 2][c + b % 2] << b for b in range(6))
                    ops.append(("code", self.codes.normal6[tile]))
            if cols & 1:
                self.write_skip(ops, [[coded[r][0] for r in range(rows)]])
            return
        left = cols % 3
        for r in range(rows & 1, rows, 2):
            for c in range(left, cols, 3):
                tile = sum(coded[r + b // 3][c + b % 3] << b for b in range(6))
                ops.append(("code", self.codes.normal6[tile]))
        if left:
            self.write_skip(ops, [[coded[r][c] for r in range(rows)] for c in range(left)])
        if rows & 1:
            self.write_skip(ops, [coded[0][left:]])

    @staticmethod
    def write_skip(ops, lines):
        """Row-skip, or column-skip over the columns given as lines: 0 for a line of zeros, else 1 and
        its bits."""
        for line in lines:
            if any(line):
                ops.append(("put", 1, 1))
                for bit in line:
                    ops.append(("put", bit, 1))
            else:
                ops.append(("put", 0, 1))

    # Vectors.

    def predict_vector(self, row, column, block, one):
        """The decoder's prediction for an inter macroblock or block (§8.3.5.3): the prediction and,
        when HYBRIDPRED is read, A and C to choose between."""
        bx, by = 2 * column + (block & 1), 2 * row + (block >> 1)
        last = column == self.columns - 1
        a_valid = row > 0 or block >= 2
        c_valid = column > 0 or block & 1
        b_valid = a_valid and (not one or self.columns > 1)
        offset = (-1 if last else 2) if one else [-1 if column > 0 else 1, -1 if last else 1, 1, -1][block]
        zero = (0, 0)
        a = self.vectors[(bx, by - 1)] if a_valid else zero
        b = self.vectors[(bx + offset, by - 1)] if b_valid else zero
        c = self.vectors[(bx - 1, by)] if c_valid else zero
        if a_valid + b_valid + bool(c_valid) > 1:
            predicted = [median3(a[0], b[0], c[0]), median3(a[1], b[1], c[1])]
        else:
            predicted = list(a if a_valid else c if c_valid else b)
        floor = -60 if one else -28
        qx, qy = column * 64 + (block & 1) * 32, row * 64 + (block >> 1) * 32
        limits = [self.columns * 64 - 4, self.rows * 64 - 4]
        for k, q in enumerate([qx, qy]):
            if q + predicted[k] < floor:
                predicted[k] = floor - q
            elif q + predicted[k] > limits[k]:
                predicted[k] = limits[k] - q
        hybrid = None
        if a_valid and c_valid:
            from_a = abs(predicted[0] - a[0]) + abs(predicted[1] - a[1])
            from_c = abs(predicted[0] - c[0]) + abs(predicted[1] - c[1])
            if from_a > 32 or from_c > 32:
                hybrid = (a, c)
        return tuple(predicted), hybrid

    def choose_target(self):
        """A vector for a macroblock or block, in quarter samples: the picture's motion, nudged, or at
        times anywhere in the range."""
        if self.rng.random() < self.far_rate:
            vector = [self.rng.randrange(-self.rx, self.rx), self.rng.randrange(-self.ry, self.ry)]
        else:
            vector = [m + self.rng.randint(-3, 3) for m in self.motion]
        if not self.quarter:
            vector = [v - (v & 1) for v in vector]
        return (wrap(vector[0], self.rx), wrap(vector[1], self.ry))

    def vector_for(self, row, column, block, one, ops_hybrid):
        """Predicts, chooses HYBRIDPRED's bit, and returns the prediction and the target; the bit is
        appended to `ops_hybrid`."""
        predicted, hybrid = self.predict_vector(row, column, block, one)
        target = self.choose_target()
        if hybrid is not None:
            a, c = hybrid
            distance = lambda v: abs(v[0] - target[0]) + abs(v[1] - target[1])
            bit = int(distance(a) <= distance(c)) if self.rng.random() < 0.8 else self.rng.randrange(2)
            predicted = a if bit else c
            ops_hybrid.append(("put", bit, 1))
            self.used["hybrid"] += 1
        return predicted, target

    def difference_ops(self, predicted, target, more):
        """MVDATA for the difference between `target` and `predicted` (Figure 50), with `more` saying
        coefficients follow."""
        scale = 1 if self.quarter else 2
        differences = [wrap(target[k] - predicted[k], [self.rx, self.ry][k]) // scale for k in range(2)]
        classes = [self.component_class(d) for d in differences]
        index = None if None in classes else classes[0][0] + 6 * classes[1][0]
        if index in (None, 35) or (index == 0 and not more) or self.rng.random() < 0.05:
            self.used["escapes"] += 1
            sizes = [self.kx - (0 if self.quarter else 1), self.ky - (0 if self.quarter else 1)]
            ops = [("code", self.codes.vector[self.mvtab][35 + 37 * more - 1])]
            for k in range(2):
                ops.append(("put", differences[k] & ((1 << sizes[k]) - 1), sizes[k]))
            return ops
        ops = [("code", self.codes.vector[self.mvtab][index + 37 * more - 1])]
        for size_class, value in classes:
            if value is not None:
                ops.append(("put", *value))
        return ops

    def component_class(self, value):
        size = abs(value)
        if size == 0:
            return 0, None
        for c, (bits, offset) in enumerate(zip([2, 3, 4, 5, 8], [1, 3, 7, 15, 31]), start=1):
            bits -= 1 if c == 5 and not self.quarter else 0
            if offset <= size < offset + (1 << (bits - 1)):
                return c, (((size - offset) << 1) | int(value < 0), bits)
        return None

    def store(self, row, column, blocks, vector):
        for block in blocks:
            self.vectors[(2 * column + (block & 1), 2 * row + (block >> 1))] = vector

    # Prediction.

    def chroma_vector(self, vector):
        halve = lambda v: (v + (1 if v & 3 == 3 else 0)) >> 1
        chroma = [halve(vector[0]), halve(vector[1])]
        if self.fastuvmc:
            chroma = [v + ((v & 1) if v < 0 else -(v & 1)) for v in chroma]
        return chroma

    def predict_macroblock(self, row, column, luma_vectors, chroma_source):
        """The prediction of each of the six blocks, None for an intra one: luma by `luma_vectors` (one
        per block, None for intra, or one for the whole macroblock), chroma from `chroma_source` (None
        for intra chroma)."""
        bilinear = self.mode == "bilinear"
        blocks = []
        if len(luma_vectors) == 1:
            whole = predict_luma(self.reference[0], 16 * column, 16 * row, luma_vectors[0], 16, bilinear,
                                 self.rounding)
            blocks = [[line[(k & 1) * 8:(k & 1) * 8 + 8] for line in whole[(k >> 1) * 8:(k >> 1) * 8 + 8]]
                      for k in range(4)]
            luma_vectors = []
        for block, vector in enumerate(luma_vectors):
            if vector is None:
                blocks.append(None)
                continue
            blocks.append(predict_luma(self.reference[0], 16 * column + (block & 1) * 8,
                                       16 * row + (block >> 1) * 8, vector, 8, bilinear, self.rounding))
        for plane in (1, 2):
            if chroma_source is None:
                blocks.append(None)
            else:
                blocks.append(predict_chroma(self.reference[plane], 8 * column, 8 * row,
                                             self.chroma_vector(chroma_source), self.rounding))
        return blocks

    def samples(self, row, column, block):
        if block < 4:
            x, y = 16 * column + (block & 1) * 8, 16 * row + (block >> 1) * 8
            return [self.target[0][y + r][x:x + 8] for r in range(8)]
        x, y = 8 * column, 8 * row
        return [self.target[block - 3][y + r][x:x + 8] for r in range(8)]

    # Residuals.

    def quantize_inter(self, coefficients):
        largest = (2047 - self.scale) // self.double_quant
        levels = []
        for value in coefficients:
            size = max(0.0, abs(value) - self.scale) / self.double_quant
            level = min(largest, int(size + self.rng.choice([0.5, 0.3])))
            levels.append(-level if value < 0 else level)
        return levels

    def parts_of(self, residual, shape):
        """Each part's levels along its scan, for a block of `shape`."""
        scans = self.codes.inter_scans
        if shape == "8x8":
            grid = forward_part(residual, T8, T8)
            return [self.quantize_inter([grid[p // 8][p % 8] for p in scans[0]])]
        parts = []
        if shape == "8x4":
            for j in range(2):
                grid = forward_part(residual[4 * j:4 * j + 4], T4, T8)
                parts.append(self.quantize_inter([grid[p // 8][p % 8] for p in scans[1]]))
        elif shape == "4x8":
            for j in range(2):
                grid = forward_part([line[4 * j:4 * j + 4] for line in residual], T8, T4)
                parts.append(self.quantize_inter([grid[p // 8][p % 8] for p in scans[2]]))
        else:
            for j in range(4):
                x, y = (j & 1) * 4, (j & 2) * 2
                grid = forward_part([line[x:x + 4] for line in residual[y:y + 4]], T4, T4)
                parts.append(self.quantize_inter([grid[p // 8][p % 8] for p in scans[3]]))
        return parts

    def events_of(self, levels, start=0):
        events, run = [], 0
        for level in levels[start:]:
            if level == 0:
                run += 1
                continue
            if run and self.rng.random() < self.zero_level_rate:
                # A level of 0 in mode 3, which a non-uniform picture dequantizes to PQUANT.
                events.append([run - 1, 0])
                self.used["zero levels"] += 1
                run = 0
            events.append([run, level])
            run = 0
        return events

    def plan_inter(self, residuals, shapes):
        """Each inter block's shape, coded parts and events: None for an uncoded block. A residual the
        decoder would make past 9 bits is scaled down until it is not: ST 421 allows 10 (Annex A), but
        FFmpeg on this Mac wraps such a residual, so it could be no reference for one."""
        planned = []
        for residual, shape in zip(residuals, shapes):
            if residual is None:
                planned.append(None)
                continue
            for _ in range(20):
                parts = self.parts_of(residual, shape)
                events = [self.events_of(levels) for levels in parts]
                if self.fits_nine_bits(shape, events):
                    break
                residual = [[v * 9 // 10 for v in line] for line in residual]
            else:
                raise ValueError("a residual that will not fit 9 bits")
            mask = 0
            for j, part in enumerate(events):
                if part:
                    mask |= 1 << (len(parts) - 1 - j)
            planned.append(None if mask == 0 else (shape, mask, events))
        return planned

    def fits_nine_bits(self, shape, parts):
        """Whether each part's residual, from its events as a decoder dequantizes them, is within
        −255 to 255."""
        vertical, horizontal, scan = {"8x8": (T8, T8, 0), "8x4": (T4, T8, 1), "4x8": (T8, T4, 2),
                                      "4x4": (T4, T4, 3)}[shape]
        for events in parts:
            grid = [[0] * len(horizontal) for _ in vertical]
            position = 0
            for run, level in events:
                position += run
                place = self.codes.inter_scans[scan][position]
                value = level * self.double_quant
                if not self.uniform:
                    value += -self.scale if level < 0 else self.scale
                grid[place // 8][place % 8] = value
                position += 1
            if any(abs(v) > 255 for line in inverse_part(grid, vertical, horizontal) for v in line):
                return False
        return True

    def choose_shapes(self, count):
        """The transform shapes of a macroblock's inter blocks, and TTMB's level: True for the
        macroblock level."""
        if self.ttmbf:
            return [self.ttfrm] * count, None
        if self.rng.random() < 0.4:
            shape = self.rng.choice(SHAPES)
            return [shape] * count, True
        return [self.rng.choice(SHAPES) for _ in range(count)], False

    def transform_ops(self, planned, level, coded_inter):
        """TTMB, when the picture has no TTFRM and the macroblock has coded inter blocks."""
        if self.ttmbf or not coded_inter:
            return []
        first = next((p for p in planned if p is not None), None)
        if first is None:
            symbol = self.rng.choice([0, 3, 6, 7]) + (16 if level else 0)
        else:
            symbol = transform_type(first[0], first[1]) + (16 if level else 0)
        if level:
            self.used["MB-level"] += 1
        return [("code", self.codes.mb_transform[self.rate][symbol])]

    def inter_block_ops(self, plan, level, first):
        """One coded inter block: TTBLK, SUBBLKPAT and Table 68's code as the decoder reads them, then
        each coded part's pairs."""
        shape, mask, parts = plan
        ops = []
        kind = transform_type(shape, mask)
        self.used["types"][kind] += 1
        if level is False and not first:
            ops.append(("code", self.codes.block_transform[self.rate][kind]))
        if shape == "4x4":
            ops.append(("code", self.codes.subblock[self.rate][mask]))
        elif shape != "8x8" and (level is None or (level and not first)):
            ops.append(("put", *{3: (0, 1), 1: (2, 2), 2: (3, 2)}[mask]))
        for j, events in enumerate(parts):
            if mask >> (len(parts) - 1 - j) & 1:
                ops.append(("events", self.set_index(False), events))
        return ops

    # Intra blocks.

    def intra_neighbours(self, row, column, block):
        if block < 4:
            x, y = 2 * column + (block & 1), 2 * row + (block >> 1)
            return "luma", x, y, self.intra.get(("luma", x, y - 1), False), self.intra.get(("luma", x - 1, y), False)
        name = ["cb", "cr"][block - 4]
        return name, column, row, self.intra.get((name, column, row - 1), False), \
            self.intra.get((name, column - 1, row), False)

    def plan_intra(self, row, column, block):
        """An intra block (§8.3.6.1): its DC difference and its levels plain and AC-predicted."""
        name, x, y, top_intra, left_intra = self.intra_neighbours(row, column, block)
        samples = [[v - 128 for v in line] for line in self.samples(row, column, block)]
        dc, levels = self.quantize(samples)
        dcs, acs = self.dc[name], self.ac[name]
        # A neighbour quantized at another MQUANT is rescaled to this one (§8.3.6.1.1 and §8.1.3.9).
        self.block_quant[(name, x, y)] = (self.quant, self.double_quant)
        steps = lambda place: self.block_quant.get((name, *place), (self.quant, self.double_quant))

        def dc_at(place):
            return rescale(dcs[place], dc_step(steps(place)[0]), self.dc_step)
        top = dc_at((x, y - 1)) if top_intra else 0
        left = dc_at((x - 1, y)) if left_intra else 0
        if left_intra and top_intra:
            corner = dc_at((x - 1, y - 1))
            from_left = abs(top - corner) <= abs(corner - left)
        else:
            from_left = left_intra
        dcs[(x, y)] = dc
        predicted = levels[:]
        usable = top_intra or left_intra
        if usable:
            place = (x - 1, y) if from_left else (x, y - 1)
            neighbour, step = acs[place], steps(place)[1] - 1
            for k in range(1, 8):
                if from_left:
                    predicted[8 * k] -= rescale(neighbour[1][k - 1], step, self.double_quant - 1)
                else:
                    predicted[k] -= rescale(neighbour[0][k - 1], step, self.double_quant - 1)
        acs[(x, y)] = (levels[1:8], [levels[8 * k] for k in range(1, 8)])
        scan = self.codes.inter_scans[0]
        return {"dc": dc - (left if from_left else top), "luma": block < 4, "usable": usable,
                "plain": [levels[p] for p in scan], "predicted": [predicted[p] for p in scan]}

    def intra_ops(self, plan, prediction):
        levels = plan["predicted"] if prediction and plan["usable"] else plan["plain"]
        events = self.events_of(levels, start=1)
        ops = [("dc", plan["luma"], plan["dc"], self.quant)]
        if events:
            ops.append(("events", self.set_index(plan["luma"]), events))
        return ops, bool(events)

    def mark(self, row, column, blocks, intra):
        for block in blocks:
            name, x, y, _, _ = self.intra_neighbours(row, column, block)
            self.intra[(name, x, y)] = intra
            if not intra:
                self.dc[name][(x, y)] = 0

    def choose_prediction(self, plans):
        limit = (1 << self.level_limit) - 1
        fits = all(abs(v) <= limit for p in plans for v in p["predicted"])
        return fits and self.rng.random() < 0.5

    # Macroblocks.

    def skip_vectors(self, row, column, four):
        """The vectors a skipped macroblock would take, and their HYBRIDPRED bits, each chosen for the
        closer prediction; None when the prediction is too far from the picture to skip."""
        vectors, bits, error = [], [], 0
        for block in range(4 if four else 1):
            predicted, hybrid = self.predict_vector(row, column, block, not four)
            size = 8 if four else 16
            x, y = 16 * column + (block & 1) * 8, 16 * row + (block >> 1) * 8

            def distance(vector):
                prediction = predict_luma(self.reference[0], x, y, vector, size, self.mode == "bilinear",
                                          self.rounding)
                return sum(abs(self.target[0][y + r][x + c] - prediction[r][c])
                           for r in range(size) for c in range(size))
            if hybrid is not None:
                a, c = hybrid
                bit = int(distance(a) <= distance(c))
                predicted = a if bit else c
                bits.append(("put", bit, 1))
            error += distance(predicted)
            vectors.append(predicted)
            self.store(row, column, [block] if four else range(4), predicted)
        fits = all(self.direct_fit(row, column, v) == v for v in vectors)
        return (vectors, bits) if error <= 6 * 256 and fits else None

    def direct_fit(self, row, column, vector):
        """In an anchor a B-picture follows, `vector` moved inside the bounds of Figure 68's pullback,
        which FFmpeg 9.1 leaves out (docs/VC1-VIDEO.md ▸ B-pictures): 8 × the macroblock's place plus the
        whole samples, −8 to 8 × the macroblocks across or down. A median or mean of vectors inside them
        is inside them too."""
        if not self.anchor:
            return vector
        fitted = []
        for value, place, count in ((vector[0], column, self.columns), (vector[1], row, self.rows)):
            value = min(max(value, 4 * (-8 - 8 * place)), 4 * (8 * count - 8 * place) + 3)
            fitted.append(value if self.quarter else value - (value & 1))
        return tuple(fitted)

    def plan_p_macroblock(self, row, column, ops):
        four = self.four[row][column]
        quant, derived, self.mqdiff = self.macroblock_quant(row, column)
        self.quantize_at(quant, derived)
        self.mark(row, column, range(6), False)
        skip = None
        if self.rng.random() < self.skip_rate and not (four and self.narrow):
            skip = self.skip_vectors(row, column, four)
        self.skip[row][column] = int(skip is not None)
        if self.four_raw:
            ops.append(("put", four, 1))
        if self.skip_raw:
            ops.append(("put", int(skip is not None), 1))
        if skip is not None:
            ops.extend(skip[1])
            self.count("four vectors skipped" if four else "skipped")
            vectors = skip[0]
            self.direct[(column, row)] = vectors[0] if len(vectors) == 1 else tuple(
                halve_toward_zero(sum(v[k] for v in vectors) - min(v[k] for v in vectors)
                                  - max(v[k] for v in vectors)) for k in range(2))
        elif four:
            self.plan_four(row, column, ops)
        elif self.rng.random() < self.intra_rate:
            self.plan_one_intra(row, column, ops)
        else:
            self.plan_one(row, column, ops)

    def plan_one_intra(self, row, column, ops):
        self.store(row, column, range(4), (0, 0))
        self.direct[(column, row)] = (0, 0)
        self.mark(row, column, range(6), True)
        plans = [self.plan_intra(row, column, block) for block in range(6)]
        prediction = self.choose_prediction(plans)
        blocks = [self.intra_ops(plan, prediction) for plan in plans]
        pattern = sum(int(coded) << (5 - k) for k, (_, coded) in enumerate(blocks))
        more = pattern != 0 or self.rng.random() < 0.3
        ops.append(("code", self.codes.vector[self.mvtab][36 + 37 * more - 1]))
        if not more:
            self.write_mqdiff(ops)
        ops.append(("put", int(prediction), 1))  # ACPRED
        if more:
            ops.append(("code", self.codes.inter_pattern[self.cbptab][pattern]))
            self.write_mqdiff(ops)
        for block_ops, _ in blocks:
            ops.extend(block_ops)
        self.used["AC prediction"] += int(prediction)
        self.count("intra" if more else "intra, nothing coded")

    def plan_one(self, row, column, ops):
        hybrid = []
        predicted, target = self.vector_for(row, column, 0, True, hybrid)
        target = self.direct_fit(row, column, target)
        self.store(row, column, range(4), target)
        self.direct[(column, row)] = target
        prediction = self.predict_macroblock(row, column, [target], target)
        residuals = [self.residual(row, column, k, prediction[k]) for k in range(6)]
        shapes, level = self.choose_shapes(6)
        planned = self.plan_inter(residuals, shapes)
        pattern = sum(int(p is not None) << (5 - k) for k, p in enumerate(planned))
        more = pattern != 0 or self.rng.random() < 0.1
        ops.extend(self.difference_ops(predicted, target, more))
        ops.extend(hybrid)
        if more:
            ops.append(("code", self.codes.inter_pattern[self.cbptab][pattern]))
            self.write_mqdiff(ops)
            ops.extend(self.transform_ops(planned, level, True))
        first = True
        for plan in planned:
            if plan is not None:
                ops.extend(self.inter_block_ops(plan, level, first))
                first = False
        self.count("one vector")

    def write_mqdiff(self, ops):
        """MQDIFF and ABSMQ, where the macroblock's syntax has them (Table 29)."""
        ops.extend(self.mqdiff)
        if self.dq_profile is not None:
            self.used["MQUANT"].add((self.quant, self.double_quant))

    def residual(self, row, column, block, prediction):
        if prediction is None:
            return None
        samples = self.samples(row, column, block)
        return [[samples[r][c] - prediction[r][c] for c in range(8)] for r in range(8)]

    def plan_four(self, row, column, ops):
        vector_ops, luma_vectors = [], []
        pattern = 0
        coded = [False] * 6
        intra_blocks = []
        inter_block = self.rng.choice([0, 1, 2, 2, 3]) if self.narrow else None
        for block in range(4):
            if block != inter_block if self.narrow else self.rng.random() < self.intra_rate:
                intra_blocks.append(block)
                luma_vectors.append(None)
                self.store(row, column, [block], (0, 0))
                self.mark(row, column, [block], True)
                pattern |= 1 << (5 - block)
                vector_ops.append(("intra", block))
                continue
            hybrid = []
            predicted, target = self.vector_for(row, column, block, False, hybrid)
            if self.rng.random() < 0.3:
                target = predicted
            target = self.direct_fit(row, column, target)
            self.store(row, column, [block], target)
            luma_vectors.append(target)
            vector_ops.append(("inter", block, predicted, target, hybrid))
        chroma_intra = len(intra_blocks) >= 3
        if chroma_intra:
            self.mark(row, column, [4, 5], True)
            source = None
        else:
            inter = [v for v in luma_vectors if v is not None]
            if len(inter) == 4:
                source = tuple(halve_toward_zero(sum(v[k] for v in inter) - min(v[k] for v in inter)
                                                 - max(v[k] for v in inter)) for k in range(2))
            elif len(inter) == 3:
                source = tuple(median3(*(v[k] for v in inter)) for k in range(2))
            else:
                source = tuple(halve_toward_zero(inter[0][k] + inter[1][k]) for k in range(2))
        self.direct[(column, row)] = source or (0, 0)
        prediction = self.predict_macroblock(row, column, luma_vectors, source)
        residuals = [self.residual(row, column, k, prediction[k]) for k in range(6)]
        if self.rng.random() < 0.15:  # at times the vectors alone, so no ACPRED and no TTMB
            residuals = [None] * 6
        shapes, level = self.choose_shapes(6)
        planned = self.plan_inter(residuals, shapes)
        for k in range(6):
            if prediction[k] is not None and planned[k] is not None:
                coded[k] = True
        intra_plans = {}
        intra_set = set(intra_blocks) | ({4, 5} if chroma_intra else set())
        for block in sorted(intra_set):
            intra_plans[block] = self.plan_intra(row, column, block)
        for block in range(4):
            entry = vector_ops[block]
            if entry[0] == "inter" and (coded[block] or entry[2] != entry[3] or self.rng.random() < 0.2):
                pattern |= 1 << (5 - block)
        neighbour = any(self.intra_neighbours(row, column, block)[3] or self.intra_neighbours(row, column, block)[4]
                        for block in intra_set)
        prediction_flag = neighbour and self.choose_prediction(list(intra_plans.values()))
        intra_ops = {block: self.intra_ops(plan, prediction_flag) for block, plan in intra_plans.items()}
        for block in (4, 5):
            if (block in intra_ops and intra_ops[block][1]) or coded[block]:
                pattern |= 1 << (5 - block)
        ops.append(("code", self.codes.inter_pattern[self.cbptab][pattern]))
        for block, entry in enumerate(vector_ops):
            if entry[0] == "intra":
                more = intra_ops[block][1]
                ops.append(("code", self.codes.vector[self.mvtab][36 + 37 * more - 1]))
            else:
                _, _, predicted, target, hybrid = entry
                if pattern >> (5 - block) & 1:
                    ops.extend(self.difference_ops(predicted, target, coded[block]))
                ops.extend(hybrid)
        coded_inter = any(coded)
        if not intra_set and not coded_inter:
            self.count("four vectors, nothing coded")
            return
        self.write_mqdiff(ops)
        if neighbour:
            ops.append(("put", int(prediction_flag), 1))  # ACPRED
            self.used["AC prediction"] += int(prediction_flag)
        ops.extend(self.transform_ops([p if coded[k] else None for k, p in enumerate(planned)], level, coded_inter))
        first = True
        for block in range(6):
            if block in intra_set:
                ops.extend(intra_ops[block][0])
            elif coded[block]:
                ops.extend(self.inter_block_ops(planned[block], level, first))
                first = False
        self.count("four vectors" + (" with intra" if intra_set else ""))

    # Writing.

    def write_operations(self, ops):
        level_size = self.rng.randint(1, 11) if self.conservative else self.rng.randint(2, 8)
        run_size = self.rng.randint(3, 6)
        for op in ops:
            if op[0] != "events":
                continue
            ac = self.codes.sets[op[1]]
            for e, event in enumerate(op[2]):
                mode = self.choose_mode(ac, e == len(op[2]) - 1, *event, level_size, run_size)
                event.append(mode)
                if mode == 3:
                    level_size = max(level_size, abs(event[1]).bit_length())
                    run_size = max(run_size, event[0].bit_length())
        bits = Bits()
        first_mode3 = True
        for op in ops:
            if op[0] == "put":
                bits.put(op[1], op[2])
            elif op[0] == "code":
                if op[1][1] == 0:
                    raise ValueError("a symbol with no code")
                bits.put(*op[1])
            elif op[0] == "dc":
                self.write_dc(bits, *op[1:])
            else:
                ac = self.codes.sets[op[1]]
                for e, (run, level, mode) in enumerate(op[2]):
                    first_mode3 = self.write_pair(bits, ac, e == len(op[2]) - 1, run, level, mode, first_mode3,
                                                  level_size, run_size)
        self.used["level size"], self.used["run size"] = level_size, run_size
        return bits.data()


# BFRACTION (Table 40 and Figure 70): each fraction's code, its length, its numerator and denominator.
BFRACTIONS = [(code, 3, n, d) for code, (n, d) in enumerate(
    [(1, 2), (1, 3), (2, 3), (1, 4), (3, 4), (1, 5), (2, 5)])] + [
    (112 + k, 7, n, d) for k, (n, d) in enumerate(
        [(3, 5), (4, 5), (1, 6), (5, 6), (1, 7), (2, 7), (3, 7), (4, 7), (5, 7), (6, 7), (1, 8), (3, 8), (5, 8),
         (7, 8)])]
INVERSE = [256, 128, 85, 64, 51, 43, 37, 32]


class BPicture(PPicture):
    """One B-picture's choices (docs/VC1-VIDEO.md ▸ B-pictures): its macroblocks direct, forward,
    backward, interpolated or intra, skipped or not, each vector predicted from its own context.

    It keeps clear of what FFmpeg 9.1 decodes otherwise than ST 421: under FASTUVMC, a backward vector
    of a direct or interpolated macroblock whose chroma vector is odd, which FFmpeg rounds away from 0
    where the standard rounds toward it."""

    def __init__(self, codes, sequence, extras, pqindex, mode, rng, index, rounding, fraction, tools=None):
        super().__init__(codes, sequence, extras, pqindex, mode, rng, index, rounding, tools)
        tools = tools or {}
        self.fraction = fraction
        _, _, numerator, denominator = BFRACTIONS[fraction]
        self.scale_factor = numerator * INVERSE[denominator - 1]
        self.direct_rate = tools.get("direct", rng.choice([0.2, 0.4]))
        self.used.update({"fraction": f"{numerator}/{denominator}", "exact": 0})

    def encode_b(self, planes, forward, backward, motions, direct):
        """The picture predicted from `forward` and `backward`, the anchors before and after it, whose
        motions to it are `motions`; `direct` is each macroblock's vector buffered from `backward`."""
        width16, height16 = 16 * self.columns, 16 * self.rows
        self.target = [padded(planes[0], width16, height16)] + [
            padded(p, width16 // 2, height16 // 2) for p in planes[1:]]
        self.references = [[Plane(padded(reference[0], width16, height16))] + [
            Plane(padded(p, width16 // 2, height16 // 2)) for p in reference[1:]]
            for reference in (forward, backward)]
        self.motions, self.buffered = motions, direct
        self.contexts, self.intra = [{}, {}], {}
        # P-picture state that intra macroblocks write and nothing here reads.
        self.vectors, self.direct = {}, {}
        self.dc = {"luma": {}, "cb": {}, "cr": {}}
        self.ac = {"luma": {}, "cb": {}, "cr": {}}
        # The prediction of each macroblock that has no residual, which FFmpeg's picture must equal
        # where no loop filter runs, unless it reads past the picture (`reads_inside`).
        self.exact = {}
        cols, rows = self.columns, self.rows
        self.direct_plane = [[0] * cols for _ in range(rows)]
        self.skip = [[0] * cols for _ in range(rows)]
        codings = ["raw", "norm2", "norm6", "rowskip", "colskip", "diff2", "diff6"]
        direct_coding, skip_coding = self.rng.choice(codings), self.rng.choice(codings)
        self.direct_raw, self.skip_raw = direct_coding == "raw", skip_coding == "raw"
        operations = []
        for row in range(rows):
            for column in range(cols):
                self.plan_b_macroblock(row, column, operations)
        header = []
        self.write_b_header(header)
        self.write_bitplane(header, self.direct_plane, direct_coding)
        self.write_bitplane(header, self.skip, skip_coding)
        header.append(("put", self.mvtab, 2))
        header.append(("put", self.cbptab, 2))
        self.vopdquant_at = sum(op[2] if op[0] == "put" else op[1][1] for op in header)
        header.extend(self.vopdquant)
        if self.vstransform:
            header.append(("put", int(self.ttmbf), 1))
            if self.ttmbf:
                header.append(("put", SHAPES.index(self.ttfrm), 2))
        header.append(("put", *[(0, 1), (2, 2), (3, 2)][self.chroma_set]))  # TRANSACFRM
        header.append(("put", int(self.high_dc), 1))  # TRANSDCTAB
        self.used["sets"] = {SETS[self.set_index(True)], SETS[self.set_index(False)]}
        return self.write_operations(header + operations)

    def write_b_header(self, ops):
        if self.interpolation:
            ops.append(("put", self.rng.randrange(2), 1))  # INTERPFRM
        ops.append(("put", self.rng.randrange(4), 2))  # FRMCNT
        if self.rangered:
            ops.append(("put", self.range_reduced, 1))  # RANGEREDFRM
        ops.append(("put", 0, 2))  # PTYPE: B or BI (Table 34)
        code, length, _, _ = BFRACTIONS[self.fraction]
        ops.append(("put", code, length))  # BFRACTION (Table 40)
        ops.append(("put", self.pqindex, 5))
        if self.pqindex <= 8:
            ops.append(("put", int(self.halfqp), 1))
        if self.explicit:
            ops.append(("put", int(self.uniform), 1))  # PQUANTIZER
        if self.extended_mv:
            ops.append(("put", *[(0, 1), (2, 2), (6, 3), (7, 3)][self.mvrange]))  # MVRANGE
        ops.append(("put", int(self.quarter), 1))  # MVMODE: 1 quarter-sample bicubic, 0 half-sample bilinear

    # Vectors.

    def direct_vectors(self, row, column):
        """Figure 69: the buffered vector scaled by the fraction toward each anchor, then pulled back."""
        buffered, factor = self.buffered.get((column, row), (0, 0)), self.scale_factor
        if self.quarter:
            forward = [(v * factor + 128) >> 8 for v in buffered]
            backward = [(v * (factor - 256) + 128) >> 8 for v in buffered]
        else:
            forward = [2 * ((v * factor + 255) >> 9) for v in buffered]
            backward = [2 * ((v * (factor - 256) + 255) >> 9) for v in buffered]
        places, limits = (64 * column, 64 * row), (64 * self.columns - 4, 64 * self.rows - 4)
        for vector in (forward, backward):
            for k in range(2):
                vector[k] = min(max(places[k] + vector[k], -60), limits[k]) - places[k]
        return tuple(forward), tuple(backward)

    def predict_b_vector(self, row, column, direction):
        """§8.4.5.7: a 1-MV P-picture's prediction from context `direction` (0 forward, 1 backward), no
        HYBRIDPRED, and §8.4.5.8's main-profile pullback, in half the macroblock's quarter samples."""
        context = self.contexts[direction]
        a_valid, c_valid = row > 0, column > 0
        b_valid = a_valid and self.columns > 1
        offset = -1 if column == self.columns - 1 else 1
        zero = (0, 0)
        a = context[(column, row - 1)] if a_valid else zero
        b = context[(column + offset, row - 1)] if b_valid else zero
        c = context[(column - 1, row)] if c_valid else zero
        if a_valid + b_valid + c_valid > 1:
            predicted = [median3(a[0], b[0], c[0]), median3(a[1], b[1], c[1])]
        else:
            predicted = list(a if a_valid else c if c_valid else b)
        places, limits = (32 * column, 32 * row), (32 * self.columns - 4, 32 * self.rows - 4)
        for k in range(2):
            predicted[k] = min(max(places[k] + predicted[k], -28), limits[k]) - places[k]
        return tuple(predicted)

    def even_chroma(self, vector):
        """Whether FFmpeg's chroma for `vector` as a direct or interpolated backward vector is the standard's."""
        return not self.fastuvmc or all(v & 3 != 2 for v in vector)

    def choose_b_target(self, direction, averaged):
        """A vector toward anchor `direction`: as the backward vector of an averaged prediction, one of
        an even chroma vector."""
        self.motion = self.motions[direction]
        vector = list(self.choose_target())
        for k, limit in enumerate((self.rx, self.ry)):
            if averaged and direction == 1 and self.fastuvmc and vector[k] & 3 == 2:
                vector[k] = wrap(vector[k] + 2, limit)
        return tuple(vector)

    def store_b(self, row, column, forward, backward):
        self.contexts[0][(column, row)] = forward
        self.contexts[1][(column, row)] = backward

    # Prediction.

    def predict_b(self, row, column, forward, backward):
        """The six blocks predicted from the forward anchor at `forward`, the backward at `backward`, or
        both averaged, rounded up (§8.4.5.3), where both are given."""
        bilinear = self.mode == "bilinear"
        predictions = []
        for direction, vector in enumerate((forward, backward)):
            if vector is None:
                continue
            planes = self.references[direction]
            whole = predict_luma(planes[0], 16 * column, 16 * row, vector, 16, bilinear, self.rounding)
            blocks = [[line[(k & 1) * 8:(k & 1) * 8 + 8] for line in whole[(k >> 1) * 8:(k >> 1) * 8 + 8]]
                      for k in range(4)]
            chroma = self.chroma_vector(vector)
            blocks += [predict_chroma(planes[p], 8 * column, 8 * row, chroma, self.rounding) for p in (1, 2)]
            predictions.append(blocks)
        if len(predictions) == 1:
            return predictions[0]
        return [[[(a + b + 1) >> 1 for a, b in zip(first, second)] for first, second in zip(one, two)]
                for one, two in zip(*predictions)]

    def reads_inside(self, row, column, forward, backward):
        """Whether the prediction reads no anchor sample past the picture's right or bottom where the
        picture is not whole macroblocks: there the anchors hold samples decoded past it, which
        FFmpeg's pictures leave out, where the encoder repeats the edge."""
        for vector in (forward, backward):
            if vector is None:
                continue
            chroma = self.chroma_vector(vector)
            for x, y, v, size, width, height, low in (
                    (16 * column, 16 * row, vector, 16, self.width, self.height, -16),
                    (8 * column, 8 * row, chroma, 8, (self.width + 1) // 2, (self.height + 1) // 2, -8)):
                whole = (size * self.columns, size * self.rows)
                for k, (start, place, visible) in enumerate(((x, v[0], width), (y, v[1], height))):
                    if visible < whole[k] and min(max(start + (place >> 2), low), whole[k]) + size + 2 >= visible:
                        return False
        return True

    def keep_exact(self, row, column, forward, backward, prediction):
        if self.reads_inside(row, column, forward, backward):
            self.exact[(column, row)] = prediction

    def close(self, row, column, prediction):
        error = sum(abs(self.samples(row, column, k)[r][c] - prediction[k][r][c])
                    for k in range(4) for r in range(8) for c in range(8))
        return error <= 6 * 256

    # Macroblocks.

    def bmvtype_ops(self, kind):
        """BMVTYPE (Table 57): 0b names backward from a fraction of 1/2 on and forward below it, 10b the
        other, and 11b interpolated."""
        if kind == "interpolated":
            return [("put", 3, 2)]
        short = "backward" if self.scale_factor >= 128 else "forward"
        return [("put", 0, 1)] if kind == short else [("put", 2, 2)]

    def plan_b_macroblock(self, row, column, ops):
        quant, derived, self.mqdiff = self.macroblock_quant(row, column)
        self.quantize_at(quant, derived)
        self.mark(row, column, range(6), False)
        direct = self.direct_vectors(row, column)
        direct_fits = self.even_chroma(direct[1])
        roll = self.rng.random()
        if roll < self.intra_rate:
            kind = "intra"
        elif direct_fits and roll < self.intra_rate + self.direct_rate:
            kind = "direct"
        else:
            kind = self.rng.choice(["forward", "backward", "interpolated"])
        body = []
        is_direct, skipped = kind == "direct", False
        if kind == "intra":
            self.plan_one_intra(row, column, body)
            self.store_b(row, column, (0, 0), (0, 0))
        elif kind == "direct":
            skipped = self.plan_direct(row, column, direct, body)
        else:
            skipped = self.plan_vectors(row, column, kind, direct, body)
        self.direct_plane[row][column], self.skip[row][column] = int(is_direct), int(skipped)
        if self.direct_raw:
            ops.append(("put", int(is_direct), 1))  # DIRECTBBIT
        if self.skip_raw:
            ops.append(("put", int(skipped), 1))  # SKIPMBBIT
        ops.extend(body)

    def plan_residual(self, row, column, prediction, ops, more_ops, reads_transform):
        """CBPCY, MQDIFF, TTMB when `reads_transform` and the picture has no TTFRM, and the blocks, after
        `more_ops`; or, with nothing coded, `more_ops(False)` alone. Returns whether a residual follows."""
        residuals = [self.residual(row, column, k, prediction[k]) for k in range(6)]
        shapes, level = self.choose_shapes(6)
        planned = self.plan_inter(residuals, shapes)
        pattern = sum(int(p is not None) << (5 - k) for k, p in enumerate(planned))
        more = pattern != 0 or self.rng.random() < 0.1
        ops.extend(more_ops(more))
        if not more:
            return False
        ops.append(("code", self.codes.inter_pattern[self.cbptab][pattern]))
        self.write_mqdiff(ops)
        if reads_transform:
            ops.extend(self.transform_ops(planned, level, True))
        first = True
        for plan in planned:
            if plan is not None:
                ops.extend(self.inter_block_ops(plan, level, first))
                first = False
        return True

    def plan_direct(self, row, column, direct, ops):
        """A direct macroblock: skipped, or CBPCY, MQDIFF, TTMB and its blocks. FFmpeg reads TTMB even
        where CBPCY codes no block, which the standard leaves open (docs/VC1-VIDEO.md ▸ B-pictures)."""
        self.store_b(row, column, *direct)
        prediction = self.predict_b(row, column, *direct)
        if self.rng.random() < self.skip_rate and self.close(row, column, prediction):
            self.keep_exact(row, column, *direct, prediction)
            self.count("direct skipped")
            return True
        residuals = [self.residual(row, column, k, prediction[k]) for k in range(6)]
        if self.rng.random() < 0.3 and self.close(row, column, prediction):
            residuals = [None] * 6
        shapes, level = self.choose_shapes(6)
        planned = self.plan_inter(residuals, shapes)
        pattern = sum(int(p is not None) << (5 - k) for k, p in enumerate(planned))
        if pattern == 0:
            self.keep_exact(row, column, *direct, prediction)
        ops.append(("code", self.codes.inter_pattern[self.cbptab][pattern]))
        self.write_mqdiff(ops)
        if not self.ttmbf:
            ops.extend(self.transform_ops(planned, level, True))
        first = True
        for plan in planned:
            if plan is not None:
                ops.extend(self.inter_block_ops(plan, level, first))
                first = False
        self.count("direct" if pattern else "direct, nothing coded")
        return False

    def plan_vectors(self, row, column, kind, direct, ops):
        """A forward, backward or interpolated macroblock: skipped with its predicted vectors, or BMV1,
        BMVTYPE, BMV2 when interpolated, and a residual when the last of them says one follows."""
        predicted = [self.predict_b_vector(row, column, d) for d in (0, 1)]
        directions = {"forward": [0], "backward": [1], "interpolated": [0, 1]}[kind]
        averaged = len(directions) == 2
        fits = not averaged or self.even_chroma(predicted[1])
        if fits and self.rng.random() < self.skip_rate:
            vectors = [predicted[d] if d in directions else None for d in (0, 1)]
            prediction = self.predict_b(row, column, *vectors)
            if self.close(row, column, prediction):
                self.store_b(row, column, *[predicted[d] if d in directions else direct[d] for d in (0, 1)])
                ops.extend(self.bmvtype_ops(kind))
                self.keep_exact(row, column, *vectors, prediction)
                self.count(kind + " skipped")
                return True
        targets = [self.choose_b_target(d, averaged) if d in directions else None for d in (0, 1)]
        # Interpolated: BMV1 with nothing more leaves BMV2 unread, its difference 0.
        alone = averaged and self.rng.random() < 0.15
        if alone:
            targets[0] = predicted[0]
        self.store_b(row, column, *[targets[d] if d in directions else direct[d] for d in (0, 1)])
        prediction = self.predict_b(row, column, *targets)
        first = 1 if averaged else directions[0]  # BMV1: backward when interpolated

        def vector_ops(more):
            if averaged:
                ops_ = self.difference_ops(predicted[1], targets[1], not alone)
                ops_ += self.bmvtype_ops(kind)
                if not alone:
                    ops_ += self.difference_ops(predicted[0], targets[0], more)
                return ops_
            return self.difference_ops(predicted[first], targets[first], more) + self.bmvtype_ops(kind)
        if alone:
            ops.extend(vector_ops(False))
            coded = False
        else:
            coded = self.plan_residual(row, column, prediction, ops, vector_ops, True)
        if not coded:
            self.keep_exact(row, column, *targets, prediction)
        self.count(kind + ("" if coded else ", nothing coded"))
        return False


def rcv(structure, width, height, frames, keys=None, times=None):
    """An RCV file (ST 421 Annex L): the sequence layer, then each frame 40 ms on or at `times`, a key
    frame unless `keys` says otherwise."""
    data = struct.pack("<I", 0xC5 << 24 | len(frames)) + struct.pack("<I", 4) + structure
    data += struct.pack("<III", height, width, 0xC) + struct.pack("<III", 0, 0, 0xFFFFFFFF)
    for index, frame in enumerate(frames):
        key = keys is None or keys[index]
        data += struct.pack("<II", int(key) << 31 | len(frame), 40 * index if times is None else times[index]) + frame
    return data


def moving(width, height, count, rng):
    """`count` pictures cut from one drawn canvas at an offset that wanders an even number of samples
    a step, each with a patch drawn anew, and each step's motion in quarter samples."""
    margin = 24
    canvas = draw(width + 2 * margin, height + 2 * margin, rng, calm=False)
    chroma_width, chroma_height = (width + 1) // 2, (height + 1) // 2
    x = y = margin
    pictures, motions = [], []
    for index in range(count):
        motion = (0, 0)
        if index:
            nx = min(max(x + rng.randrange(-6, 7, 2), 0), 2 * margin)
            ny = min(max(y + rng.randrange(-6, 7, 2), 0), 2 * margin)
            motion, x, y = (4 * (nx - x), 4 * (ny - y)), nx, ny
        planes = [[row[x:x + width] for row in canvas[0][y:y + height]]]
        planes += [[row[x // 2:x // 2 + chroma_width] for row in plane[y // 2:y // 2 + chroma_height]]
                   for plane in canvas[1:]]
        for plane in planes:
            h, w = len(plane), len(plane[0])
            x0, y0 = rng.randrange(w), rng.randrange(h)
            value = rng.choice([None, rng.randrange(256)])
            for py in range(y0, min(h, y0 + rng.randint(2, 12))):
                for px in range(x0, min(w, x0 + rng.randint(2, 12))):
                    plane[py][px] = rng.randrange(256) if value is None else value
        pictures.append(planes)
        motions.append(motion)
    return pictures, motions


def decode(path, width, height, count):
    """FFmpeg's pictures of the RCV file at `path`, as raw 4:2:0, checked to be `count` and to come
    with no complaint."""
    decoded = subprocess.run(
        ["ffmpeg", "-nostdin", "-loglevel", "error", "-threads", "1", "-f", "vc1test", "-i", path,
         "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-"],
        capture_output=True, check=True)
    if decoded.stderr:
        sys.exit(f"{path}: FFmpeg said {decoded.stderr.decode(errors='replace')}")
    size = width * height + 2 * ((width + 1) // 2) * ((height + 1) // 2)
    if len(decoded.stdout) != size * count:
        sys.exit(f"{path}: FFmpeg gave {len(decoded.stdout) / size} pictures")
    return decoded.stdout


def planes_of(raw, width, height):
    """A raw 4:2:0 picture as three planes of rows."""
    chroma_width, chroma_height = (width + 1) // 2, (height + 1) // 2
    luma = [list(raw[y * width:(y + 1) * width]) for y in range(height)]
    start = width * height
    planes = [luma]
    for _ in range(2):
        planes.append([list(raw[start + y * chroma_width:start + (y + 1) * chroma_width])
                       for y in range(chroma_height)])
        start += chroma_width * chroma_height
    return planes


def write_reference(name, raw):
    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)
    with open(os.path.join(OUT, f"{name}.yuv.deflate"), "wb") as out:
        out.write(compressor.compress(raw) + compressor.flush())


def intensity_tables(scale, shift):
    """LUTY and LUTUV for LUMSCALE `scale` and LUMSHIFT `shift` (§8.3.8, Figure 67)."""
    if scale == 0:
        factor, offset = -64, 255 * 64 - shift * 2 * 64 + (128 * 64 if shift > 31 else 0)
    else:
        factor, offset = scale + 32, shift * 64 - (64 * 64 if shift > 31 else 0)
    clip = lambda v: min(max(v, 0), 255)
    return ([clip((factor * i + offset + 32) >> 6) for i in range(256)],
            [clip((factor * (i - 128) + 128 * 64 + 32) >> 6) for i in range(256)])


def mapped(planes, tables):
    """Planes with LUTY on the luma and LUTUV on both chroma planes."""
    return [[[tables[min(k, 1)][v] for v in row] for row in plane] for k, plane in enumerate(planes)]


def range_reduced(planes):
    """What a range-reduced picture codes for `planes`: their samples' distance from 128 cut to 0.38,
    so that its reconstruction, scaled up by two for display (§8.1.1.4), stays inside 0 to 255."""
    return [[[128 + round((v - 128) * 0.38) for v in row] for row in plane] for plane in planes]


def scaled_up(planes):
    """A range-reduced reconstruction as it is shown (§8.1.1.4): each sample's distance from 128 doubled."""
    return [[[min(max((v - 128) * 2 + 128, 0), 255) for v in row] for row in plane] for plane in planes]


def scaled_down(planes):
    """A reference halved toward 128 for a range-reduced picture after one that was not (§8.3.4.11)."""
    return [[[((v - 128) >> 1) + 128 for v in row] for row in plane] for plane in planes]


def raw_of(planes):
    return bytes(v for plane in planes for row in plane for v in row)


def encode_p_fixture(codes, name, spec, reached):
    """A P fixture: each P-picture predicted from FFmpeg's own decode of the pictures before it, so the
    encoder's references are the decoder's.

    A fixture of Slice 5's tools carries an 11th field, RANGERED, OVERLAP and DQUANT, and each picture a
    third: its RANGEREDFRM, intensity compensation's LUMSCALE and LUMSHIFT, VOPDQUANT, and a rate of
    intra macroblocks. Intensity compensation maps the reference (§8.3.8), and its picture is drawn
    faded by the same tables.

    Range reduction keeps two pictures for each, the reconstruction and the one shown, and FFmpeg 9.1
    gives one or the other (docs/VC1-VIDEO.md ▸ Range reduction): an I-picture as shown, and a P-picture
    as reconstructed, never scaled up. So the fixture's picture for a range-reduced P-picture is
    FFmpeg's scaled up. That holds only where FFmpeg's reference is the standard's, so the script
    refuses a range-reduced P-picture with intra blocks (FFmpeg scales those up), any P-picture after a
    range-reduced one (FFmpeg halves the reference of every range-reduced P-picture, and scales none
    up), the loop filter (FFmpeg filters an I-picture as shown, not as reconstructed), and an I-picture
    whose reconstruction leaves 64 to 191, which its picture shown cannot give back."""
    profile, width, height, loop_filter, quantizer, extended_mv, interpolation, vstransform, fastuvmc, plan = spec[:10]
    sequence_tools = spec[10] if len(spec) > 10 else {}
    sequence = (profile, width, height, loop_filter, quantizer, extended_mv, interpolation, None)
    structure = structure_c(profile, loop_filter, quantizer, extended_mv, interpolation, vstransform, fastuvmc,
                            sequence_tools.get("dquant", 0), sequence_tools.get("overlap", False),
                            sequence_tools.get("rangered", False))
    if sequence_tools.get("rangered") and loop_filter:
        sys.exit(f"{name}: FFmpeg is no reference for range reduction under the loop filter")
    # FFmpeg 9.1 reads DQUANT 2's PQDIFF and quantizes no edge at ALTPQUANT, so it decodes the stream's
    # twin under DQUANT 1 with all four edges, which the standard decodes the same.
    twin_structure = twins = None
    if sequence_tools.get("dquant") == 2:
        twin_structure = structure_c(profile, loop_filter, quantizer, extended_mv, interpolation, vstransform,
                                     fastuvmc, 1, sequence_tools.get("overlap", False),
                                     sequence_tools.get("rangered", False))
        twins = []
    rng = random.Random(name)
    drawn, motions = moving(width, height, len(plan), rng)
    path = os.path.join(OUT, f"{name}.rcv")
    size = width * height + 2 * ((width + 1) // 2) * ((height + 1) // 2)
    frames, keys, used, rounding = [], [], [], 1
    shown, reconstructed, reductions = [], [], []
    for index, entry in enumerate(plan):
        kind, pqindex = entry[:2]
        tools = dict(sequence_tools, **(entry[2] if len(entry) > 2 else {}))
        reduced = tools.get("rr", 0)
        before = reductions[-1] if reductions else 0
        if kind != "I" and before and plan[index - 1][0] != "I":
            sys.exit(f"{name} {index}: FFmpeg's reference after a range-reduced P-picture is not the standard's")
        if tools.get("ic") is not None:
            drawn[index] = mapped(drawn[index], intensity_tables(*tools["ic"]))
        target = range_reduced(drawn[index]) if reduced else drawn[index]
        if kind == "I":
            picture = Picture(codes, sequence, pqindex, rng, index, tools)
            frames.append(picture.encode(target))
            if twins is not None:
                twins.append(frames[-1])
            rounding = 1
        else:
            rounding ^= 1
            if reduced:
                reference = scaled_down(shown[-1])
            else:
                reference = shown[-1]
            if tools.get("ic") is not None:
                reference = mapped(reference, intensity_tables(*tools["ic"]))
            picture = PPicture(codes, sequence, (vstransform, fastuvmc), pqindex, kind, rng, index, rounding,
                               tools)
            frames.append(picture.encode_p(target, reference, motions[index]))
            if twins is not None:
                twins.append(picture.four_edges_twin(frames[-1]))
            if reduced and any("intra" in key for key in picture.used["macroblocks"]):
                sys.exit(f"{name} {index}: a range-reduced P-picture with intra blocks")
        keys.append(kind == "I")
        used.append(picture.used)
        reductions.append(reduced)
        stream = rcv(structure, width, height, frames, keys)
        with open(path, "wb") as out:
            out.write(stream)
        if twins is not None:
            with tempfile.NamedTemporaryFile(suffix=".rcv") as twin:
                twin.write(rcv(twin_structure, width, height, twins, keys))
                twin.flush()
                raw = decode(twin.name, width, height, len(frames))
        else:
            raw = decode(path, width, height, len(frames))
        theirs = planes_of(raw[index * size:(index + 1) * size], width, height)
        if not reduced:
            shown.append(theirs)
            reconstructed.append(theirs)
        elif kind == "I":
            # Shown as 2R − 128, which is even unless it was clipped.
            if any(v & 1 or v == 0 for plane in theirs for row in plane for v in row):
                sys.exit(f"{name} {index}: a range-reduced I-picture reconstructed outside 64 to 191")
            shown.append(theirs)
            reconstructed.append([[[(v + 128) >> 1 for v in row] for row in plane] for plane in theirs])
        else:
            shown.append(scaled_up(theirs))
            reconstructed.append(theirs)
    expected = b"".join(raw_of(planes) for planes in shown)
    for index, planes in enumerate(drawn):
        luma = [v for row in planes[0] for v in row]
        quality = psnr(luma, expected[index * size:index * size + width * height])
        print(f"{name} {index}: {plan[index]}, {quality:.1f} dB, {used[index]}")
        if quality < 14:
            sys.exit(f"{name} {index}: FFmpeg's picture is not the one drawn")
        if plan[index][0] != "I":
            reached["P modes"].add(plan[index][0])
            reached["planes"] |= set(used[index]["planes"])
            reached["ranges"].add(used[index]["range"])
            reached["types"] = [a + b for a, b in zip(reached["types"], used[index]["types"])]
            for key in ["escapes", "hybrid", "zero levels", "MB-level"]:
                reached[key] += used[index][key]
            for key, count in used[index]["macroblocks"].items():
                reached["P macroblocks"][key] = reached["P macroblocks"].get(key, 0) + count
    write_reference(name, expected)
    print(f"{name}: {len(stream)} bytes of stream, {len(plan)} pictures")


def display_order(kinds):
    """The coded pictures' indexes in the order they are shown: a B- or BI-picture at once, an anchor
    when the next anchor arrives, and the last anchor at the end."""
    order, held = [], None
    for index, kind in enumerate(kinds):
        if kind in ("B", "BI"):
            order.append(index)
            continue
        if held is not None:
            order.append(held)
        held = index
    return order + ([held] if held is not None else [])


def encode_b_fixture(codes, name, spec, reached):
    """A fixture with B-pictures: its plan in the order the pictures are coded, each B-picture after
    the two anchors it lies between, and each BI-picture an I-picture no picture predicts from. The
    pictures are drawn in the order they are shown, and each picture is coded against FFmpeg's own
    decode of the ones before it.

    An entry is a kind (I, BI, B, or a P-picture's MVMODE), PQINDEX and the picture's tools; a
    B-picture's name its MVMODE ("1mv" or "bilinear") and BFRACTION (an index into BFRACTIONS). Every
    anchor keeps its vectors inside Figure 68's bounds (PPicture.direct_fit). Without the loop filter,
    each B-picture's macroblocks with no residual are checked to be FFmpeg's samples exactly."""
    profile, width, height, loop_filter, quantizer, extended_mv, interpolation, vstransform, fastuvmc, plan, \
        sequence_tools = spec
    maximum_b = sequence_tools.get("maxb", 1)
    sequence = (profile, width, height, loop_filter, quantizer, extended_mv, interpolation, None)
    structure = structure_c(profile, loop_filter, quantizer, extended_mv, interpolation, vstransform, fastuvmc,
                            sequence_tools.get("dquant", 0), sequence_tools.get("overlap", False),
                            sequence_tools.get("rangered", False), maximum_b)
    kinds = [entry[0] if entry[0] in ("I", "BI", "B") else "P" for entry in plan]
    order = display_order(kinds)
    shown_at = {index: position for position, index in enumerate(order)}
    rng = random.Random(name)
    drawn, motions = moving(width, height, len(plan), rng)
    offsets = [(0, 0)]
    for motion in motions[1:]:
        offsets.append((offsets[-1][0] + motion[0], offsets[-1][1] + motion[1]))

    def motion(to, source):
        """The vector that predicts the picture shown at `to` from the one shown at `source`."""
        return (offsets[to][0] - offsets[source][0], offsets[to][1] - offsets[source][1])
    path = os.path.join(OUT, f"{name}.rcv")
    size = width * height + 2 * ((width + 1) // 2) * ((height + 1) // 2)
    chroma_width, chroma_height = (width + 1) // 2, (height + 1) // 2
    frames, used, rounding = [], [], 1
    states, anchors, buffered = {}, [], {}
    for index, entry in enumerate(plan):
        kind, pqindex = entry[:2]
        tools = dict(sequence_tools, maxb=maximum_b, **(entry[2] if len(entry) > 2 else {}))
        position = shown_at[index]
        if tools.get("ic") is not None:
            drawn[position] = mapped(drawn[position], intensity_tables(*tools["ic"]))
        target = drawn[position]
        picture = None
        if kind in ("I", "BI"):
            picture = Picture(codes, sequence, pqindex, rng, index, dict(tools, bi=kind == "BI"))
            frames.append(picture.encode(target))
            rounding = 1
        elif kind == "B":
            forward, backward = anchors[-2], anchors[-1]
            picture = BPicture(codes, sequence, (vstransform, fastuvmc), pqindex, tools["mode"], rng, index,
                               rounding, tools["fraction"], tools)
            frames.append(picture.encode_b(
                target, states[forward], states[backward],
                (motion(position, shown_at[forward]), motion(position, shown_at[backward])),
                buffered.get(backward, {})))
        else:
            rounding ^= 1
            previous = anchors[-1]
            if tools.get("ic") is not None:
                # Intensity compensation remaps the reference in place, for the B-pictures after it too.
                states[previous] = mapped(states[previous], intensity_tables(*tools["ic"]))
            picture = PPicture(codes, sequence, (vstransform, fastuvmc), pqindex, kind, rng, index, rounding,
                               dict(tools, anchor=True))
            frames.append(picture.encode_p(target, states[previous], motion(position, shown_at[previous])))
            buffered[index] = picture.direct
        used.append(picture.used)
        times = [40 * shown_at[k] for k in range(len(frames))]
        stream = rcv(structure, width, height, frames, [kind == "I" for kind in kinds[:len(frames)]], times)
        with open(path, "wb") as out:
            out.write(stream)
        raw = decode(path, width, height, len(frames))
        prefix = display_order(kinds[:len(frames)])
        start = prefix.index(index) * size
        theirs = planes_of(raw[start:start + size], width, height)
        if kinds[index] in ("I", "P"):
            states[index] = theirs
            anchors.append(index)
        if kind == "B" and not loop_filter:
            for (column, row), blocks in picture.exact.items():
                for block, samples in enumerate(blocks):
                    plane = 0 if block < 4 else block - 3
                    x = 16 * column + (block & 1) * 8 if block < 4 else 8 * column
                    y = 16 * row + (block >> 1) * 8 if block < 4 else 8 * row
                    limit = (width, height) if block < 4 else (chroma_width, chroma_height)
                    for r in range(8):
                        for c in range(8):
                            if x + c < limit[0] and y + r < limit[1] and theirs[plane][y + r][x + c] != samples[r][c]:
                                sys.exit(f"{name} {index}: macroblock {column}, {row} block {block} at {c}, {r} is "
                                         f"{theirs[plane][y + r][x + c]} in FFmpeg's picture, predicted "
                                         f"{samples[r][c]}")
                picture.used["exact"] += 1
    for index in order:
        position = shown_at[index]
        luma = [v for row in drawn[position][0] for v in row]
        quality = psnr(luma, raw[position * size:position * size + width * height])
        print(f"{name} {index} (shown {position}): {plan[index]}, {quality:.1f} dB, {used[index]}")
        if quality < 14:
            sys.exit(f"{name} {index}: FFmpeg's picture is not the one drawn")
        if kinds[index] == "B":
            reached["fractions"].add(used[index]["fraction"])
            reached["B modes"].add(plan[index][2]["mode"])
            reached["B planes"] |= set(used[index]["planes"])
            for key, count in used[index]["macroblocks"].items():
                reached["B macroblocks"][key] = reached["B macroblocks"].get(key, 0) + count
            reached["exact"] += used[index]["exact"]
    write_reference(name, raw)
    print(f"{name}: {len(stream)} bytes of stream, {len(plan)} pictures")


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
    p_reached = {"P modes": set(), "planes": set(), "ranges": set(), "types": [0] * 8, "escapes": 0,
                 "hybrid": 0, "zero levels": 0, "MB-level": 0, "P macroblocks": {}}
    only = set(sys.argv[1:])
    for name, sequence in FIXTURES.items():
        if only and name not in only:
            continue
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
        write_reference(name, decoded.stdout)
        print(f"{name}: {len(stream)} bytes of stream, {len(steps)} pictures")
    for name, spec in PFIXTURES.items():
        if not only or name in only:
            encode_p_fixture(codes, name, spec, p_reached)
    b_reached = {"fractions": set(), "B modes": set(), "B planes": set(), "B macroblocks": {}, "exact": 0}
    for name, spec in BFIXTURES.items():
        if not only or name in only:
            encode_b_fixture(codes, name, spec, b_reached)
    for key, value in list(reached.items()) + list(p_reached.items()) + list(b_reached.items()):
        print(f"reached {key}: {sorted(value) if isinstance(value, set) else value}")


if __name__ == "__main__":
    main()
