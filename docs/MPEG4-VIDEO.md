# MPEG-4 Part 2 video beyond Android's decoder

What `DirnexCore`'s MPEG-4 Part 2 decoder (the `MPEG4Video` target) does past what it ported from
Android's decoder, which decodes I- and P-pictures alone (PLAN.md §M43). FFmpeg's decoder is the
reference for the rest. Its licence is the LGPL, so the core must not become a work based on its code
(PLAN.md §M43 ▸ Decided 2026-12-08):

- FFmpeg's process is written down here first, in our own words, as behaviour, with no code.
- The Swift is written from this file, not translated from FFmpeg's C.
- A table taken from FFmpeg comes over as numbers alone, through a script that records its source's
  SHA-256, and NOTICE credits it.

Nothing here comes from ISO's or ITU's text. Where Dirnex does something other than FFmpeg, the entry
says so.

## B-pictures

Read 2026-12-08 in FFmpeg 9.1 (tag `n9.1`): `libavcodec/mpeg4videodec.c`, `mpeg4video.c`, `h263dec.c`,
`ituh263dec.c`, `mpegvideo_dec.c`, `mpegvideo_motion.c` and `mpeg4data.h`.

### The two references

- The decoder keeps the two latest I- or P-pictures. The older is the **past** reference, which a
  B-picture predicts *forward* from. The newer is the **future** reference, which it predicts
  *backward* from.
- A new I- or P-picture turns the future reference into the past one and becomes the future one. A
  B-picture is never a reference, so decoding one changes neither.
- A B-picture is decoded only when both references exist. FFmpeg drops the others:
  - the B-pictures straight after the stream's first key picture;
  - those after a seek to a key picture.

  They belong to the group before and need its last P-picture.
- The pair can straddle a key picture. In an open group, the B-pictures shown just before an I-picture
  come after it in the file. They predict forward from the last P-picture of the group before and
  backward from that I-picture.
- **What a B-picture needs of the future reference, per macroblock:**
  - whether it was skipped (`not_coded`);
  - whether it had four vectors;
  - its one or four vectors.

  An intra macroblock's vectors count as zero, and so does every macroblock of an I-picture. A
  macroblock FFmpeg conceals after damage counts as coded, not skipped.

### Time

Direct mode scales the future reference's vectors by how far apart the three pictures are in time.
FFmpeg works the distances out from the plane headers alone:

- **Each plane header holds two time fields.**
  - `modulo_time_base`: a run of 1 bits ended by a 0, each a whole second.
  - `vop_time_increment`: ticks into that second, at the layer's `vop_time_increment_resolution`.
- **The decoder keeps a time base in whole seconds.** A group-of-planes header (start code `B3`) sets
  it from its time code, as hours × 3600 + minutes × 60 + seconds.
- **An I- or P-plane:**
  - The time base before the plane is kept as the *previous* base.
  - The plane's seconds are added to the base.
  - The plane's time is base × resolution + increment.
  - The distance from the last I- or P-plane's time to this one is **TRD** (FFmpeg's `pp_time`).
  - This plane's time becomes the last I- or P-plane's time.

  A plane with nothing coded moves all of this too: the fields come before `vop_coded`.
- **A B-plane's seconds count from the previous base,** the one in force before the latest I- or
  P-plane. Its time is (previous base + seconds) × resolution + increment.
  - **TRB**, the distance from the past reference (FFmpeg's `pb_time`), is TRD less the distance from
    this plane to the last I- or P-plane's time.
  - FFmpeg drops a B-plane unless 0 < TRB < TRD, which also rules out TRD ≤ 0. Its comment puts this
    down to pictures out of order, perhaps after a seek.

### The plane header

- It reads as a P-plane's up to `vop_coded`.
- It has no `vop_rounding_type`. A B-plane always predicts with rounding type 0.
- After `intra_dc_vlc_thr` and `vop_quant` come `vop_fcode_forward` and then `vop_fcode_backward`,
  three bits each. Neither may be zero.
- When `vop_coded` is 0, FFmpeg shows nothing for the plane. Dirnex shows its past reference again
  (▸ What is shown, below).

### The macroblock

A B-plane has no intra macroblocks and no macroblock stuffing. For each macroblock, in raster order:

1. **A macroblock the future reference skipped is skipped here too,** and takes no bits. It is the
   past reference's macroblock copied: a forward prediction with a zero vector and no coefficients.
2. **`modb`, one or two bits:**

   | `modb` | What follows |
   |---|---|
   | `1` | Nothing: direct mode, with a zero delta and no coefficients. |
   | `01` | The type, and no coded-block pattern: no coefficients. |
   | `00` | The type, then a coded-block pattern. |

3. **The type, a code of one to four bits:**

   | Code | Prediction |
   |---|---|
   | `1` | direct |
   | `01` | interpolated, from both references |
   | `001` | backward, from the future reference |
   | `0001` | forward, from the past reference |
   | `0000` | none: an error |

4. **The coded-block pattern,** six bits, one per block in the order Y0, Y1, Y2, Y3, Cb, Cr, first bit
   first. It is a plain six-bit field.
5. **`dbquant`,** only when the type is not direct and the pattern is not zero:
   - `0` keeps the quantiser;
   - `10` lowers it by 2;
   - `11` raises it by 2.

   The result is clipped to 1–31, and later macroblocks carry on from it.
6. **The vectors:**
   - First a forward vector, for a forward or interpolated type. Then a backward vector, for a backward
     or interpolated type.
   - Each is x then y, in half-pels, coded as a P-plane's vector difference is: a motion code, then
     the residual. The forward one uses `vop_fcode_forward`, the backward one `vop_fcode_backward`.
     The vector wraps into the range its code allows, as a P-plane's does.
   - The prediction is no median. It is the last vector decoded in the same direction.
   - Both predictions go back to zero at the start of each macroblock row and of each video packet.
   - Direct and skipped macroblocks leave them alone.
7. **Direct mode's delta,** x then y, coded as a vector difference with an `f_code` of 1 and predicted
   from zero, so −32 to 31 half-pels. When `modb` was `1` the delta is zero and nothing is read.
8. **The coefficients,** for each block whose bit is set: a P-plane's inter block, dequantised with
   the macroblock's quantiser. That is H.263's step, or MPEG's with the layer's inter matrix.

### Direct mode

Direct mode codes no vectors of its own. It scales the vector of the future reference's macroblock in
the same place, called C below. D is the delta read above.

- **Where C comes from.** When that macroblock had four vectors, each of the four 8×8 luma blocks takes
  the vector of the block in the same place. Otherwise one vector does for the whole macroblock. C is
  zero for an intra macroblock, and for every macroblock when the future reference is an I-picture.
- **For x and y apart:**
  - forward = C × TRB / TRD + D;
  - backward = C × (TRB − TRD) / TRD when D is zero in that component, and forward − C when it is
    not.

  Each division is in integers and truncates toward zero.
- **Four vectors** predict each luma block with its own pair. The chroma takes one vector per
  direction, made from the sum of the four as a P-plane's four-vector macroblock makes it.
- **One vector** predicts the macroblock as 16×16, with the chroma vector a P-plane's one-vector
  macroblock uses.

### Prediction

- **Each direction predicts as a P-plane does,** with half-pel positions and the edge samples
  repeated past the picture. The rounding type is always 0:
  - a half step between two samples is (a + b + 1) / 2;
  - between four it is (a + b + c + d + 2) / 4;
  - both round down.
- **Interpolated and direct macroblocks** average the two predictions sample by sample, as
  (forward + backward + 1) / 2, rounded down.
- **The residual** is added and the sum clipped to 0–255, as in a P-plane.

### Video packets

- **The resync marker** of a B-plane is max(`vop_fcode_forward`, `vop_fcode_backward`, 2) + 15 zeros
  and then a one. An I-plane's is 16 zeros and a one, and a P-plane's `vop_fcode_forward` + 15 zeros
  and a one.
- **The packet header** is the same in every plane. With the header extension code set, a B-plane's
  also repeats both codes.
- **A packet can end before macroblocks that take no bits.** Once the next bits are a resync marker or
  the plane's end, FFmpeg goes on through macroblocks the future reference skipped. It stops at the
  next packet's first macroblock, or at the first macroblock that was not skipped. Whatever lies
  between then counts as lost.

### Damage

FFmpeg's error concealment is not described here. Dirnex fills a lost macroblock of a B-plane the way
a skipped one is filled, from the past reference. It leaves alone what it keeps of the future
reference.

### What is shown

- **FFmpeg gives its pictures back in showing order.** It holds each I- or P-picture back until the
  next I- or P-picture is decoded, and gives each B-picture back as soon as it is decoded.
- **Dirnex's decoder gives each picture back as it decodes it,** in the file's order. The player
  shows them by time (`DecodedPictureOrder`).
- **A plane with nothing coded:** FFmpeg gives nothing back. Dirnex gives back the picture shown at
  that moment anyway:
  - for an I- or P-plane, the future reference (PLAN.md §M43 ▸ Slice 2);
  - for a B-plane, the past reference, which is what a B-picture with nothing coded would copy.

### Not here

Global motion compensation (sprites). Quarter-pel and interlacing have sections of their own, below.

## Quarter-pel

Read 2026-12-09 in FFmpeg 9.1 (tag `n9.1`): `libavcodec/mpeg4videodec.c`, `mpeg4video.c`,
`mpegvideo_motion.c`, `mpegvideo_dec.c` and `qpeldsp.c`. No table comes from FFmpeg for it.

### The layer

- **`quarter_sample`** is one bit, in a layer whose `video_object_layer_verid` is not 1. It comes
  after the quantisation fields and before complexity estimation. A version 1 layer has no such bit
  and no quarter-pel.
- **When it is set, every vector of every plane counts quarter samples of luma.** That covers:
  - the vectors a macroblock codes, and the predictions they are coded against;
  - the vectors a macroblock leaves for its neighbours and for direct mode;
  - direct mode's delta.

  Each is decoded, predicted, wrapped into its `f_code`'s range and kept exactly as a half-pel one
  is. Only what the number means changes.

### A block's prediction

A vector splits into a whole-sample step, each component divided by 4 rounding down, and a phase,
each component's remainder, 0 to 3.

- **The window.** A block reads a window one sample wider and taller than itself, at its own place
  moved by the whole-sample step: 9 × 9 for an 8 × 8 block, 17 × 17 for a 16 × 16 one. A window
  reaching past the picture reads each sample at the nearest place inside it, as half-pel prediction
  does.
- **The half-sample filter** makes n values from a line of n + 1 window samples, s0 to sn. The value
  between sk and sk+1 is a weighted sum:
  - sk + sk+1, weight 20;
  - sk−1 + sk+2, weight −6;
  - sk−2 + sk+3, weight 3;
  - sk−3 + sk+4, weight −1.

  A sample before s0 or after sn is the one mirrored about the window's edge: s−1 is s0, s−2 is s1,
  s−3 is s2, and sn+1 is sn, sn+2 is sn−1, sn+3 is sn−2. The sum is then divided by 32 as
  (sum + 16 − r) / 32, rounding down, and clipped to 0–255. r is the plane's rounding type,
  `vop_rounding_type`, which is 0 in a B-plane.
- **The mirror sits at the window's edge, so a 16 × 16 block is not its four 8 × 8 quarters.** Near
  the middle, the large block reads samples the small ones would have mirrored instead.
- **Two values a and b are averaged** as (a + b + 1 − r) / 2, rounding down.

In what follows, F is the window and n the block's size. H filters each row of whatever it is given,
which leaves n columns; V filters each column, which leaves n rows. "One column on" means starting
at the window's second column, and "one row down" at its second row; otherwise a stage starts at
the first. The prediction for each phase (x, y):

| Phase | Prediction |
|---|---|
| 0, 0 | F |
| 1, 0 | the average of F and H(F) |
| 2, 0 | H(F) |
| 3, 0 | the average of F one column on and H(F) |
| 0, 1 | the average of F and V(F) |
| 0, 2 | V(F) |
| 0, 3 | the average of F one row down and V(F) |
| 2, 1 | the average of H(F) and V(H(F)) |
| 2, 2 | V(H(F)) |
| 2, 3 | the average of H(F) one row down and V(H(F)) |

H(F) here covers all n + 1 rows of the window. The other six phases first make G: H(F), averaged
with F when x is 1, or with F one column on when x is 3, over all n + 1 rows. Then:

| y | Prediction |
|---|---|
| 1 | the average of G and V(G) |
| 2 | V(G) |
| 3 | the average of G one row down and V(G) |

Every stage is clipped and rounded to whole samples before the next one reads it.

### The macroblock

- **With one vector**, the luma is one 16 × 16 block.
  - Its chroma vector starts from the luma one divided by 2, truncating toward zero, which is a
    half-pel vector.
  - The chroma vector is that halved again, as a one-vector half-pel macroblock's is: any fraction
    becomes a half step.
  - Each chroma block is then an 8 × 8 half-pel prediction, as before.
- **With four vectors**, each 8 × 8 luma block has its own vector and its own 9 × 9 window. For the
  chroma vector, each of the four is divided by 2, truncating toward zero, and the four are summed.
  The sum then makes the chroma vector by the half-pel four-vector rule.
- **A skipped macroblock** is still a copy.
- **In a B-plane**, each direction predicts as above. An interpolated or direct macroblock averages
  the two directions as before, as (forward + backward + 1) / 2.
- **Direct mode always predicts four 8 × 8 blocks**, even when the future reference's macroblock had
  one vector. Each block then takes the same pair, and the chroma follows the four-vector rule.

### Not here

FFmpeg works around some encoders' quarter-pel. It tells them apart by the version in the stream's
user data (start code `B2`), and sometimes by the AVI's four-character code. Dirnex reads no user
data. It decodes every stream as FFmpeg decodes one from a current Xvid or libavcodec, which takes no
workaround:

- DivX 5 before build 1814, and Xvid build 1 and before, form the chroma vector another way
  (`FF_BUG_QPEL_CHROMA`, `FF_BUG_QPEL_CHROMA2`).
- DivX, and libavcodec before build 4655, predict direct mode as one 16 × 16 block when the future
  reference's macroblock had one vector (`FF_BUG_DIRECT_BLOCKSIZE`).
- libavcodec before build 4653 averages four values for the diagonal phases (`FF_BUG_STD_QPEL`).

## Interlacing

Read 2026-12-09 in FFmpeg 9.1 (tag `n9.1`): `libavcodec/mpeg4videodec.c`, `mpeg4video.c`, `h263.c`,
`h263dec.c`, `mpegvideo_motion.c`, `mpegvideo_dec.c` and `libavutil/common.h`. No table comes from
FFmpeg for it.

### Fields

- **A picture's even rows are its top field, and its odd rows its bottom field.** Row r of field p
  (0 top, 1 bottom) is the picture's row 2r + p.
- **The layer's `interlaced` bit**, the one after the picture's size, says the pictures may be coded
  as two fields. Its planes and macroblocks then carry the fields below.

### The plane header

- **Two bits follow `intra_dc_vlc_thr`** in every coded plane of an interlaced layer:
  `top_field_first`, then `alternate_vertical_scan_flag`. A video packet's header repeats neither.
- **`top_field_first`** says which field was caught first. The player shows them in that order, and
  field direct mode (below) reads it.
- **FFmpeg marks every picture of an interlaced layer interlaced,** I, P and B alike, in the order its
  plane states. A plane with nothing coded states none. Measured 2026-12-09 with `ffprobe
  -show_frames` on Lavc's interlaced fixtures, and on its progressive ones, none of whose pictures it
  marks. The player does the same, and keeps the last order for a plane that states none.
- **`alternate_vertical_scan_flag`**, when set, makes every block of the plane read its coefficients
  in the alternate vertical scan. That holds for intra and inter blocks, with AC prediction or
  without. Otherwise only AC prediction from the left uses that scan.

### The macroblock in an I- or P-plane

1. **`dct_type`** is one bit, straight after DQUANT, or after CBPY when there is no DQUANT. Every
   intra macroblock has it. An inter macroblock has it only when its coded-block pattern is not
   zero.
2. **When `dct_type` is 1, the four luma blocks are field blocks.** Y0 and Y1 are the top field's
   rows, left and right; Y2 and Y3 the bottom field's. Row k of Y0 or Y1 is the macroblock's row 2k,
   and of Y2 or Y3 its row 2k + 1. The chroma blocks are as before. Nothing else about the blocks
   changes: DC and AC prediction, quantisation and the transform are those of frame blocks.
3. **`field_prediction`** is one bit after `dct_type`, in an inter macroblock with one vector. A
   macroblock with four vectors has none. When it is 1, three things follow:
   - the top field's reference field, one bit (0 top, 1 bottom);
   - the bottom field's reference field, one bit;
   - two vectors, the top field's and then the bottom field's, each x then y.
4. **Both field vectors are coded against one prediction**, the median a one-vector macroblock
   would take. Its x is used as is. Its y is halved, truncating toward zero, because a field vector's
   y counts the field's own rows, two of the picture's.

The rest of the macroblock is as before.

### What a field-predicted macroblock leaves

- **For its neighbours' vector predictions,** one vector at all four of its places:
  - x is the two fields' x summed and halved, rounding down, with the sum's lowest bit then set
    again, so an odd sum stays odd;
  - y is the two fields' y summed, which is their average in the picture's rows.
- **For a later B-plane's direct mode,** that it was field-predicted, both field vectors and both
  reference fields.

### Field prediction

- **Each field of the macroblock is a 16 × 8 block of that field,** predicted from the chosen field
  of the reference with its own vector. The two fields are read as if each were a picture of half
  the height.
- **At half-pel,** the block is predicted as two 8 × 8 half-pel blocks side by side.
- **The chroma** of each field is its 8 × 4 rows in each chroma plane. It is predicted from the
  chroma field of the same parity as the luma reference field. Its vector is made from the field's
  vector as a one-vector macroblock makes it, both components counting field rows.
- **Past the picture's edge,** a column is clamped as before. A row is clamped among the picture's
  rows, not the field's, so a field row above or below the picture reads the picture's first or last
  row, whichever field that belongs to. FFmpeg's comment calls this not exactly right. libavcodec's
  encoder predicts the same way, so its streams decode without drift.
- **The rounding type** is the plane's, as for a frame.
- **`dct_type` and `field_prediction` are independent.** A field block's residual goes into the
  field rows of the prediction, whichever way the macroblock was predicted.

### The macroblock in a B-plane

1. **After `dbquant`**, an interlaced layer's macroblock carries:
   - `dct_type`, when the coded-block pattern is not zero;
   - `field_prediction`, when the type is not direct.
2. **When `field_prediction` is 1,** the reference fields follow, one bit each:
   - forward top and bottom, for a forward or interpolated type;
   - then backward top and bottom, for a backward or interpolated type.
3. **The vectors** are two a direction, the top field's then the bottom's, forward before backward.
4. **Each direction keeps two predictions,** one a field, where it kept one.
   - A field vector is coded against its field's prediction: x as kept, y halved, truncating toward
     zero. Its field then keeps its x, and its y doubled.
   - A frame vector is coded against the top field's prediction, and both fields keep it.
   - All four go back to zero where the single ones did, at the start of each row and of each video
     packet.
5. **Each direction predicts field by field** as in a P-plane, each field from the reference field
   its bit chose. An interpolated macroblock averages the two directions.

### Field direct mode

When the future reference's macroblock in the same place was field-predicted, direct mode works
field by field instead.

**The field times.** Each B-plane works out two distances in fields, from the three planes' times
(▸ B-pictures ▸ Time):

- **A unit t:** the TRB of the first B-plane since the decoder last read a layer header, or 1 if that
  is 0. Any B-plane that passes the order check counts, even one FFmpeg then drops for want of
  references.
- **Each time divided by t, rounded to the nearest whole number,** a half rounding away from zero.
  In integers that is (time + ⌊t/2⌋) / t, or (time − ⌊t/2⌋) / t for a negative time, truncating.
- **PPf** is twice the future reference's rounded time less the past reference's. The past
  reference's time is the future reference's less TRD.
- **PBf** is twice the B-plane's rounded time less the past reference's.
- **When PPf ≤ PBf or PBf ≤ 1, FFmpeg drops the B-plane** in an interlaced layer. In a progressive
  layer it uses 4 and 2 instead, which nothing there reads.

**For each field i** of the macroblock (0 top, 1 bottom), let f be the field the future reference's
macroblock predicted its field i from, and C its field i vector.

- **Times:**
  - when the B-plane's `top_field_first` is set, TRDi = PPf − f + i and TRBi = PBf − f + i;
  - otherwise, TRDi = PPf + f − i and TRBi = PBf + f − i.
- **The vectors** are direct mode's (▸ B-pictures ▸ Direct mode), made from C with TRBi and TRDi in
  place of TRB and TRD. The delta is added as it is, so its y counts field rows.
- **The forward vector** predicts field i from field f of the past reference. **The backward one**
  predicts it from field i of the future reference.
- **The two directions are averaged,** as in direct mode.

When that macroblock had four vectors, one vector, or none (intra), direct mode is as before.

**FFmpeg's pictures for this come from one thread.** With frame threads, its field direct
macroblocks come out differently from one thread count to the next, while every other macroblock
matches. Measured 2026-12-09 on the two interlaced B-picture fixtures: one, two and four threads and
the default gave four different streams, and this decoder matched the one-thread stream exactly
(docs/NOTES.md ▸ FFmpeg and VLC, as references for a decoder).

### Not here

- **Xvid's `XVIX` four-character code** makes FFmpeg read `dct_type` in every inter macroblock of a
  P-plane, even one with no coded blocks (`FF_BUG_XVID_ILACE`). Dirnex does not see the code.
- **DivX** forms a field's half-pel chroma vector another way (`FF_BUG_HPEL_CHROMA`). Dirnex reads no
  user data (▸ Quarter-pel ▸ Not here).
- **Data partitioning:** FFmpeg reads none of these bits in a partitioned plane. Dirnex refuses data
  partitioning anyway.

## Quarter-pel and interlacing together

- **A field's luma** is predicted as two 8 × 8 quarter-pel blocks side by side. Each has its own
  9 × 9 window from the field's rows, and its own mirroring at that window's edge. FFmpeg's comment
  calls the mirroring not exactly right, and libavcodec's encoder predicts the same way.
- **A field's chroma vector** starts from the field vector's x divided by 2, truncating toward zero,
  and its y divided by 2, rounding down. Each is then halved as a one-vector half-pel macroblock's
  is, and both count field rows.
- **What a field-predicted macroblock leaves,** and field direct mode, are as above, in quarter-pels.
