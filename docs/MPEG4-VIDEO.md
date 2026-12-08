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

Interlaced B-pictures, with field vectors and a field direct mode; quarter-pel; global motion
compensation. PLAN.md §M43 says which are to come.
