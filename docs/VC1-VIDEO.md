# VC-1 video (WMV3)

What `DirnexCore`'s VC-1 decoder (the `VC1Video` target) does with WMV3, VC-1's simple and main
profiles (PLAN.md §M44). The decoding process is written from SMPTE ST 421:2013, VC-1's bitstream and
decoding process, and FFmpeg 9.1's decoder is the oracle: its pictures are the bar, byte for byte.

- **ST 421:2013 may be used.** SMPTE opened its library on 2026-06-17. The document's front matter,
  read 2026-12-09, holds a copyright line ("© SMPTE 2003-2013 – All rights reserved"), a notice on
  intellectual property and one on patents, whose holders have filed statements to license on
  reasonable terms. Nothing in it, or on the library's pages, limits AI use or commercial use, which
  is what PLAN.md §M43 ▸ Decided 2026-12-08 asks of a source.
- **FFmpeg's decoder is LGPL,** so its C is not read to be translated. Where the standard leaves a
  choice, or FFmpeg does something the standard does not say, FFmpeg's behaviour is written down here
  in our own words, and the Swift is written from this file.
- **A table taken from FFmpeg comes over as numbers alone,** through a script that records its
  source's SHA-256, and NOTICE credits it (▸ Tables).

Section numbers below are ST 421:2013's. Its PDF pages run 20 ahead of the document's own page numbers.

## Key pictures

PLAN.md §M44 ▸ Slice 3: the sequence and picture headers, intra macroblocks, the transform and the
loop filter. P- and B-pictures give no picture yet.

### The sequence

A WMV3 stream's configuration (ASF's stream properties, or an RCV file's sequence layer) is STRUCT_C
(Annex J.2, Table 263): 32 bits, most significant first.

| Bits | Field | Taken |
|---|---|---|
| 0–3 | PROFILE | 0 simple, 4 main; anything else is refused |
| 4–6, 7–11 | FRMRTQ_POSTPROC, BITRTQ_POSTPROC | not used |
| 12 | LOOPFILTER | |
| 13 | reserved | must be 0 |
| 14 | MULTIRES | refused when set |
| 15 | reserved | must be 1 |
| 16 | FASTUVMC | the simple profile must set it |
| 17 | EXTENDED_MV | the simple profile must clear it |
| 18–19 | DQUANT | 3 is refused; 1 and 2 are refused for now |
| 20 | VSTRANSFORM | no effect on an I-picture |
| 21 | reserved | must be 0 |
| 22 | OVERLAP | refused when set |
| 23 | SYNCMARKER | refused when set |
| 24 | RANGERED | refused when set |
| 25–27 | MAXBFRAMES | refused unless 0 |
| 28–29 | QUANTIZER | implicit, explicit, non-uniform, uniform |
| 30 | FINTERPFLAG | |
| 31 | reserved | must be 1 |

- **FFmpeg reads the reserved bits as tools of WMV3's past,** so one with the other value is refused
  rather than ignored:
  - PROFILE is two bits to FFmpeg, then two flags: an old interlaced mode, which it refuses, and
    sprites, which change the header's layout. Both are 0 in these profiles.
  - Bit 13 switches I-pictures to an older intra coding (its `IntraX8`).
  - Bit 15 clear makes it use another inverse transform and scan order, and read 16 more bits.
  - Bit 21 set it refuses.
  - Bit 31 clear changes how a P-picture's transform subblocks are read.
- **Bytes after the four are not read.** The WMV sample on this Mac carries five, and FFmpeg reads
  four.
- **Sync markers are refused though nothing here needs them on a key picture,** because FFmpeg does
  not read them: no decode could check ours.
- **A size outside 2 to 8 192 is refused.** Pictures are decoded in whole macroblocks of 16 × 16, and
  cut to the sequence's size at the end. A chroma plane is half the width and height, rounded up.

### The picture header

§7.1.1, Tables 16 and 17, for an I-picture of these profiles, in order:

1. INTERPFRM, one bit, when FINTERPFLAG is set. RANGEREDFRM would follow when RANGERED is.
2. FRMCNT, two bits.
3. PTYPE (Tables 33 and 34): with no B-pictures in the sequence, 0 is I and 1 is P. With them, 1 is
   P, 01 is I and 00 is B, and a B-picture's BFRACTION follows (Table 40): three bits, or seven when
   the three are all ones. Its 1111111 marks a BI-picture, coded as an I-picture and never a reference,
   and 1111110 is reserved.
4. BF, seven bits, the buffer fullness, not used.
5. PQINDEX, five bits. 0 is reserved. Under the implicit quantizer it maps to PQUANT through Table 36,
   and the quantizer is uniform up to 8 and non-uniform above. Under the others PQUANT is PQINDEX.
6. HALFQP, one bit, when PQINDEX is 8 or less: the AC step is PQUANT and a half.
7. PQUANTIZER, one bit, under the explicit quantizer: 1 uniform, 0 non-uniform.
8. MVRANGE (Table 37: 0, 10, 110 or 111), when EXTENDED_MV is set. An I-picture does not use it.
9. RESPIC, two bits, when MULTIRES is set.
10. TRANSACFRM, then TRANSACFRM2 (Table 39: 0, 10 or 11): the coding set index for chroma, then luma.
11. TRANSDCTAB, one bit: the high-motion DC codes rather than the low-motion ones.

The macroblocks follow at once. An I-picture of these profiles has no bitplanes; those start with
P-pictures (Slice 4).

**A picture of one byte or none is a skipped one** (Annex L.3), which repeats the reference. Dirnex
gives the reference picture again. FFmpeg gives nothing for it when the sequence has no B-pictures,
and leaves the showing of the earlier picture to the container's timing.

### Intra macroblocks

Macroblocks run in rows, left to right. Each holds four 8 × 8 luma blocks (top left, top right, bottom
left, bottom right) and one each of Cb and Cr.

- **CBPCY** (§8.1.2.1, Table 168 for its code) gives six bits, luma's four first. A chroma bit is
  that block's coded flag. A luma bit is the exclusive-or of the coded flag with a prediction from the
  neighbouring luma blocks: with *a* the block to the left, *b* the one above that and *c* the one
  above, the prediction is *a* when *b* equals *c*, and *c* otherwise. A block outside the picture
  counts as not coded. For one bit each that is the same as *c* when *b* equals *a*, and *a*
  otherwise; a fault put in that way changed no picture.
- **ACPRED**, one bit: whether the macroblock's blocks predict their first row or column of AC
  coefficients.
- **Each block's DC difference** (§8.1.3.1) has its code from TRANSDCTAB's tables, luma or chroma
  (Tables 173 to 176). Symbol 0 is a difference of 0. The last symbol, 119, is an escape: the size
  follows in 10 bits at PQUANT 1, 9 at 2 and 8 above. Otherwise, at PQUANT 1 the size is four times the
  symbol, plus two more bits, less 3; at PQUANT 2 twice the symbol, plus one more bit, less 1; above,
  the symbol itself. A sign bit follows any size but 0.
- **The DC prediction** (§8.1.3.2) takes the quantized DCs of the blocks above (A), above-left (B) and
  to the left (C), in the same plane. One outside the picture stands for (1 024 + step ÷ 2) ÷ step, B
  too when either A or C is outside. When |B − A| ≤ |B − C|, the prediction is C and its direction is
  left; otherwise it is A, from the top. The quantized DC is the prediction plus the difference, and
  its value is that times the DC step: twice PQUANT at 1 and 2, 8 at 3 and 4, and PQUANT ÷ 2 + 6 above.
- **AC coefficients follow when the block is coded** (§8.1.3.4, Figure 41): run-level pairs until one
  marked last. Each index of the set's code gives a run, a level and, from a set's first-last index on,
  the last mark, then a sign bit. The set's last index is an escape, followed by its mode (Table 58):
  - **1**, mode 1: another index, whose level grows by the delta level for its run (from the last or
    not-last table by its own mark), then a sign bit.
  - **01**, mode 2: another index, whose run grows by the delta run for its level, plus 1, then a
    sign bit.
  - **00**, mode 3: a last bit, then run, sign and level in fixed-length fields. The picture's first
    mode-3 escape carries the fields' sizes first: the level's by Table 59 below PQUANT 8 (three bits
    for 1 to 7, or 000 and two more bits for 8 to 11) or Table 60 from 8 (2 to 8, by the count of
    zeros before a 1, at most six), then the run's, two bits plus 3. They hold for the rest of the
    picture.

  A pair whose run would pass the 64th coefficient ends the block and marks the picture damaged; the
  rest of the macroblock is read on from there, as FFmpeg does.
- **The coding sets** (Tables 71 and 72): luma takes an intra set by TRANSACFRM2, chroma an inter set
  by TRANSACFRM. Index 0 is the high-rate sets when PQINDEX is 8 or less and the low-motion ones above;
  1 is the high-motion sets and 2 the mid-rate ones.
- **The scan** (Table 73) places the pairs: the normal scan without AC prediction, and with it the
  horizontal scan for a block predicted from the top and the vertical scan for one from the left
  (Tables 233 to 235). A scan names each place as row × 8 + column.
- **AC prediction** (§8.1.3.7): with ACPRED set, the block's first row gains the quantized first row
  of the block above when the DC came from the top, or its first column gains the first column of the
  block to the left when it came from the left. A neighbour outside the picture adds nothing. This
  holds for a block with no AC coded, too. Every block's first row and column, after prediction, are
  kept for the blocks after it.
- **Dequantization** (§8.1.3.8): each AC level times twice PQUANT plus HALFQP, and under the
  non-uniform quantizer PQUANT more in the level's direction.
- **The inverse transform** (▸ below), then the samples clamped to 0 to 255. A simple- or main-profile
  I-picture without overlap smoothing adds no 128 (§8.1.3.10): its DC carries the whole level.

### The inverse transform

§8.1.3.10 and Annex A: exact in integers, so every decoder gives the same samples.

- The 8-point basis is the matrix of Figure 157, whose rows are (12 12 12 12 12 12 12 12),
  (16 15 9 4 −4 −9 −15 −16), (16 6 −6 −16 −16 −6 6 16), (15 −4 −16 −9 9 16 4 −15),
  (12 −12 −12 12 12 −12 −12 12), (9 −16 4 15 −15 −4 16 −9), (6 −16 16 −6 −6 16 −16 6) and
  (4 −9 15 −16 16 −15 9 −4).
- Each row of coefficients is transformed first, rounded as (sum + 4) >> 3. Then each column, rounded
  as (sum + 64) >> 7, with 1 more in the column's last four outputs.
- Dirnex computes it by butterflies; a test holds them to the plain matrix product on random blocks.
- A DC of 1 024 alone gives 144 everywhere, so the absent neighbour's DC prediction is not mid-grey.

### The loop filter

§8.6, at PQUANT, when LOOPFILTER is set. In an I-picture every 8 × 8 block edge inside the plane is
filtered, the plane taken in whole macroblocks: every horizontal edge first, top to bottom, then every
vertical one. The plane's own borders are not. Luma and both chroma planes are filtered alike.

- An edge is filtered in segments of four sample pairs across it. The third pair is filtered first,
  and only when it was filtered are the other three.
- For a pair, with P1 to P4 the four samples before the edge and P5 to P8 the four after (Figures 82
  and 83): a0 = (2·(P3 − P6) − 5·(P4 − P5) + 4) >> 3. When |a0| < PQUANT, a1 and a2 are the same over
  P1 to P4 and P5 to P8, and a3 the smaller of their sizes. When a3 < |a0|, the move is
  5·(sign(a0)·a3 − a0) ÷ 8, truncated, and clip is (P4 − P5) ÷ 2, truncated. When clip is not 0, the
  move is kept between 0 and clip, P4 loses it and P5 gains it. The pair was filtered only then.
- FFmpeg filters as it goes, a macroblock behind, which for an I-picture comes to the same samples.

### Damage

- Bits that run out, or bits no code holds, stop the picture at that macroblock. The macroblocks after
  it keep what that frame last held, and the picture counts as damaged.
- A run past a block's end (▸ Intra macroblocks) counts too.
- FFmpeg checks after each macroblock too. It marks a pair last once the bits have run out, reports
  the overrun, and its error concealment fills the rest. Its pictures of damaged streams are not the
  bar.

### Tables

`scripts/generate_vc1_tables.py` takes them as numbers from FFmpeg 9.1, recording each file's SHA-256:

- **From `msmpeg4_vc1_data.c`:** the I-picture CBPCY code (Table 168), the four DC codes (Tables 173 to
  176) and the three intra scans (Tables 233 to 235).
- **From `vc1_vlc_data.h`:** the eight AC codes, one a set (Tables 177 to 232).
- **From `vc1acdata.h`:** each set's run and level by index, its first-last index, and its four delta
  tables.
- **From `vc1data.c`:** Table 36, PQUANT by PQINDEX under the implicit quantizer.

Checks:

- **Against the standard:** Tables 168, 173, 177, 233 and 234 were compared with FFmpeg's by hand and
  match. The rest were not; the fixtures and the sample hold them to FFmpeg's decoder.
- **Every code is prefix-free.** Their lengths' Kraft sums are exactly 1, but for the two mid-rate
  sets, which are 511/512: one 9-bit code is never used.
- **Every code's run and level fall inside its set's delta tables,** so neither escape reads past them.
- **FFmpeg spells the delta run tables' level-0 entry −1** in an array of unsigned bytes. No code
  decodes a level of 0, so it is never read, and it is written as 0.

### Tests

- **The WMV sample on this Mac:** its 11 key pictures, through the core's ASF reader, match FFmpeg's
  `-skip_frame nokey` byte for byte (`VC1SampleTests`, gated on `DIRNEX_ASF_SAMPLES` and FFmpeg).
  - **The negative control:** FFmpeg's own first key picture changes in 412 055 bytes with its loop
    filter skipped, and the test holds ours to differ from that one.
  - **What the sample reaches:** PQUANT 2, 3 and 6, HALFQP, both quantizers, the high-motion and
    mid-rate intra sets and the high-motion and high-rate inter ones, both DC tables, all three escape
    modes and AC prediction. It never reaches PQUANT 1 or 8 and up, the DC escape, the low-motion sets,
    the high-rate intra set, the mid-rate inter set, the explicit quantizer, the simple profile, or a
    size of no whole macroblocks.
- **Minted streams for the rest** (`VC1DecoderTests`). FFmpeg has no VC-1 encoder, so
  `scripts/generate_vc1_fixtures.py` is one: I-pictures written from this file, over pictures it draws
  (gradients, rectangles at the extremes, a checkerboard and noise, and every fourth picture the
  gradient alone), choosing at random among the codings the standard allows. Five RCV files (Annex L)
  of eight pictures each reach:
  - PQUANT 1 to 31, HALFQP, and the implicit, explicit, uniform and non-uniform quantizers;
  - all eight coding sets and both DC tables, and the DC escape;
  - all three escape modes; both shapes of Table 59's code and both ends of Table 60's (sizes 2 and
    8); run sizes 3 to 6;
  - AC prediction, the simple profile, the loop filter off, INTERPFRM and MVRANGE;
  - sizes of no whole macroblocks, 50 × 38 and 41 × 23.

  FFmpeg reads each file without a message, and its pictures are 24 to 54 dB from those drawn, so it
  read what the encoder meant. Every picture matches.
  - **Faults put in on purpose,** one at a time, each failed at least one fixture: no 1 in the
    transform's last rows; Table 60 at PQUANT 8; a DC offset at PQUANT 1; the not-last delta table for
    a last pair, in mode 1 and in mode 2; Table 60 one short; the horizontal and vertical scans
    swapped; no CBPCY prediction; no added PQUANT under the non-uniform quantizer; an absent above-left
    DC of 0; and the loop filter off.
- **Rules** (`VC1RuleTests`): the headers field by field, what is refused, the transform against the
  matrix product, the loop filter worked by hand from Figure 82, and the code reader.

### Speed

An I-picture of the sample, 2 560 × 1 440, takes 14 ms (11 in 0.15 s, the target built `-O`).
