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
loop filter. P-pictures follow (▸ P-pictures), and B-pictures after them (▸ B-pictures).

### The sequence

A WMV3 stream's configuration (ASF's stream properties, or an RCV file's sequence layer) is STRUCT_C
(Annex J.2, Table 263): 32 bits, most significant first.

| Bits | Field | Taken |
|---|---|---|
| 0–3 | PROFILE | 0 simple, 4 main; anything else is refused |
| 4–6, 7–11 | FRMRTQ_POSTPROC, BITRTQ_POSTPROC | not used |
| 12 | LOOPFILTER | |
| 13 | reserved | must be 0 |
| 14 | MULTIRES | refused when set: FFmpeg 9.1 reads RESPIC and never uses it, so nothing could check ours |
| 15 | reserved | must be 1 |
| 16 | FASTUVMC | the simple profile must set it |
| 17 | EXTENDED_MV | the simple profile must clear it |
| 18–19 | DQUANT | 1 and 2 ▸ Macroblock quantizers; 3 is refused |
| 20 | VSTRANSFORM | no effect on an I-picture |
| 21 | reserved | must be 0 |
| 22 | OVERLAP | ▸ Overlap smoothing |
| 23 | SYNCMARKER | refused when set |
| 24 | RANGERED | ▸ Range reduction |
| 25–27 | MAXBFRAMES | above 0 ▸ B-pictures |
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

1. INTERPFRM, one bit, when FINTERPFLAG is set.
2. FRMCNT, two bits, then RANGEREDFRM, one bit, when RANGERED is set (▸ Range reduction).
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
- A run past a block's end (▸ Intra macroblocks) counts too, and so does an MQUANT outside 1 to 31
  (▸ Macroblock quantizers), which stops the picture there.
- FFmpeg checks after each macroblock too. It marks a pair last once the bits have run out, reports
  the overrun, and its error concealment fills the rest. Its pictures of damaged streams are not the
  bar.

## P-pictures

PLAN.md §M44 ▸ Slice 4: §8.3, with §8.6.2 for the loop filter and §8.7 for bitplanes. A P-picture
predicts from the picture before it, the reference: the last I- or P-picture decoded. FFmpeg's own
choices are named where the standard leaves one or FFmpeg does what the standard does not say.

### The P-picture header

Table 19, in order:

1. INTERPFRM, FRMCNT, RANGEREDFRM and PTYPE, as for an I-picture. A P-picture has no BF.
2. PQINDEX, HALFQP, PQUANTIZER, MVRANGE and RESPIC, as for an I-picture. MVRANGE (Table 75) sets
   the vector range, in quarter samples, and the size of an escaped difference:

   | MVRANGE | range x | range y | k_x | k_y |
   |---|---|---|---|---|
   | 0 (or no EXTENDED_MV) | 256 | 128 | 9 | 8 |
   | 10 | 512 | 256 | 10 | 9 |
   | 110 | 2 048 | 512 | 12 | 10 |
   | 111 | 4 096 | 1 024 | 13 | 11 |

3. MVMODE: the count of 0 bits before a 1, at most four (Tables 46 and 47). Above PQUANT 12 the
   counts 0 to 4 mean 1-MV half-sample bilinear, 1-MV, 1-MV half-sample, intensity compensation and
   mixed-MV; at 12 and below, 1-MV, mixed-MV, 1-MV half-sample, intensity compensation and 1-MV
   half-sample bilinear. Intensity compensation is followed by MVMODE2 (the same, at most three zeros,
   with no intensity compensation; Tables 49 and 50), LUMSCALE and LUMSHIFT, six bits each.
4. MVTYPEMB, a bitplane, in a mixed-MV picture: 1 marks a macroblock of four vectors.
5. SKIPMB, a bitplane: 1 marks a skipped macroblock.
6. MVTAB and CBPTAB, two bits each: which of four vector codes (Tables 246 to 249) and four CBPCY
   codes (Tables 169 to 172) the macroblocks use. VOPDQUANT follows under DQUANT 1 or 2 (▸ Macroblock
   quantizers).
7. TTMBF, one bit, when VSTRANSFORM is set, and when it is 1, TTFRM, two bits: the transform type
   of every inter block (8×8, 8×4, 4×8, 4×4 in that order). Without VSTRANSFORM every inter block is
   8×8, as if TTMBF were 1 with TTFRM 8×8.
8. TRANSACFRM, then TRANSDCTAB. A P-picture has no TRANSACFRM2.

- **Rounding control** (§8.3.7): an I-picture sets RND to 1, and each P-picture flips it before its
  macroblocks, so the first P-picture after a key picture has 0. A skipped picture leaves it alone.
- **A sample is a quarter sample** in 1-MV and mixed-MV pictures. In the two half-sample modes a vector
  difference is read in half samples and doubled. Half-sample bilinear predicts luma bilinearly; every
  other mode predicts luma bicubically. Chroma is always bilinear.
- **What a picture's macroblocks read** goes by PQUANT, not PQINDEX: the transform type codes (TTMB,
  TTBLK and SUBBLKPAT) take their high-rate table up to 4, the medium-rate one up to 12 and the
  low-rate one above. The coding sets go by PQINDEX, as in an I-picture.
- **Intensity compensation** remaps the reference first (▸ Intensity compensation).

### Bitplanes

§8.7: one bit a macroblock, in rows. INVERT (one bit), then IMODE (Table 69):

| IMODE | Mode |
|---|---|
| 10 | Norm-2 |
| 11 | Norm-6 |
| 010 | Row-skip |
| 011 | Column-skip |
| 001 | Diff-2 |
| 0001 | Diff-6 |
| 0000 | Raw |

- **Raw**: nothing more here. Each macroblock reads its own bit as its first syntax element (MVMODEBIT
  first, then SKIPMBBIT).
- **Norm-2**: with an odd number of macroblocks the first bit stands alone. The rest go in pairs, in
  rows: 0 is 00, 100 is 10, 101 is 01 and 11 is 11, the first of each pair written first.
- **Norm-6**: tiles of six bits. When the rows are a multiple of 3 and the columns are not, the tiles
  are 2 wide and 3 high, and start at column (columns mod 2). Otherwise they are 3 wide and 2 high,
  starting at row (rows mod 2) and column (columns mod 3). Each tile's bits, in rows, make a number
  from 0 to 63, its first bit the least significant, read with Table 81's code. Then each whole
  column left of the tiles by column-skip, and then the row above the tiles, if any, by row-skip, from
  the first tiled column on.
- **Row-skip**: a bit per row: 0 leaves the row all 0, and 1 is followed by the row's bits.
  **Column-skip** is the same by columns.
- **INVERT** turns every bit over afterwards in Norm-2, Norm-6, row-skip and column-skip.
- **Diff-2 and Diff-6** read as Norm-2 and Norm-6, without inverting, and each bit is then the
  exclusive-or of the one read with a prediction (§8.7.3.8): INVERT for the first bit of the plane;
  the bit above for the rest of the first column; the bit to the left for the rest of the first row;
  and elsewhere the bit to the left when it equals the one above, INVERT otherwise.

### Macroblocks

Table 29. Every macroblock is 1-MV unless MVTYPEMB marks it as 4-MV.

- **A skipped 1-MV macroblock** reads nothing but HYBRIDPRED, when its prediction asks for it (▸ Motion
  vectors). It takes the predicted vector, has no residual, and is not intra.
- **A 1-MV macroblock** reads MVDATA (▸ The vector difference), then HYBRIDPRED when asked. Then:
  - intra with nothing more: ACPRED, and no block has AC coefficients;
  - with more: ACPRED if intra, then CBPCY, from CBPTAB's code;
  - inter with more and TTMBF 0: TTMB.

  Then each of the six blocks: an intra block always (its DC is always coded), an inter one when its
  CBPCY bit is set. Here CBPCY's six bits are not predicted, as they are in an I-picture.
- **A skipped 4-MV macroblock** reads HYBRIDPRED for each of its luma blocks in turn, when asked, and
  each takes its predicted vector.
- **A 4-MV macroblock** reads CBPCY first. For each luma block in turn, a set bit reads BLKMVDATA (as
  MVDATA), and either way HYBRIDPRED follows when asked: a clear bit means the predicted vector and no
  residual. Both chroma blocks are intra when three or four luma blocks are, and inter otherwise, and
  their CBPCY bits say whether they are coded. Then, unless every block is inter and none is coded:
  - ACPRED, only when some intra block has an intra block above it or to its left (inside the
    macroblock or not; for a chroma block, the macroblock above or to the left);
  - TTMB, when TTMBF is 0 and some inter block is coded;
  - each intra block, and each coded inter block.
- **An intra block does not read HYBRIDPRED.** FFmpeg gives an intra macroblock or block a vector of 0
  without predicting one, so no bit is read for it. The standard's Table 29 puts HYBRIDPRED after MVDATA
  without saying.

### The vector difference

MVDATA (§8.3.5.2.1, Figure 50): an index from MVTAB's code, plus 1.

- **From 37 up, coefficients follow** (more), and 37 is taken off. Then 0 is a difference of 0, 35 an
  escape, and 36 an intra macroblock or block, with a difference of 0.
- **The escape** reads x in k_x bits and y in k_y bits, each one bit fewer in a half-sample mode.
- **Otherwise** the index mod 6 gives x's size class and the index ÷ 6 y's. A class c reads
  `size[c]` bits, one fewer for class 5 in a half-sample mode, with size 0, 2, 3, 4, 5, 8 and offset
  0, 1, 3, 7, 15, 31. Of the bits read, the lowest is the sign and the rest added to the offset are
  the size: the difference is `(bits >> 1) + offset`, negative when the lowest bit is 1. Class 0 is 0.

### Motion vectors

In quarter samples, a half-sample difference doubled first. Each macroblock of a 1-MV picture or
1-MV macroblock has one vector; each luma block of a 4-MV macroblock has its own. An intra macroblock
or block counts as a vector of 0 for its neighbours.

- **Candidates** (§8.3.5.3), for a 1-MV macroblock: A, the vector of the luma block just above its
  top-left block (the bottom-left block of the macroblock above); C, the vector of the block just left
  of its top-left block (the top-right block of the macroblock to the left); B, the bottom-left block of
  the macroblock above and to the right, or for the last macroblock of a row the bottom-right block of
  the one above and to the left. For a 4-MV luma block (Figure 53), A is the block above it and C the
  block to its left, in this macroblock or the next one out, and B:
  - for block 0, the bottom-right block of the macroblock above and to the left, or for the first
    macroblock of a row, of the macroblock above;
  - for block 1, the bottom-left block of the macroblock above and to the right, or for the last
    macroblock of a row, of the macroblock above;
  - for block 2, the top-right block of this macroblock; for block 3, its top-left block.

  A and B are outside the picture for a 1-MV macroblock, or blocks 0 and 1, in the first row. For a
  1-MV macroblock B is also outside when the picture is one macroblock wide. C is outside for a 1-MV
  macroblock, or blocks 0 and 2, in the first column.
- **The prediction** (Figure 54): A when C and B are both outside the picture; C when A is outside;
  0 when all three are; and otherwise the median of the three, one outside counting as 0.
- **Pull-back** (§8.3.5.3.4): where the prediction would put the macroblock wholly outside the picture,
  it is pulled in. With x and y the macroblock's place in quarter samples (16 × 4 a macroblock), and
  X and Y the picture's macroblock-aligned width and height in quarter samples, less 4: a prediction
  under −60 − x becomes −60 − x, and one over X − x becomes X − x; the same for y. For a 4-MV block,
  x and y are the block's place, and the floor is −28.
- **Hybrid prediction** (Figure 55), only when A and C are both inside the picture: if the prediction
  is more than 32 from A (|Δx| + |Δy|), a bit chooses A (1) or C (0). Otherwise, if it is more than
  32 from C, the same bit chooses. Otherwise the prediction stands.
- **The vector** is the prediction plus the difference, wrapped into −range to range − 1 (smod).

### Chroma vectors

§8.3.5.4.2. The chroma vector of a 1-MV macroblock is the luma vector halved, rounding a quarter-
sample 3 up: `(v + (v & 3 == 3 ? 1 : 0)) >> 1`, x and y alike.

- **A 4-MV macroblock** halves, in the same way, one vector made from its inter luma blocks: with four,
  the middle two summed and halved toward 0; with three, their median; with two, the two summed and
  halved toward 0. With one or none, chroma is intra.
- **FASTUVMC** then moves a chroma vector off a quarter sample, one toward 0.

### Intra blocks in P-pictures

As in an I-picture (▸ Intra macroblocks), with these differences (§8.3.6.1):

- **Neighbours count only when intra.** The DC prediction takes A and C only when those blocks are
  intra: both, and it chooses as in an I-picture, with an inter B counting as 0; one, and it is the
  prediction and its direction; neither, and the prediction is 0. A neighbour outside the picture is
  not intra. An inter block keeps a DC of 0 for its neighbours.
- **AC prediction** follows the same direction, from an intra neighbour only.
- **Every block uses the inter 8×8 scan** (Table 236), whatever ACPRED says.
- **Coding sets:** the luma block takes TRANSACFRM's intra set and the chroma blocks its inter set.
- **128 is added** after the inverse transform, before clamping, or after overlap smoothing (▸ Overlap
  smoothing).
- **A predictor at another quantizer is scaled** to the block's own (▸ Macroblock quantizers).

### Inter blocks

§8.3.6.2. An inter block's residual is coded in one 8×8, two 8×4 (top and bottom), two 4×8 (left and
right) or four 4×4 transform blocks.

- **The transform type** is TTFRM's when TTMBF is 1. Otherwise TTMB (Tables 54 to 56) gives a type, a
  level and, for 8×4 and 4×8, which halves are coded. The macroblock level gives every coded inter
  block of the macroblock that type. The block level gives it to the first coded inter block only, and
  every later one reads TTBLK (Tables 62 to 64), which gives a type and its halves the same way.
- **Which parts are coded**, when not given with the type: a 4×4 block always reads SUBBLKPAT (Tables 65
  to 67), whose value less 1 is a pattern of four bits, top-left the highest, then top-right,
  bottom-left and bottom-right. An 8×4 or 4×8 block reads Table 68's code (0 both; 10 bottom or right
  only; 11 top or left only) when its type came from TTFRM, or from TTMB's macroblock level for any but
  the first coded inter block.
- **Coefficients** come as an intra block's AC does (▸ Intra macroblocks), DC included, from
  TRANSACFRM's inter set for luma and chroma alike (Tables 78 and 79), each part read to its last pair.
  The scans are Tables 236 to 239: 8×8, 8×4, 4×8 and 4×4, each naming places in the 8 × 8 block, a part
  offset by its own corner.
- **Dequantization** as for an intra AC level, every coefficient.
- **The inverse transform** of each coded part (▸ The smaller transforms), added to the prediction and
  clamped to 0 to 255. An uncoded part, or block, is the prediction. The residual is added whole, as
  Annex A gives it 10 bits; FFmpeg on this Mac does otherwise past 9 (▸ Tests).

### The smaller transforms

Annex A. The 4-point basis (Figure 158) has rows (17 17 17 17), (22 10 −10 −22), (17 −17 −17 17) and
(10 −22 22 −10).

- **8×4** (eight wide, four high): each row by the 8-point inverse, rounded (sum + 4) >> 3, then each
  column by the 4-point one, (sum + 64) >> 7.
- **4×8**: each row by the 4-point inverse, (sum + 4) >> 3, then each column by the 8-point one, (sum +
  64) >> 7 with 1 more in the last four outputs.
- **4×4**: both by the 4-point inverse, (sum + 4) >> 3 and (sum + 64) >> 7.
- FFmpeg has shortcuts for a part with only a DC. Each gives what the full transform gives: the 8-point
  column's extra 1 never carries, since 12 times a row value is even.

### Motion compensation

§8.3.6.5. A macroblock's prediction is its 16 × 16 luma at its vector and its two 8 × 8 chroma blocks at
the chroma vector; a 4-MV macroblock predicts each 8 × 8 luma block at its own.

- **The place is clamped first** (Figures 61 and 62): the vector's whole-sample part added to the block's
  place is kept within −16 to the macroblock-aligned width (or height) for luma and −8 to half that for
  chroma, its fraction left as it was. For a 4-MV block FFmpeg clamps the block's own place to the
  macroblock's bounds, −16 to the width.
- **Samples outside the reference repeat its edge** (§8.3.2). The edge is the macroblock-aligned picture
  in these profiles, which is how the decoder keeps its planes.
- **Bicubic** (§8.3.6.5.2), for luma in every mode but half-sample bilinear. A quarter step uses
  (−4, 53, 18, −3), a half step (−1, 9, 9, −1) and three quarters (−3, 18, 53, −4), over the four samples
  around the position.
  - **In one direction only**, the sum is rounded as (S + 32 − r) >> 6 for a quarter or three-quarter
    step and (S + 8 − r) >> 4 for a half, where r is 1 − RND vertically and RND horizontally. Then
    clamped to 0 to 255.
  - **In both**, vertically first, rounded (S + 2^(shift − 1) − 1 + RND) >> shift, with shift 1 when
    both steps are halves, 5 when both are quarter or three-quarter steps, and 3 otherwise; the results
    unclamped. Then horizontally, (S + 64 − RND) >> 7, and clamped.
- **Bilinear** (§8.3.6.5.1), luma in half-sample bilinear mode, at half samples only: (a + b + 1 − RND)
  >> 1 between two samples and (a + b + c + d + 2 − RND) >> 2 at the centre of four.
- **Chroma bilinear**, at quarter samples: the four samples around the position weighted
  (4 − x)(4 − y), x(4 − y), (4 − x)y and xy, summed with 8 − RND, >> 4.

### The loop filter in P-pictures

§8.6.2, at PQUANT, with the filter of an I-picture (▸ The loop filter). Every horizontal edge of the
picture first, the 8-sample block edges before the 4-sample ones inside blocks, then every vertical edge
in the same order. FFmpeg filters a macroblock or two behind its decoding, which comes to the same
samples. Each edge is taken in halves of four samples, and which halves are filtered follows FFmpeg,
which keeps to §8.6.2's rule and none of §8.6.4.1's exceptions:

- **Each block has four quarters**, each coded or not: an intra block all four; an inter block those its
  coded parts cover (an 8×8 part all four, an 8×4 part the two beside each other, a 4×8 part the two
  above each other); a block with no residual none.
- **A block edge between two blocks** is filtered whole when either is intra or their vectors differ.
  Otherwise each half is filtered when the quarter on either side of it is coded.
- **The edge inside a block** of 8×4 or 4×4 parts (horizontal) or 4×8 or 4×4 parts (vertical) is filtered
  in each half whose quarter on either side is coded.
- **The vectors compared** are each luma block's own, and for chroma the macroblock's chroma vector
  before FASTUVMC. An intra macroblock's are 0, and so is the chroma vector of a 4-MV macroblock whose
  chroma is intra.
- The picture's own borders are not filtered.

### Skipped pictures

A P-picture of one byte or none (§8.3.1) repeats the reference, as before (▸ The picture header), and
leaves RND as it was.

## Main-profile tools

PLAN.md §M44 ▸ Slice 5: what the WMV sample on this Mac never asks for, B-pictures last.
Multiresolution and sync markers stay refused (▸ The sequence).

### Macroblock quantizers

§7.1.1.31, §7.1.3.4 and §7.1.3.5, with §8.1.3.8 and §8.1.3.9. Under DQUANT 1 or 2 a P-picture's
header carries VOPDQUANT after CBPTAB (Table 24). An I-picture of these profiles has none.

- **DQUANT 1:** DQUANTFRM, one bit; with 0, every macroblock is at PQUANT. With 1, DQPROFILE, two bits
  (Table 43): 00 all four edges; 01 two edges, then DQDBEDGE (Table 45: 00 left and top, 01 top and
  right, 10 right and bottom, 11 bottom and left); 10 one edge, then DQSBEDGE (Table 44: 00 left, 01
  top, 10 right, 11 bottom); 11 every macroblock, then DQBILEVEL, one bit.
- **ALTPQUANT:** PQDIFF, three bits, unless the profile is every macroblock with DQBILEVEL 0. ALTPQUANT
  is PQUANT + PQDIFF + 1, or with PQDIFF 7 the five-bit ABSPQ. One outside 1 to 31 makes the header
  unreadable.
- **DQUANT 2:** PQDIFF, and ABSPQ, alone. The four edges take ALTPQUANT.

Each macroblock's quantizer, MQUANT:

- **Under an edge profile,** a macroblock in the named first or last column or row takes ALTPQUANT, and
  the rest PQUANT. No bits are read.
- **Under every macroblock,** MQDIFF: with DQBILEVEL 1, one bit, 0 for PQUANT and 1 for ALTPQUANT; with
  0, three bits, PQUANT + MQDIFF, or with 7 the five-bit ABSMQ. An MQUANT outside 1 to 31 breaks the
  picture there (▸ Damage).
- **Where MQDIFF goes** (Table 29): in an intra 1-MV macroblock with no coefficients, before ACPRED; in
  a 1-MV macroblock with coefficients, after CBPCY; in a 4-MV macroblock, after its vectors, unless no
  block is intra or coded. A macroblock with nothing to dequantize reads none.

What MQUANT changes:

- **The DC:** its DCStepSize, and the DC differential's extra bits at 1 and 2.
- **The AC step:** double_quant is twice MQUANT, plus HALFQP only when the macroblock is at PQUANT as
  coded: off the named edges, under DQUANTFRM 0, or by DQBILEVEL's 0. ALTPQUANT, any MQDIFF, 0
  included, and ABSMQ take no HALFQP (§8.1.3.8). Under the non-uniform quantizer, MQUANT more in the
  level's direction.
- **ESCLVLSZ takes Table 59 at any PQUANT** once the quantizer may change within the picture
  (DQUANT_InFrame: DQUANT 2, or DQUANTFRM 1).
- **A predictor at another step is scaled** (§8.1.3.9). An intra block's DC predictor from a block at
  another DCStepSize becomes `(DC · DCSTEP_p · DQScale[DCSTEP_c] + 0x20000) >> 18`, and an AC predictor
  the same with double_quant − 1 as the step. All three DC candidates, A, B and C, are scaled before the
  direction is chosen. Equal steps leave a predictor as it is. DQScale (Table 74) is 2¹⁸ / i rounded,
  computed rather than copied, and checked against the table whole.
- **What stays at PQUANT:** the coding sets (by PQINDEX), the transform type codes, MVMODE's table, the
  loop filter and overlap smoothing.

FFmpeg 9.1 agrees on DQUANT 1. On the rest:

- **Under DQUANT 2 it quantizes no edge at ALTPQUANT.** It reads PQDIFF and ABSPQ, leaves every
  macroblock at PQUANT, and takes Table 60 from PQUANT 8, where §7.1.1.31's Case 2 puts the edges at
  ALTPQUANT. So the DQUANT 2 fixture's pictures are FFmpeg's decode of its twin under DQUANT 1 with
  all four edges (DQUANTFRM 1 and DQPROFILE 00b), which the standard decodes alike: the same pictures,
  three header bits longer.
- **An MQUANT of 0 or past 31** it reports and takes as 1, where Dirnex stops the picture there.

### Overlap smoothing

§8.5 and §8.5.1. With OVERLAP set and PQUANT 9 or more, whatever HALFQP and MQUANT: in an I-picture
every edge between two 8 × 8 blocks, luma and chroma; in a P-picture each edge between two intra blocks.

- **It works on the inverse transform's output,** before 128 is added and before clamping. Across a
  vertical edge it takes (a0, a1, b1, b0), two samples each side, and across a horizontal one
  (p0, p1, q1, q0), and gives `(M · x + r) >> 3`. M's rows are (7, 0, 0, 1), (−1, 7, 1, 1),
  (1, 1, 7, −1) and (1, 0, 0, 7). r is (r0, r1, r0, r1): 4 and 3 in a row (for a vertical edge) or column
  (for a horizontal one) numbered odd from 1 within the block, and 3 and 4 in an even one.
- **Every vertical edge in the picture first, then every horizontal one,** so a 2 × 2 corner takes the
  vertical pass's result, unclamped. The edges run over whole macroblocks; the picture's own borders
  are not smoothed.
- **Then 128 is added and the result clamped,** for every block of an I-picture and each intra block of
  a P-picture. An I-picture's DC then no longer carries the whole level (▸ Intra macroblocks), so an
  absent neighbour predicts a DC of 0 rather than `(1024 + step / 2) / step` (Figure 39).
- **The loop filter runs after it.**
- FFmpeg smooths a macroblock behind its decoding, which comes to the same samples. The fixtures match.

### Range reduction

§7.1.1.3, §8.1.1.4 and §8.3.4.11. Under RANGERED, RANGEREDFRM follows FRMCNT, and a picture with it set
is coded at half range:

- **It is shown scaled up,** `clip((v − 128) · 2 + 128)` in all three planes, and kept as decoded for
  the pictures that predict from it.
- **A P-picture scales its reference first when their RANGEREDFRMs differ:** down,
  `((v − 128) >> 1) + 128`, when only the P-picture is reduced, and up when only the reference is. That
  comes before intensity compensation, and in place: the frame keeps the scaled picture for whatever
  else predicts from it (§5.6, informative), so a P-picture reduced after a reduced one scales
  nothing.
- **The loop filter works on the picture as decoded,** before it is scaled up to be shown.

FFmpeg 9.1 departs from the standard four ways, found 2026-12-10 with minted streams:

- **It shows a range-reduced P-picture as decoded,** not scaled up: one probe's luma ran 68 to 188.
- **It halves the reference of every range-reduced P-picture,** whether the reference was reduced or
  not, and never scales one up. So a reduced P-picture after a reduced one predicts from a reference
  halved twice, and one not reduced after a reduced one from a reference never scaled back.
- **It scales up the intra blocks of a range-reduced P-picture,** and nothing else in it.
- **It scales a range-reduced I-picture up before the loop filter,** and filters the picture shown.

So the range fixture holds only what both agree on: a range-reduced I-picture with no loop filter whose
decoded picture stays within 64 to 191 (FFmpeg keeps it scaled up, and halving gives it back only
then); P-pictures, reduced or not, after an I-picture or a P-picture not reduced; reduced P-pictures with
no intra block, whose FFmpeg picture scaled up is the standard's; and only I-pictures after a reduced
P-picture. `VC1RangeTests` holds the rest to the formulas.

### Intensity compensation

§8.3.8. MVMODE 0001, then MVMODE2, LUMSCALE and LUMSHIFT (▸ The P-picture header). Figure 67's tables,
LUTY for luma and LUTUV for both chroma planes, remap the reference before the picture predicts from
it, after any range scaling:

- With LUMSCALE 0, iScale is −64 and iShift is `255 · 64 − LUMSHIFT · 128`, and `128 · 64` more when
  LUMSHIFT is above 31; otherwise iScale is LUMSCALE + 32 and iShift `LUMSHIFT · 64`, less `64 · 64`
  when LUMSHIFT is above 31.
- `LUTY[i] = clip((iScale · i + iShift + 32) >> 6)` and `LUTUV[i] = clip((iScale · (i − 128) + 128 · 64 + 32) >> 6)`.
- **In place,** as range reduction is: a picture already shown is unaffected, and a B-picture that
  predicts from the same frame would see it remapped, as §8.3.8 asks.
- FFmpeg maps each block as it fetches it, which gives the same predictions. The fixture matches,
  LUMSCALE 0 and LUMSHIFT above 31 among its pictures.

### B-pictures

§8.4, with §8.6.3 for the loop filter. A B-picture predicts from two anchors, the I- and P-pictures
around it: the one before the latest, forward, and the latest, backward, which it is shown before. It
is no reference. The decoder gives each picture as it decodes it, so a B-picture comes after the
anchor it is shown before, and the caller puts the pictures in order by their times. ASF does not time
them so, and the demuxer times them again ([WINDOWS-MEDIA.md](WINDOWS-MEDIA.md) ▸ Pictures shown out
of order). The decoder keeps three frames: the two anchors, and one for B- and BI-pictures.

- **The header** (Table 21): INTERPFRM, FRMCNT, RANGEREDFRM, PTYPE 00 and BFRACTION; then PQINDEX,
  HALFQP, PQUANTIZER and MVRANGE as for a P-picture, and no RESPIC. MVMODE is one bit: 1 for quarter
  samples, bicubic, and 0 for half samples, bilinear. DIRECTMB and SKIPMB are bitplanes (▸ Bitplanes).
  MVTAB, CBPTAB, VOPDQUANT, TTMBF and TTFRM, TRANSACFRM and TRANSDCTAB follow as in a P-picture. There
  is no intensity compensation.
- **ScaleFactor** (Figure 70) is BFRACTION's numerator times 256, 128, 85, 64, 51, 43, 37 or 32 for a
  denominator of 1 to 8: 128 for 1/2, 85 for 1/3, 224 for 7/8.
- **A BI-picture** is BFRACTION 1111111 followed by an I-picture's header from BF on, and an
  I-picture's macroblocks, overlap and loop filter. It goes into the B-pictures' frame, so neither
  anchor changes.
- **RND** (§8.3.7) is 1 after an I- or BI-picture, flipped by each P-picture, and kept by a B-picture.
  FFmpeg agrees, a B-picture after a BI-picture included.
- **A B-picture without two anchors before it gives nothing,** at the start or after a seek, as FFmpeg
  skips one. A BI-picture needs none.

**The macroblock** (Table 30):

- DIRECTBBIT and SKIPMBBIT come first, when their planes are raw.
- **A direct macroblock** ends there when skipped. Otherwise CBPCY, MQDIFF, TTMB when TTMBF is 0, and
  its coded blocks follow.
- **Any other** reads BMV1 unless skipped. BMV1's intra index (▸ The vector difference) makes it intra,
  read as an intra macroblock of a P-picture is (▸ Intra blocks in P-pictures). Otherwise BMVTYPE
  follows (Table 57), skipped or not: 0 is backward when ScaleFactor is 128 or more, and forward below
  it; 10 is the other one; 11 is interpolated. A skipped macroblock ends there.
- **Interpolated:** BMV1 is the backward vector's difference. When it says more follows, BMV2 does, the
  forward one's; else the forward difference is 0 and nothing follows. The last of the two says
  whether a residual does.
- **The residual** is a one-vector P macroblock's: CBPCY, MQDIFF, TTMB when TTMBF is 0, and the coded
  blocks.

**The vectors:**

- **Direct mode** (§8.4.5.4) takes the latest anchor's vector at the macroblock's place: a P-picture's
  one vector, or a four-vector macroblock's luma vectors combined as for its chroma (▸ Chroma vectors);
  0 for an intra macroblock, one with three or four intra blocks, and every macroblock of an
  I-picture. **In the main profile Figure 68 pulls it back before it is kept:** its whole samples plus
  8 × the macroblock's column are held within −8 and 8 × the macroblocks across, its fraction kept,
  and the same down the rows. The standard's bound is in eighths of a macroblock, as written.
- **Figure 69 scales it toward each anchor:** forward by ScaleFactor, backward by ScaleFactor − 256,
  as `(v · s + 128) >> 8` in quarter samples and `2 · ((v · s + 255) >> 9)` in half samples. Each is
  then pulled back to keep the macroblock within −60 and 64 × the macroblocks across − 4, in quarter
  samples, less 64 × its column; the same down the rows.
- **A decoded vector** is predicted as a one-vector P-picture's is (▸ Motion vectors), with no
  HYBRIDPRED, from one of two contexts, forward and backward. In the main profile the prediction is
  pulled back (§8.4.5.8) to −28 through 32 × the macroblocks across − 4, less 32 × the column, in half
  the quarter samples. The difference is added, doubled in half samples, and wrapped into the range.
- **What each macroblock leaves in the contexts:** a direct one both direct vectors; a forward one its
  vector and the direct backward vector; a backward one the reverse; an interpolated one both decoded
  vectors; an intra one 0 in both.

**The prediction:**

- **Figure 73 pulls each vector back before it is used:** its whole samples plus 16 × the column are
  held within −16 and 16 × the macroblocks across, its fraction kept. Chroma comes from the pulled-back
  vector by Figure 72: halved, a quarter of 3 rounded up, and under FASTUVMC an odd value moved toward
  0. It has no pull-back of its own.
- **Direct and interpolated macroblocks average the two predictions,** `(a + b + 1) >> 1`, before the
  residual is added.
- **Range reduction** (§8.4.4.14): a B-picture's RANGEREDFRM is the backward anchor's, so only the
  forward anchor may need scaling, in place as a P-picture's reference is (▸ Range reduction). When the
  backward anchor is a P-picture, it scaled the forward one already; only an I-picture leaves them
  apart.
- **Intensity compensation:** a P-picture remaps its reference in place, so the B-pictures before that
  P-picture predict from the forward anchor remapped, as §5.6 (informative) has it.
- **No overlap smoothing,** and the I-picture's loop filter at PQUANT (§8.6.3), which FFmpeg runs too.

FFmpeg 9.1 departs from the standard in three ways, found 2026-12-10 with minted streams, and the
fixtures keep clear of each:

- **It leaves Figure 68 out.** On an anchor whose vectors Figure 68 would pull back, FFmpeg's direct
  predictions matched the encoder's model without the pull-back and not with it. The decoder follows
  the standard, and the fixtures' anchors keep their vectors within the bound.
- **Under FASTUVMC it moves an odd backward chroma vector away from 0** in a direct or interpolated
  macroblock: a chroma sample came out 1 off. Its forward chroma, and a backward macroblock's, move
  toward 0. The fixtures give such macroblocks no backward vector with a quarter of 2, which is what
  makes the chroma odd.
- **It halves both anchors of a range-reduced B-picture.** The fixtures' B-pictures are never reduced,
  and `VC1BidirectionalTests` holds the standard's rule.

Two more places where the standard leaves a choice or the two look apart:

- **TTMB in a direct macroblock whose CBPCY codes no block.** FFmpeg reads it, and so does the decoder,
  so the bits line up with streams FFmpeg reads.
- **Chroma from the vector before Figure 73's pull-back.** FFmpeg makes chroma from the vector as
  decoded and clamps its place, but past the edge both read samples repeated from it: three macroblocks
  pulled back matched exactly.

## Tables

`scripts/generate_vc1_tables.py` takes them as numbers from FFmpeg 9.1, recording each file's SHA-256:

- **From `msmpeg4_vc1_data.c`:** the I-picture CBPCY code (Table 168), the four DC codes (Tables 173 to
  176), the three intra scans (Tables 233 to 235) and the inter 8×8 scan (Table 236).
- **From `vc1_vlc_data.h`:** the eight AC codes, one a set (Tables 177 to 232). For P-pictures: the four
  vector difference codes (Tables 246 to 249), the four CBPCY codes (Tables 169 to 172), TTMB (Tables
  54 to 56), TTBLK (Tables 62 to 64), SUBBLKPAT (Tables 65 to 67) and Norm-6 (Table 81) as one code.
- **From `vc1acdata.h`:** each set's run and level by index, its first-last index, and its four delta
  tables.
- **From `vc1data.c`:** Table 36, PQUANT by PQINDEX under the implicit quantizer; the transform type
  each TTBLK code stands for; and the inter 4×4 scan (Table 239).
- **From `wmv2data.c`:** the inter 8×4 and 4×8 scans (Tables 237 and 238).

The P-picture codes carry the standard's meanings as their symbols. A TTMB symbol is its row of
Table 54, with 16 added at the macroblock level: 0 is 8×8; 1, 2 and 3 are 8×4 with the bottom, the
top or both coded; 4, 5 and 6 are 4×8 with the right, the left or both; and 7 is 4×4. A TTBLK symbol
is the same number for the same type, and a SUBBLKPAT symbol is its pattern. The small codes (IMODE,
Norm-2, Table 68's three-way code) are written into the decoder from the standard.

Checks:

- **Against the standard:** Tables 168, 173, 177, 233 and 234 were compared with FFmpeg's by hand and
  match, and so were Tables 236 to 239 whole, Tables 54, 62, 63, 65 and 66 whole, and samples of
  Tables 81, 169 and 246 (scratch script, 2026-12-10). The standard numbers a 4-wide scan's places
  row × 4 + column; ours are row × 8 + column, as FFmpeg's are. The rest were not; the fixtures and
  the sample hold them to FFmpeg's decoder.
- **Every code is prefix-free.** Their lengths' Kraft sums are exactly 1, but for the two mid-rate
  sets, which are 511/512 (one 9-bit code is never used), and Norm-6, which is 8047/8192. Table 81
  builds its code from a first code that leaves `00001111` unused, a tile of three set bits in five
  bits after one escape (20 of the 32 values used), and the first code again after the other escape.
- **Every code's run and level fall inside its set's delta tables,** so neither escape reads past them.
- **FFmpeg spells the delta run tables' level-0 entry −1** in an array of unsigned bytes. No code
  decodes a level of 0, so it is never read, and it is written as 0.

## Tests

- **The WMV sample on this Mac:** all 1 344 of its pictures, 11 I and 1 333 P, through the core's ASF
  reader, match FFmpeg's byte for byte (`VC1SampleTests`, gated on `DIRNEX_ASF_SAMPLES` and FFmpeg). The
  whole run takes 16 s in a release build (`swift test -c release -Xswiftc -enable-testing`); a debug
  build stops after the first 100 pictures. The 11 key pictures alone, against FFmpeg's
  `-skip_frame nokey`, are a test of their own.
  - **The negative control:** FFmpeg's own first key picture changes in 412 055 bytes with its loop
    filter skipped, and the test holds ours to differ from that one.
  - **What the sample reaches:** PQUANT 2, 3 and 6, HALFQP, both quantizers, the high-motion and
    mid-rate intra sets and the high-motion and high-rate inter ones, both DC tables, all three escape
    modes and AC prediction. It never reaches PQUANT 1 or 8 and up, the DC escape, the low-motion sets,
    the high-rate intra set, the mid-rate inter set, the explicit quantizer, the simple profile, or a
    size of no whole macroblocks.
  - **What its P-pictures reach,** by the decoder's own count: 851 mixed, 480 half-sample bilinear and
    2 one-vector, and never half-sample bicubic or intensity compensation. MVRANGE is always 0, though
    extended vectors are on. TTMBF gives every block 8×8 in 1 312 and leaves it to the macroblock in
    21. Every bitplane is coded in the header, none raw. Of the macroblocks, 1 371 514 take four
    vectors and 4 311 950 are skipped. PQUANT runs 2 to 8, under the implicit quantizer.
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
- **Minted P-pictures** (`VC1DecoderTests`): five more RCV files of eight pictures, an I-picture first,
  whose P-pictures are predicted from FFmpeg's own pictures of the ones before. The pictures move a
  window over a larger drawing, in whole and half samples, with a new patch put in each time. They
  reach:
  - all four motion modes, every bitplane coding (raw, Norm-2, Norm-6, row skip, column skip, Diff-2
    and Diff-6) with INVERT both ways, and the four vector ranges;
  - every transform type, at the frame, macroblock and block levels, and SUBBLKPAT and Table 68's code;
  - escaped vector differences, HYBRIDPRED's bit, and levels of 0 under the non-uniform quantizer;
  - one-vector, four-vector and intra macroblocks, four-vector ones with intra blocks and with intra
    chroma, and skipped ones of both kinds;
  - the simple profile, extended vectors off, the variable-size transform off, FASTUVMC on and off, and
    sizes of no whole macroblocks, 50 × 38, 41 × 23 and one macroblock wide, 12 × 40.

  FFmpeg reads each without a message, and its P-pictures are 16 to 52 dB from those drawn. Every
  picture matches.
- **Minted streams for the main-profile tools** (`VC1DecoderTests`, PLAN.md §M44 ▸ Slice 5): seven
  more RCV files, 229 KB with FFmpeg's pictures, the same encoder grown to write each tool. They
  reach:
  - **overlap smoothing** (`p-main-overlap`, `p-simple-overlap`) in I-pictures at PQUANT 9 to 24, and
    in P-pictures at 9 to 31 with intra blocks beside each other and beside inter ones; pictures under
    PQUANT 9 in between, which leave it off; the simple profile, and 50 × 38;
  - **DQUANT 1** (`p-main-dquant`, `p-main-dquant-edges`): DQUANTFRM 0 and 1, each of the four single
    edges, the four pairs, all four, and every macroblock with DQBILEVEL both ways; PQDIFF and ABSPQ,
    ABSPQ equal to PQUANT, ALTPQUANT 31; MQDIFF 0 to 6 and ABSMQ; HALFQP beside a derived MQUANT; four
    vectors with nothing coded, which read no MQDIFF; Table 60 under DQUANTFRM 0 at PQUANT 8; the
    explicit quantizer; and 77 × 59, whose right and bottom macroblocks hang past the picture;
  - **DQUANT 2** (`p-main-dquant2`): PQDIFF 0, 3, 5 and 6, ABSPQ 2 and 31, HALFQP inside the edges,
    and Table 59 at PQUANT 8 and up. FFmpeg decodes its twin (▸ Macroblock quantizers);
  - **range reduction** (`p-main-range`) and **intensity compensation** (`p-main-intensity`, and one
    picture of `p-main-range`), LUMSCALE 0 and LUMSHIFT above 31 among them, range scaled then
    remapped.

  FFmpeg reads each without a message, and its pictures are 16 to 47 dB from those drawn. Every
  picture matches.
  - **Faults put in on purpose,** one at a time, each failed at least one test: overlap's rounding by
    row and column swapped; no horizontal edges; an I-picture's absent DC not 0 under overlap; every
    edge smoothed in a P-picture; overlap from PQUANT 10; nothing kept past a break under overlap;
    HALFQP kept for a derived MQUANT; DC predictors and AC predictors left unscaled, each alone; Table
    60 at PQUANT 8 and up once the quantizer may vary; the DC differential's extra bits at PQUANT; two
    edges' codes out of order; the right edge missed; DQUANT 2 quantizing no edge; LUTY for chroma;
    LUMSHIFT above 31 taken as positive; a reduced picture shown as decoded; every reduced P-picture
    halving its reference; and a reference never scaled up. One survived at first, a four-vector
    macroblock's MQDIFF read before its nothing-coded return, while no DQUANT fixture had such a
    macroblock under every-macroblock MQDIFF. Two pictures with no intra blocks now have five.
  - **Faults put in on purpose,** one at a time, each failed at least one fixture: HYBRIDPRED without
    C's distance; block 0's B to the right moved; B taken in a one-column picture; −60 as a block's
    pull-back; chroma prediction without RND; bilinear luma without RND; bicubic's vertical
    rounding taken as its horizontal; luma's place clamped at −8; FASTUVMC rounding down; three vectors'
    chroma as their mean; chroma intra at two intra blocks; Table 68's codes swapped; Diff's predictor
    from the left alone; a level of 0 dequantized to 0; the horizontal range a bit short at MVRANGE 2 and 3; RND kept over an
    I-picture; the loop filter blind to vectors; and the edge inside a block taken in its left half only.
- **Minted B-pictures** (`VC1DecoderTests`): five more RCV files, 290 KB with FFmpeg's pictures, of
  73 pictures in all: 36 B-pictures and 4 BI-pictures among 7 I-pictures and 26 P-pictures. The
  B-pictures are drawn in the order they are shown, between their anchors, and written in the order
  they are decoded, with each frame's time in its RCV header; the test puts the decoder's pictures in
  order by those times. They reach:
  - all 21 BFRACTIONs, both B modes, and one to three B-pictures between anchors;
  - every bitplane coding for DIRECTMB and SKIPMB;
  - direct, forward, backward and interpolated macroblocks, each skipped, with nothing coded and with a
    residual, and intra ones;
  - anchors of four-vector macroblocks, and B-pictures before an I-picture, whose direct mode takes 0
    (`b-main-modes`), and intensity compensation in the anchors (`b-main-odd`);
  - DQUANT 1's every profile in B-pictures, and an intra macroblock with nothing coded under three-bit
    MQDIFF (`b-main-dquant`);
  - BI-pictures under overlap smoothing, from PQUANT 9 and below it, a B-picture after a BI-picture,
    and RANGERED with every RANGEREDFRM 0 (`b-main-bi`);
  - the loop filter on and off, the explicit and non-uniform quantizers, VSTRANSFORM on and off,
    FASTUVMC on and off, INTERPFRM, the vector ranges, and 77 × 59 and one macroblock wide, 16 × 48.

  FFmpeg reads each without a message, and its B- and BI-pictures are 18 to 54 dB from those drawn.
  Where no loop filter runs, the encoder also holds each B-picture macroblock with no residual to
  FFmpeg's picture exactly. In a picture of no whole macroblocks it skips one whose prediction reads
  past the right or bottom: its model repeats the picture's edge there, while both decoders keep the
  samples decoded past it. Every picture matches.
  - **Faults put in on purpose,** one at a time, each failed at least one test: RND kept over a
    BI-picture, and flipped by a B-picture; BMVTYPE's codes not by the fraction; an interpolated
    macroblock's BMV1 taken as forward; TTMB read only when CBPCY codes a block; an intra macroblock's
    MQDIFF after ACPRED; the average rounded down; direct vectors kept from before an I-picture; a
    one-vector P macroblock buffering nothing, and a four-vector one buffering block 0's vector;
    Figure 68 left out, and its bound one off; Figure 69's pull-back left out; half-sample direct
    vectors scaled as quarter; §8.4.5.8's pull-back left out; Figure 73's right edge not pulled back;
    FASTUVMC away from 0; no loop filter; the forward anchor not scaled; a forward macroblock leaving 0
    as its backward context, and an intra one leaving its contexts; B in the last column taken from
    beyond it; a BI-picture decoded into an anchor's frame; ScaleFactor's 1/6 one off; and a skipped
    macroblock reading no BMVTYPE. One survived at first, the MQDIFF order, until `b-main-dquant`
    gained its nothing-coded intra macroblock; and Figure 68 left out failed nothing until a test
    called the P-picture's own buffering.
  - **One change is no fault:** chroma made from the vector before Figure 73's pull-back. The pull-back
    moves luma by whole macroblocks, so chroma's fraction is the same, and every sample it reads either
    way past the edge repeats the edge's.
- **Where FFmpeg 9.1 on this Mac is no reference,** the minted streams keep clear:
  - **A residual past 9 bits.** Annex A gives the inverse transform's output 10 bits (above −512, at
    most 511), and §8.3.6.2 adds it to the prediction and clamps. FFmpeg gives what a residual wrapped
    into −256 to 255 would: an 8×8 residual of 258 and 262 over a prediction of 2 came out 0, where the
    clamp gives 255. `-cpuflags 0` gives the same, and FFmpeg's C transform run on its own gives 262, so
    where it wraps was not found. Dirnex adds the residual whole, `VC1RuleTests` holds it to, and the
    encoder scales a residual down until it fits. It takes an edge from near 0 to near 255 predicted
    the wrong way round, and the sample never has one: all its pictures match.
  - **Four-vector chroma in a picture 32 samples wide or less.** FFmpeg fills an edge buffer for Cb
    and one for Cr 16 bytes after it, each nine rows at the chroma line's stride. A picture that narrow
    has a 16-byte chroma line on this Mac, so Cr's rows overwrite Cb's from the second down. Its Cb
    came out wrong from the second row of a block on, by about 137, and its Cr right. One-vector
    chroma takes another path, so the narrow fixture's four-vector macroblocks all have intra chroma.
  - **Range reduction, and DQUANT 2's edges** (▸ Range reduction, ▸ Macroblock quantizers).
  - **In B-pictures,** Figure 68, an odd backward chroma vector under FASTUVMC in a direct or
    interpolated macroblock, and range reduction (▸ B-pictures).
- **Rules** (`VC1RuleTests`): the headers field by field, what is refused, the four transform sizes
  against Annex A's matrix products, a residual past 9 bits, the loop filter worked by hand from
  Figure 82, and the code reader.
- **The main-profile tools' rules** (`VC1MainToolTests`): VOPDQUANT's every profile and edge, MQUANT
  by place and by MQDIFF, DQScale against Table 74 and a predictor scaled, both intensity tables
  worked from Figure 67, and overlap's rounding and its intra-only edges worked by hand.
  `VC1RangeTests` holds range reduction where FFmpeg cannot: hand-built P-pictures of nothing but
  skipped macroblocks, reduced and not, in every order after an I-picture each way, and a reduced
  I-picture under the loop filter, whose shown picture is the plain one filtered, then scaled up.
- **B-pictures' rules** (`VC1BidirectionalTests`): BFRACTION's every code and its ScaleFactor, BMVTYPE
  both sides of 1/2, Figures 68, 69, 72 and 73 and §8.4.5.8's pull-back worked by hand, a P-picture's
  own buffering through Figure 68 and a B-picture's direct vectors from it, and range reduction where
  FFmpeg cannot be the reference: B-pictures of nothing but direct, skipped macroblocks, which average
  the two anchors, after anchors whose RANGEREDFRMs differ each way and agree.
- **Damage** (`VC1DecoderTests`): a P-picture cut short is counted, and the I-picture after it decodes
  whole; an I-picture cut short under overlap keeps its frame's samples past the break; a P-picture
  with no picture before it gives nothing; a B-picture cut short is counted, and the next decodes
  whole; a B-picture with fewer than two anchors before it gives nothing. Bytes at random, over seven
  fixtures' headers, two with B-pictures, never read past a buffer.

## Speed

An I-picture of the sample, 2 560 × 1 440, takes 14 ms (11 in 0.15 s, the target built `-O`).

The whole sample, 1 344 pictures, decodes in 11 s through `VC1VisualDecoder` in a debug build of the
tests (the target built `-O` there too): 8.2 ms a picture on average, 8.5 the median, 10.0 at the 95th
percentile and 15.2 at most, 4.9 times real time at 25 pictures a second. Writing a picture into a
two-plane buffer adds 0.07 ms. FFmpeg decodes the sample at 214 pictures a second on one thread (PLAN.md
§M44 ▸ Probed 2026-12-09), 4.7 ms a picture.
