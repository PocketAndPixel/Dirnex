# MS-MPEG-4 v3 and WMV1

What `DirnexCore` does with Microsoft's MPEG-4 version 3 (PLAN.md §M45), the picture in many ASF files
and in AVI files tagged DivX 3, and with WMV1, Windows Media Video 7, which is version 3 with the
changes [▸ WMV1](#wmv1) lists. It is H.263 and early MPEG-4 Part 2 with codes of its own, and VC-1
inherited most of those codes (PLAN.md §M45 ▸ Probed). It has no published specification. FFmpeg's
decoder is the reference, and its licence is the LGPL, so the core must not become a work based on its
code (PLAN.md §M43 ▸ Decided 2026-12-08):

- FFmpeg's process is written down here first, in our own words, as behaviour, with no code.
- The Swift is written from this file, not translated from FFmpeg's C.
- A table taken from FFmpeg comes over as numbers alone, through a script that records its source's
  SHA-256, and NOTICE credits it.

Read 2026-12-10 in FFmpeg 9.1 (tag `n9.1`): `libavcodec/msmpeg4dec.c`, `msmpeg4.c`, `msmpeg4data.c`,
`h263dec.c`, `h263.c`, `h263.h`, `mpeg4video.c`, `mpegvideo.c`, `mpegvideo_dec.c`,
`mpegvideo_motion.c`, `mpegvideo_unquantize.c`, and `ff_mpeg4_pred_ac` in `mpeg4videodec.c`. FFmpeg
registers the decoder as `msmpeg4`, "MPEG-4 part 2 Microsoft variant version 3", and WMV1 as `wmv1`,
"Windows Media Video 7", from the same code; WMV1 was read 2026-12-11 in the same files. Versions 1 and
2 share it too, and are not described here. Where Dirnex does something other than FFmpeg, the entry
says so.

The bits are read from the top of each byte down. A packet holds one picture, with no start code and
no marker anywhere in it, and the container gives the picture's width and height.

The decoder, `MSMPEG4Decoder`, sits in the `VC1Video` target beside VC-1's, whose codes it reads, and
takes the inverse transform and the scans from `MPEG4Video` (PLAN.md §M45 ▸ Slice 1).

## Pictures

- **Two kinds:** key pictures (I) and predicted pictures (P), each predicted from the picture before.
  There are no B-pictures, so pictures come out in the order they are stored.
- **A picture covers whole macroblocks**, 16 × 16 luma and two 8 × 8 chroma blocks, and is cut to the
  container's size when shown. Prediction reads the whole macroblock area of the picture before, and
  past its edge the edge samples repeat (▸ P-pictures ▸ Prediction).
- **A packet too small to be a picture is passed over**, giving no picture: one whose bits, times
  eight, are fewer than the picture's macroblocks. That is fewer than one byte for each 64
  macroblocks, and covers the empty packets some files hold for a dropped picture.
- **A P-picture before any key picture** is predicted by FFmpeg from a mid-grey picture. Dirnex gives
  no picture until a key picture has been decoded, as its other decoders do.

## The picture header

1. **The kind**, 2 bits: 0 a key picture, 1 a P-picture. The other two values are refused.
2. **The quantiser**, 5 bits. Zero is refused.
3. **A key picture then has:**
   - **The slice code**, 5 bits. Below 23 it is refused; otherwise each slice is the macroblock rows
     divided by (the code less 22), rounded down (▸ Slices).
   - **The chroma table**, then **the luma table**, each 0, 1 or 2, coded `0`, `10` and `11`
     (▸ Coefficients).
   - **The DC table**, 1 bit (▸ DC).
4. **A P-picture then has:**
   - **The skip flag**, 1 bit: whether each macroblock starts with a bit saying it is skipped.
   - **The table**, 0, 1 or 2 coded as above, for luma and chroma alike.
   - **The DC table**, 1 bit.
   - **The vector table**, 1 bit (▸ P-pictures ▸ Vectors).

The macroblocks follow at once, in rows from the top left.

### The end of a key picture

After a key picture's last macroblock, FFmpeg counts the bits left in the packet:

- **17 to 24 bits left:** they hold the frame rate (5 bits, not used), the bit rate in KiB a second
  (11 bits, not used) and **the rounding flip-flop** (1 bit), which the P-pictures up to the next key
  picture follow (▸ P-pictures ▸ Rounding).
- **Fewer than 17:** the flip-flop is off.
- **25 or more:** they are passed over, and the flip-flop stays as it was.

## Slices

A key picture's slice code divides it into bands of whole macroblock rows, and the P-pictures that
follow it keep that division until the next key picture. A band is as tall as the rows divided by the
slices, and the last one takes the rows left over. Before the first key picture, a picture is one band.

Nothing in the bits marks where a band starts. A band changes three things:

- **At its first row, DC prediction takes the blocks above as absent** (▸ DC).
- **The first rows and columns kept for AC prediction above it are cleared** at its start, so nothing
  is predicted across it from above (▸ AC prediction).
- **Vector prediction takes its first row as the picture's first** (▸ P-pictures ▸ Vectors).

Prediction from the left is never cut, since every band starts at the left edge. The coded block
prediction of key pictures reads across bands (▸ The macroblock in a key picture).

## The macroblock in a key picture

1. **The block pattern:** a code of 64 symbols, ST 421's I-picture CBPCY code (`VC1Tables`), each a
   6-bit value whose top bit is luma block 0 and whose bottom is Cr. A set bit says the block has AC
   coefficients.
2. **The four luma bits are predicted.** Each is the coded bit exclusive-or'd with a prediction, and
   the result is kept for the blocks after it. With A the block to the left, B the one above-left and C
   the one above, the prediction is A's bit when B's equals C's, else C's. A block outside the picture
   has a bit of 0. The chroma bits are used as coded.
3. **The AC prediction flag**, 1 bit, for all six blocks.
4. **The six blocks**, luma 0 to 3 (top left, top right, bottom left, bottom right), then Cb, then Cr:
   each a DC (▸ DC), then, if its pattern bit is set, AC coefficients (▸ Coefficients), then AC
   prediction (▸ AC prediction).

## DC

- **The DC difference is a code of 120 symbols:** ST 421's DC codes (`VC1Tables`), low-motion when the
  picture's DC table is 0 and high-motion when 1, luma for blocks 0 to 3 and chroma for 4 and 5.
  Symbol 119 is an escape, followed by an 8-bit magnitude. Any other nonzero symbol is the magnitude.
  A nonzero magnitude is followed by a sign bit, 1 negative.
- **The DC step** for the luma and for the chroma blocks comes from the quantiser through two tables
  (▸ Tables). FFmpeg calls the luma one "old", and decodes version 3 with it unless told the stream
  needs no workarounds, which it is not by default.
- **The prediction:** each block keeps its DC level times its own step. For a block, the kept values
  of A (left), B (above-left) and C (above) are each divided by this block's step, adding half the
  step first and rounding toward zero. If the distance from A to B is at most the distance from B to C,
  the prediction is C, from above. Otherwise it is A, from the left. The DC level is the prediction
  plus the difference. A negative kept value, which only a negative DC level leaves, divides otherwise
  in FFmpeg when the step is not 8, by a multiplication meant for positive numbers. Dirnex rounds it
  toward zero too.
- **Absent neighbours:** a block outside the picture, or one in a macroblock that is not intra, keeps
  1024. At a band's first row, blocks 0 and 1 and both chroma blocks take B and C as 1024, whatever is
  kept above.
- **What FFmpeg refuses:** a DC level above 256 times the step is a damaged macroblock. A negative one
  is reported and kept.
- **The direction** found here also picks the AC prediction and the scan (▸ AC prediction).

## Coefficients

- **The six tables:** each picture names a table 0, 1 or 2 for intra luma blocks and one for chroma and
  inter blocks (in a P-picture, the same one). They are VC-1's coding sets (ST 421 §8.1.3.4), checked
  code for code against FFmpeg's on 2026-12-10, escapes' tables included:

  | Table | Intra luma | Chroma and inter |
  |---|---|---|
  | 0 | low-motion intra | low-motion inter |
  | 1 | high-motion intra | high-motion inter |
  | 2 | mid-rate intra | mid-rate inter |

  The mid-rate sets are MPEG-4's intra and H.263's inter codes.
- **A symbol** is a run of zeros, a level and whether it is the block's last, followed by a sign bit.
  The last symbol of each set is the escape.
- **After an escape, one bit or two say which:**
  - `1`: a second symbol follows, and its level grows by the largest level its run has in the set
    (VC-1's delta level, for last and not-last symbols apart). Then its sign bit.
  - `01`: a second symbol follows, and its run grows by the largest run its level has in the set
    (VC-1's delta run), and by one more **except in intra blocks**. Then its sign bit. VC-1 always
    adds the one; MS-MPEG-4's later versions do too.
  - `00`: a last bit, a 6-bit run, and an 8-bit level in two's complement. A level of 0 is possible
    here, and is dequantised as negative (▸ Inverse quantisation).
- **Places:** an intra block's first symbol lands at place 1 plus its run, an inter block's at place 0
  plus its run, each next one at the place after the last plus its run. The scan turns a place into a
  position in the block: MPEG's zigzag, or in an intra block with AC prediction the alternate scans
  (▸ AC prediction).
- **Past the end:** a last symbol landing past place 63, or any other symbol landing on place 63 or
  past it, ends the block there, and its coefficient is dropped. FFmpeg reports it and decodes on, so
  after a symbol that was not the last, the block's remaining symbols are read as the next block's.
  Dirnex does the same and counts the picture as damaged.

## AC prediction

Every intra block keeps its first row and its first column after prediction, as levels before
inverse quantisation: seven values each, leaving out the DC.

- **With the flag set,** a block predicted from the left adds the left block's first column to its
  own, and one predicted from above adds the above block's first row to its own. Its coefficients are
  read in the alternate vertical scan when predicted from the left, and the alternate horizontal one
  when from above, MPEG-4's two.
- **With the flag clear,** nothing is added, and the scan is the zigzag. The block still keeps its row
  and column.
- **A neighbour not there gives zeros:** one outside the picture, one in a macroblock that is not
  intra, and one above the first row of a band (▸ Slices).
- **A block with no AC coefficients coded** still takes the prediction when the flag is set.

MPEG-4 rescales a neighbour's values when its quantiser differs. Version 3 has one quantiser in a
picture, and a neighbour from an earlier picture never takes part, so the rescaling never happens.

## Inverse quantisation and the transform

- **Intra blocks:** the DC level is multiplied by its step. Each nonzero AC level *L* becomes
  2*Q* × *L* + *A* when positive and 2*Q* × *L* − *A* when negative, with *Q* the quantiser and *A* the
  quantiser less one, made odd by setting its lowest bit. The block's inverse DCT, clamped to 0…255,
  is the picture.
- **Inter blocks:** each level read becomes 2*Q* × *L* + *A* when positive, and 2*Q* × *L* − *A* when
  zero or negative. The inverse DCT is added to the prediction and clamped. A block whose pattern bit
  is clear is the prediction alone.
- **The inverse DCT is Dirnex's own** (`MPEG4Video`'s, PLAN.md §M43 ▸ P0), not FFmpeg's. Neither is
  defined in integers, so the two part by a few levels in a few samples (▸ Tests).

## P-pictures

### The macroblock

1. **The skip bit,** when the picture's skip flag is set: 1 is a skipped macroblock, a copy of the
   same place in the picture before, with no vector.
2. **The macroblock code,** 128 symbols (▸ Tables). Its value's bit 6 set says inter, clear says
   intra, and its low 6 bits are the block pattern, top bit block 0 as in a key picture. Nothing is
   predicted.
3. **An inter macroblock** then has its vector (▸ Vectors) and its six blocks, each with
   coefficients only if its pattern bit is set, in the chroma and inter table and the zigzag.
4. **An intra macroblock** has the AC prediction flag and its six blocks, as in a key picture, with
   the picture's table for luma and chroma alike.

A macroblock that is not intra, skipped or inter, makes its blocks absent for DC and AC prediction
(▸ DC, ▸ AC prediction).

### Vectors

- **One vector a macroblock,** in half samples, kept for the prediction of the next. An intra or a
  skipped macroblock keeps (0, 0).
- **The prediction:** in a band's first row, (0, 0) at the left edge and the left macroblock's vector
  elsewhere. In any other row, each component is the median of the left, the above and the above-right
  macroblocks' components, a macroblock outside the picture counting as (0, 0).
- **The code:** one of two tables of 1 100 symbols (▸ Tables), by the picture's vector table. Each
  symbol is a pair of values from 0 to 63, x then y, but one: the escape, whose x and y follow in 6
  bits each. The escape is the first symbol of table 0 and the 740th of table 1, and the table stores
  it as the pair (0, 0), which no other symbol holds.
- **The vector:** each component is the prediction, plus the value, less 32. A result of −64 or less
  has 64 added, and one of 64 or more has 64 taken away. FFmpeg notes that this is not quite a modulo.

### Prediction

- **Luma:** the 16 × 16 block at the macroblock's place moved by the vector, in half samples. An odd
  component reads between two samples, and both odd between four.
- **Chroma:** each component of the chroma vector is the luma one halved, rounded down to a whole
  chroma sample, plus a half sample whenever the luma component is not a multiple of 4 (H.263's
  rule). The two 8 × 8 blocks are read with it the same way.
- **Edges:** a read outside the picture's macroblock area takes the nearest sample inside it.
- **Rounding:** between two samples the value is their sum plus one, halved, and between four their
  sum plus two, quartered, each rounded down. Without rounding, the pair adds nothing and the four add
  one. With the flip-flop off, every P-picture rounds. With it on, the P-pictures after a key picture
  take turns, the first rounding, the second not, and so on.

## In a file

VideoToolbox opens no session for it (−12906, probed 2026-12-10), so the core decodes it wherever the
container is one the core reads (PLAN.md §M45 ▸ Slice 2):

- **AVI** names it by the stream's compression code. FFmpeg reads `MP43`, `DIV3`, `DIV4`, `DIV5`,
  `DIV6`, `MPG3`, `DVX3`, `AP41`, `COL0`, `COL1` and `3IVD` as version 3, in any case (probed
  2026-12-11 with `ffprobe` on a file retagged with each), and Dirnex takes the same. `MP42` and `DIV2`
  are version 2, `MP41` and `MPG4` version 1, and `DIVX` and `DIV1` MPEG-4 Part 2.
- **A key picture** is one whose first two bits, the picture type, are 0. Dirnex goes by this for an
  AVI with no index, whose chunks it walks.
- **ASF** gives a picture stream a `BITMAPINFOHEADER` (docs/WINDOWS-MEDIA.md ▸ Stream properties), so
  its compression code is read by the AVI rules.
- **After a seek** the demuxer starts at the key picture before, and the decoder gives nothing for a
  P-picture until a key picture has come.

## WMV1

Everything above holds for WMV1 except what this section lists (PLAN.md §M45 ▸ Slice 3). The decoder
takes the version when it is made, since nothing in a picture says which it is.

### Its header

- **A key picture** has, straight after the slice code, the three values version 3 keeps for its
  end: the frame rate (5 bits, not used), **the bit rate** in KiB a second (11 bits) and **the
  flip-flop** (1 bit). Nothing is read after its last macroblock.
- **Then, when that bit rate is above 50,** one bit says whether **each macroblock names its own
  table** (▸ Its coefficients). When it does, the header holds no tables; otherwise the chroma and the
  luma table follow as in version 3. Then the DC table.
- **A P-picture** has the skip flag, then that same bit when the latest key picture's bit rate is above
  50, then its table unless each macroblock names its own, then the DC table and the vector table.
- **Inter-intra prediction** (▸ Its DC) is on in a P-picture whose width times height is under
  76 800 (320 × 240) when the latest key picture's bit rate is 128 or less. It is never on in a key
  picture.

### Its coefficients

- **A macroblock's own table:** when the picture says so, a macroblock whose block pattern is not all
  zeros names one table, 0, 1 or 2 coded as in the header, for its luma and chroma blocks alike. An
  intra macroblock names it after its AC prediction flag and any inter-intra direction, an inter one
  before its vector.
- **The `01` escape** adds the one more in intra blocks too.
- **The `00` escape:** a last bit; then, at the picture's first `00` escape only, two lengths; then
  the run in the run length's bits, a sign bit (1 negative) and the level's magnitude in the level
  length's bits. The lengths hold for the rest of the picture.
  - **The level length:** with a quantiser under 8, 3 bits, which are the length from 1 to 7, and
    where they are 0 one more bit follows: 8 when it is 0, 9 when 1. With a quantiser of 8 or more,
    2 plus the zero bits before a one bit, read up to six: six zeros make 8, with no one bit after
    them.
  - **The run length:** 2 bits, plus 3.
- **The scans** are WMV1's own four (▸ Tables): one for intra blocks without AC prediction, one for
  intra blocks predicted from the left, one for those predicted from above, and one for inter blocks.

### Its DC

- **The steps:** luma takes WMV1's own table, chroma version 3's.
- **A band cuts nothing:** its first row predicts DC and AC from the blocks above, as any other row
  does. Vector prediction still takes a band's first row as the picture's first.
- **A tie goes left:** the prediction is from above only when the distance from A to B is less than
  the distance from B to C.
- **Inter-intra prediction**, in the intra macroblocks of a P-picture that has it on:
  - After the AC prediction flag comes a direction, `0`, `10`, `110` or `111` for 0 to 3.
  - Block 1 is predicted from the left, block 0, and block 2 from above, block 0, whatever the
    distances. Block 3 chooses as any block does, from blocks 2, 0 and 1.
  - Block 0 and the two chroma blocks are predicted from the picture being decoded. A is the mean of
    the 8 × 8 samples to the left of the block and C the mean of those above it, each the 64 samples'
    sum plus four times the step, divided by eight times the step and rounded down. At the picture's
    left edge A, and at its top C, is 1024 divided by the step, adding half the step first.
  - The direction says where each of those three takes its prediction: 0 from the left for all
    three, 1 from above for block 0 and from the left for chroma, 2 from the left for block 0 and from
    above for chroma, 3 from above for all three.
  - A DC level below 0 is decoded as 0, though the block keeps its level times the step for the
    blocks after it, and the limit of 256 times the step refuses nothing.
  - The samples a prediction reads are decoded with Dirnex's inverse DCT, not FFmpeg's (▸ Inverse
    quantisation and the transform), so a mean lying close to a step's edge can fall on the other side
    of it, and the block's DC then parts by a whole step. Nothing in the stream settles which side is
    right: the encoder's own transform is neither (▸ Tests).

### In a file

VideoToolbox opens no session for WMV1 either (−12906, probed 2026-12-11). AVI and ASF name it
`WMV1`, the one code FFmpeg reads as it. A key picture's first two bits are 0, as in version 3.

## Damage

FFmpeg conceals a damaged picture with its error resilience, from the neighbours and the picture
before. Dirnex counts the picture as damaged and copies the macroblocks from the first one it could
not decode to the end from the picture before, or leaves them grey in a first key picture. The player
does not show a count; it is there for tests.

## Tests

The fixtures, and FFmpeg's decodes of them, come from `scripts/generate_msmpeg4_fixtures.py`:

- **Files from FFmpeg's encoder.** They reach the three escapes, the DC escape and tables 0 to 2, in
  key pictures and P-pictures. It writes one slice in each key picture (it refuses more), always DC
  table 1, and never sets AC prediction. In P-pictures it always sets the skip flag and vector table
  1, and turns the flip-flop on.
- **Streams minted by the script**, whose own small encoder is written from this file, for what
  FFmpeg's encoder does not write: AC prediction from the left and from above, one to five slices,
  DC table 0, every pair of tables, quantisers from 1 to 31, and each way a key picture ends (the
  flip-flop on and off, no extension, and one too long to read). The script stops unless FFmpeg reads
  each picture with no complaint but those two endings' and its picture is within two levels of the
  encoder's own, or, in the P-pictures after a key picture, two more for each.
- **P-pictures minted by the script**, for what neither FFmpeg's encoder nor the sample writes: vector
  table 0, the skip flag off, DC table 0, vectors that wrap, bands below the first (from a key
  picture of several slices), and the flip-flop off, so that P-pictures round in a row. They also
  take escaped vectors, vectors reaching past the edge, every half-sample case, and intra
  macroblocks with AC prediction beside inter and skipped ones.
- **The ASF sample on this Mac**, read through the core's ASF reader, in tests that run only where
  the sample is. Its key pictures take one slice, DC table 1 and no AC prediction too. Its
  P-pictures take the skip flag, vector table 1 and DC table 1, round in turns, and hold intra
  macroblocks and escaped vectors, but no vector wraps.

For WMV1:

- **Files from FFmpeg's WMV1 encoder.** Its key pictures' bit rate is the one it is given, in bits a
  second over 1024 and rounded down, so that rate decides which header bits and which prediction a
  stream has. It
  never has a macroblock name its own table, always writes direction 0, and gives the `00` escape's
  lengths as 8 and 6, in both of their codings. The one at a picture a second
  (`wmv1-ffmpeg-p-112x80-q6`) is the one whose P-pictures hold intra macroblocks with inter-intra
  prediction on.
- **Streams minted by the script** for the rest: rates on both sides of 50 and 128, each macroblock
  naming its own table, the four directions, and the `00` escape's other lengths, all but a level
  length of 7 under a quantiser below 8, which its random choice missed. The minted encoder
  keeps each mean's 64-sample sum at least 12 from a step's edge, so that FFmpeg and Dirnex take the
  level the encoder meant; one of `wmv1-minted-motion`'s 54 still falls on the other side in
  FFmpeg's samples, because P-pictures carry the transforms' difference forward.
- **Inter-intra means against FFmpeg's**, measured 2026-12-11 by computing each mean again from
  FFmpeg's decoded samples: in `wmv1-ffmpeg-p-112x80-q6`, 9 of 177 fall on the other side of a step's
  edge from Dirnex's. Decoding with FFmpeg's means in their place took the worst picture from
  54.6 dB, 3 apart, to 56.1 dB, 2 apart. Over groups of 60 pictures at 112 × 80 and 176 × 144, Dirnex
  parts from FFmpeg's default transform by 51.1 to 53.9 dB in the worst picture, at most 4 or 5 apart,
  and FFmpeg's integer transform from its default one by 50.7 to 55.6 dB, also 4 or 5 apart.

FFmpeg's own inverse DCTs part on this footage by up to a few levels (PLAN.md §M45 ▸ Probed), so the
decoder is held to FFmpeg in decibels, as MPEG-4's is (PLAN.md §M43): at least 50 dB in the worst
plane, and no sample more than 3 apart. P-pictures carry that difference forward to the next key
picture: in the sample's groups of 12, the largest difference grows from 1 in the key picture to 4
by the last P-picture, and FFmpeg's integer transform grows the same way against its default one.
So the sample's every-picture test keeps the bar's 50 dB for every picture, and holds the largest
difference to at most one more than that transform's.

## Tables

`scripts/generate_msmpeg4_tables.py` takes them as numbers from FFmpeg 9.1's `msmpeg4data.c`,
recording its SHA-256:

- **The DC steps:** `ff_old_ff_y_dc_scale_table` for luma and `ff_wmv1_c_dc_scale_table` for chroma,
  32 entries each, indexed by the quantiser.
- **The P-picture macroblock code:** `ff_table_mb_non_intra`, a code and a length for each of the 128
  symbols.
- **The two vector codes:** `ff_msmp4_mv_table0` and `1`, each 1 100 symbols with their lengths and no
  codes. The codes come from the lengths in the table's order: the first symbol takes the code of all
  zeros at its length, and each next one the code after the one before, at its own length (as WMA's
  high-gain code, [WINDOWS-MEDIA.md](WINDOWS-MEDIA.md) ▸ Tables).

- **WMV1's luma DC steps:** `ff_wmv1_y_dc_scale_table`, 32 entries indexed by the quantiser.
- **WMV1's inter-intra direction code:** `ff_table_inter_intra`, a code and a length for each of the 4
  directions.

The block pattern, DC and coefficient codes are VC-1's, already in `VC1Tables`. Version 3's zigzag
and two alternate scans are MPEG-4's, already in `MPEG4Tables`. WMV1's four scans are VC-1's
(`ff_wmv1_scantable` in `msmpeg4_vc1_data.c`), already in `VC1Tables` and `VC1InterTables`: entry 0
is the inter scan, 1 the intra scan without AC prediction, 2 the one predicted from above and 3 the
one predicted from the left.
