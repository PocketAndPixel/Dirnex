# PGS subtitles

What `DirnexCore` does with PGS (PLAN.md §M45 ▸ Slice 8), the subtitles of Blu-ray discs, which a
Matroska file carries as `S_HDMV/PGS`. They are pictures, not text. Blu-ray's specification is not
public. FFmpeg's decoder is the reference, and its license is the LGPL, so the core must not become a
work based on its code (PLAN.md §M43 ▸ Decided 2026-12-08):

- FFmpeg's process is written down here first, in our own words, as behavior, with no code.
- The Swift is written from this file, not translated from FFmpeg's C.
- No table comes over. The color conversion is worked out from BT.709's and BT.601's own constants.

Read 2026-12-13 in FFmpeg 9.1 (tag `n9.1`): `libavcodec/pgssubdec.c` and, for the color conversion,
`libavutil/colorspace.h`. What real files hold was read the same day from the 499 PGS tracks on this Mac
and its shares: every block of the 240 local ones (278 270 display sets), and a stretch of each of the
rest. Where Dirnex does something other than FFmpeg, the entry says so.

Numbers are big-endian throughout.

## Segments

The stream is a run of segments: a type (1 byte), a length (2 bytes), and that many bytes. A `.sup` file
puts a `PG` mark and two times before each, which Matroska leaves out.

| Type | Name here | What it carries |
|---|---|---|
| `0x16` | composition | the frame's size, and which objects show where |
| `0x17` | windows | the areas the objects lie in, which nothing here needs |
| `0x14` | palette | up to 256 colors |
| `0x15` | object | a picture, or part of one |
| `0x80` | end | nothing: the set is whole |

A **display set** is a composition, what it needs, and the end. It says the whole of what shows from its
time on. A set whose composition names no object clears the screen.

A segment whose length runs past the block ends the reading of that block. A type not listed is passed
over.

## The composition

1. The frame's width and height, 2 bytes each. Positions are in this frame, which is the disc's: 1920 ×
   1080 in every set read, also for a film cropped to fewer rows.
2. The frame rate, 1 byte, not used.
3. The composition's number, 2 bytes, which counts up from set to set. Dirnex tells two sets of one time
   apart by it.
4. The state, the top 2 bits of 1 byte. Zero is a normal set, which may use palettes and objects sent
   since the epoch began. Anything else starts afresh: all palettes and objects sent before are dropped.
5. A palette-update flag, 1 byte, not used.
6. The palette's number, 1 byte.
7. The count of objects, 1 byte. The format allows two, and one past that is not read.
8. For each object: its number (2), its window (1), flags (1), then x and y (2 each). With flag `0x80` a
   crop follows: x, y, width and height (2 each). Flag `0x40` marks a forced line.

**The crop** is a part of the object to show, put at x and y. FFmpeg reads it and shows the whole object.
Dirnex shows the part. No set read has one.

An object placed outside the frame is put at (0, 0) by FFmpeg. Dirnex leaves it out.

## The palette

Its number (1), its version (1), then entries of five bytes: the index, Y, Cr, Cb and opacity. An entry
replaces that index and leaves the others of the same palette as they were. An index never sent is
fully clear. FFmpeg holds eight palettes an epoch, and so does Dirnex.

FFmpeg draws an index its palette leaves out with whatever an earlier epoch left in that place of its
memory, so its picture depends on what was decoded before. Dirnex leaves it clear. Of the 143 678 local
pictures, 515 use such an index.

Y runs 16 to 235 and the chroma 16 to 240, centered on 128. A frame of up to 576 rows uses BT.601's matrix,
and a taller one BT.709's. Opacity runs from 0, clear, to 255.

The local palettes bear BT.709 out. Read that way, the ramps of yellow in them, from dark to full, have no
blue at all. Read as BT.601's, each keeps about 8 of 255 at every brightness.

## The object

Its number (2), its version (1) and a place (1): flag `0x80` for an object's first part, `0x40` for its
last. The first part then gives the length of the whole object's data (3), counting the width and height
that follow (2 each), and then data. A later part is data alone, joined to what came before it. Parts
past the length stated are refused. FFmpeg holds 64 objects an epoch, and so does Dirnex.

An object of no width or height, or larger than the frame, is refused.

**The data** is runs of palette indexes, in rows from the top:

| Bytes | Meaning |
|---|---|
| `CC`, not zero | one pixel of color CC |
| `00 00` | the end of the row |
| `00 0L` (below `0x40`) | L pixels of color 0 |
| `00 4L LL` | a 14-bit count of pixels of color 0 |
| `00 8L CC` | L pixels of color CC (6-bit count) |
| `00 CL LL CC` | a 14-bit count of pixels of color CC |

FFmpeg fills the picture as one run of pixels, whatever the row ends say, and refuses one that comes up
short. Dirnex ends each row where the data says: a short row keeps clear pixels to its end, a long one is
cut, and a picture that comes up short keeps what it has. All three agree on sound data.

## Time

A line has no length of its own: it shows until the next set.

- **The composition's block gives a set its time.** The other segments' times are when a disc player
  should decode them, up to a few tenths of a second earlier. The end of a set that clears the screen
  carries the time of the line it clears.
- **The last set in the file's order whose time has come is the one showing.** Sets that overlap are stored
  with times that step back, 4 742 times in the local files, all but two by 84 ms or less. The other
  two are in damaged rips. One follows a clear stamped 20 minutes late, which this rule steps over. The
  other begins a clear and a line stamped 22 minutes early, and that line shows as soon as it is read, in
  place of the one before it.
- A line shows for 2 s at the median. The longest seen lasted 26 s.
- **An end with no composition before it** is the rest of a lost set. FFmpeg counts an empty set there.
  Dirnex passes it over, with any palette or object of such a set. One was seen.

## In Matroska

- Every track read is compressed with zlib, by mkvmerge's empty `ContentCompression`.
- **One block can hold a set or a single segment.** Of the 499 tracks, 417 have each segment in a block of its
  own, 414 from mkvmerge 6.8 and 3 from version 47. A set then spans five blocks or more, and 725 sets of the
  local files cross from one cluster to the next.
- **The blocks give no length.** Those of one segment say `BlockDuration` 0, the others have none, and no
  index gives one. So a duration in a PGS track is not read.
- **The index cannot be followed to a set.** It names a place for every block, but mkvmerge 6.8 gives
  every block of one time the place of the last of them, so a set's first block is often out of reach.
  The cluster it names is right.
- **So a seek looks back by clusters.** A line on screen at a seek's target can have begun before the
  cluster the picture is read from. When what has been read does not say what shows there, Dirnex reads
  the nearest earlier cluster the index names for the track, whole, then the one before, four at most. Over
  12 713 seeks in the local files it showed the same as reading each file from its start, and never needed
  more than two.
- None sets `FlagForced`. Each of the 50 local tracks named "Forced" marks every line with the
  composition's own flag. Of the 190 others, 64 mark some.
