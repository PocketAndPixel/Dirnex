# Windows Media

What `DirnexCore` does with Windows Media files (PLAN.md §M44): the ASF container and WMA versions 1
and 2. WMV3, the picture, is VC-1's simple and main profiles, written from SMPTE ST 421 in
[VC1-VIDEO.md](VC1-VIDEO.md). FFmpeg's demuxer and decoders are the reference. Their licence is the
LGPL, so the core must not become a work based on their code (PLAN.md §M43 ▸ Decided 2026-12-08):

- FFmpeg's process is written down here first, in our own words, as behaviour, with no code.
- The Swift is written from this file, not translated from FFmpeg's C.
- A table taken from FFmpeg comes over as numbers alone, through a script that records its source's
  SHA-256, and NOTICE credits it.

Microsoft's ASF specification is not used (PLAN.md §M44 ▸ Sources). The GUIDs below are Microsoft's
identifiers, read from the two samples on this Mac and from files FFmpeg's muxer wrote. The four no
file here carries (the JFIF and command types, the DVR-MS header and the language list) were checked
against FFmpeg's `libavformat/asf_tags.c`, where a first guess at the language list's was wrong. Where
Dirnex does something other than FFmpeg, the entry says so.

## ASF

Read 2026-12-09 in FFmpeg 9.1 (tag `n9.1`): `libavformat/asfdec_f.c`, the demuxer FFmpeg registers
as `asf`. Every number is little-endian. A GUID is written here the usual way; on disk its first three
fields are little-endian, so `75B22630-668E-…` starts with the bytes `30 26 B2 75`.

### Objects

- **A file is a run of objects.** Each opens with a 16-byte GUID and a 64-bit size that counts those
  24 bytes too.
- **The header object comes first** (`75B22630-668E-11CF-A6D9-00AA0062CE6C`). After its size come a
  32-bit count of the objects inside it and two reserved bytes.
- **FFmpeg reads objects from there until it meets the data object.** It does not use the header's
  count or its size. An object smaller than 24 bytes fails the file. Each object is left at its stated
  end, however much of it was read, except the extended stream properties (below).
- **The objects it reads:**

  | Object | GUID |
  |---|---|
  | File properties | `8CABDCA1-A947-11CF-8EE4-00C00C205365` |
  | Stream properties | `B7DC0791-A9B7-11CF-8EE6-00C00C205365` |
  | Header extension | `5FBF03B5-A92E-11CF-8EE3-00C00C205365` |
  | Extended stream properties | `14E6A5CB-C672-4332-8399-A96952065B5A` |
  | Extended content description | `D2D0A440-E307-11D2-97F0-00A0C95EA850` |
  | Metadata | `C5F8CBEA-5BAF-4877-8467-AA8C44FA4CCA` |
  | Metadata library | `44231C94-9498-49D1-A141-1D134E457054` |
  | Language list | `7C4346A9-EFE0-4BFC-B229-393EDE415C85` |
  | Data | `75B22636-668E-11CF-A6D9-00AA0062CE6C` |
  | Simple index | `33000890-E5B1-11CF-89F4-00A0C90349CB` |

  It also reads the content description, markers and the DRM objects, which Quick View has no use for.
  The codec list, the stream bitrates, padding and every other object are passed over.
- **Dirnex walks the same way,** and stops at 16 MiB of header rather than reading on.

### File properties

In order: a file ID (GUID), the file's size (64), its creation date (64), the packet count (64), the
play duration (64, in 100 ns), the send duration (64), the preroll (64, in ms, of which FFmpeg reads
the low 32 bits), flags (32), the smallest packet size (32), the largest (32) and the highest bitrate
(32).

- **Flag bit 0 says broadcast:** the sizes and durations may not be filled in. Bit 1 says seekable.
- **The packet size is the largest.** FFmpeg fails the file when the smallest is 2²⁹ or more.
- **The length** is the play duration less the preroll, when the file is not a broadcast and its size
  on disk is within a twentieth of the size the header states (or either size is unknown). Otherwise
  there is none. The WMV sample states 55.356 s and a preroll of 1.579 s: 53.777 s.

### Stream properties

In order: the stream type (GUID), the error correction type (GUID), a time offset (64), the length of
the type-specific data (32), the length of the error correction data (32), flags (16), 32 reserved
bits, the type-specific data, then the error correction data.

- **The flags' low seven bits are the stream's number,** 1 to 127; the top bit says it is encrypted.
- **The types:**

  | Type | GUID |
  |---|---|
  | Audio | `F8699E40-5B4D-11CF-A8FD-00805F5C442B` |
  | Video | `BC19EFC0-5B4D-11CF-A8FD-00805F5C442B` |
  | JFIF picture | `B61BE100-5B4E-11CF-A8FD-00805F5C442B` |
  | Command | `59DACFC0-59E6-11D0-A3AC-00A0C90348F6` |
  | Embedded stream header (DVR-MS) | `3AFB65E2-47EF-40F2-AC2C-70A90D71D343` |

  FFmpeg fails the whole file on any other type. Dirnex leaves that stream out and reads the rest.
- **A sound's type-specific data is a `WAVEFORMATEX`,** read as an AVI's is.
- **A sound's error correction data** is the audio spread's: the span (8), the virtual packet length
  (16), the virtual chunk length (16), the silence data length (16) and the silence data. FFmpeg
  unscrambles (▸ Objects from payloads) only when the span is over 1, the chunk length is not 0, and
  the packet length is at least two chunks and a whole number of them. The audio spread type is
  `BFC3CD50-618F-11CF-8BB2-00AA00B4E220`; no error correction is `20FB5700-5B55-11CF-A8FD-00805F5C442B`.
  All five files here have a span of 1.
- **A picture's type-specific data** is the encoded width (32), the encoded height (32), a reserved
  byte, the format data's size (16), then a `BITMAPINFOHEADER`. FFmpeg takes the size, the bit count
  and the compression code from the `BITMAPINFOHEADER`, and as configuration everything past its first
  40 bytes, as many as its own size field says. The WMV sample's says 45, so five bytes.
- **FFmpeg reads a JFIF picture stream as Motion JPEG.** A command stream carries data, not sound or
  pictures. Dirnex lists both and plays neither, since no file here has one.
- **The DVR-MS header** wraps a sound's format in a header of its own. Dirnex leaves it out.
- **A second stream with the same number takes the first's place.**

### Header extension

A reserved GUID, a reserved 16-bit field, the data's size (32), then objects. FFmpeg reads the objects
inside as if they stood in the header itself. Dirnex reads them inside the data's size.

### Extended stream properties

In order: the start time (64), the end time (64), the data bitrate (32), the buffer size (32), the
initial buffer fullness (32), the three alternates of those (32 each), the largest object's size (32),
flags (32), the stream's number (16), its language's place in the language list (16), the average time
per frame (64, in 100 ns), the count of stream names (16) and the count of payload extension systems
(16).

- **Then the names,** each a language index (16), a length (16) and that many bytes.
- **Then the payload extension systems,** each a GUID, a data size (16), an info length (32) and that
  much info. A data size of `0xFFFF` means each payload states its extension's size in a 16-bit field
  of its own.
- **A whole stream properties object may follow,** inside this object's size. FFmpeg does not skip to
  the object's end, so its next read meets it. Dirnex reads it as a stream when it is there.
- **The extensions are read in a payload's replicated data, in this order** (▸ Data packets). FFmpeg
  keeps eight a stream and knows each by its first stored byte. It reads the pixel shape from one and
  DVR-MS's times from another. Dirnex reads one, the sample duration
  (`C6BD9450-867F-4907-83A3-C77921B733AD`, two bytes in ms), which the WMV sample gives each picture,
  and skips the rest by their sizes.

### Metadata and languages

- **The metadata object and the metadata library:** a count (16), then each record's language index
  (16), stream number (16), name length in bytes (16), value type (16) and value length (32), then the
  name in UTF-16 and the value.
- **The extended content description:** a count (16), then each record's name length (16), name, value
  type (16), value length (16) and value. FFmpeg rounds an odd name length up, and an odd string value
  length too. A Boolean (type 2) is 32 bits here and 16 in the metadata objects.
- **`AspectRatioX` and `AspectRatioY` give a picture's pixel shape.** A metadata record gives it for its
  stream. The extended content description gives it for any picture stream that states none.
  The values are numbers: type 2 is a Boolean, 3 a 32-bit, 4 a 64-bit and 5 a 16-bit integer.
- **The language list:** a count (16), then each entry's length in bytes (8) and an RFC 1766 tag in
  UTF-16. A stream's language is the entry its extended stream properties point at.

### Data object

- **After its GUID and size:** a file ID (16 bytes), the packet count (64) and two reserved bytes. The
  first packet starts 50 bytes into the object.
- **The packets end at the object's end,** unless the file is a broadcast or the object's size is under
  100. Then they run to the end of the file.

### Data packets

Each packet, in order:

1. **Error correction.** If the first byte's top bit is set, the byte is error correction flags: its
   low four bits are the length of the error correction data after it, and that data is there only
   when bits 5 and 6 are clear. Every packet in the five files here opens `82 00 00`. If the top bit is
   clear, there is no error correction and the byte is the next field.
2. **Length type flags** (8): bit 0 says the packet holds several payloads; bits 1–2, 3–4 and 5–6 are
   the size types of the sequence, the padding length and the packet length. A size type is 0 for a
   field that is absent, 1 for a byte, 2 for 16 bits, 3 for 32.
3. **Property flags** (8): bits 0–1, 2–3 and 4–5 are the size types of each payload's replicated data
   length, offset into its object, and object number. FFmpeg reads the stream number as one byte
   whatever bits 6–7 say.
4. **The packet's length** (absent: the file's packet size), **the sequence** (ignored) and **the
   padding's length** (absent: 0).
5. **The send time** (32, in ms) and **the duration** (16).
6. **With several payloads, a payload flags byte:** its low six bits are the count, and its top two the
   size type of each payload's length.

- **FFmpeg refuses the packet** when its length is 0 or 2²⁹ or more, when the padding is not shorter
  than the length, or when this much header leaves no room inside length less padding.
- **The payloads fill the length less the padding and the header.** A packet shorter than the file's
  smallest packet size counts the difference as padding, so the next packet starts that size on.

Each payload:

1. **The stream number** (8): its low seven bits, with the top bit saying the object is a key frame.
2. **The object number, the offset into the object and the replicated data's length,** each by its
   size type.
3. **Replicated data of 8 bytes or more:** the object's size (32) and its presentation time (32, in
   ms), then the stream's payload extensions. FFmpeg refuses an object of 16 MiB or more.
4. **Replicated data of 1 byte marks a compressed payload.** The offset field is then the first
   object's presentation time, and the byte is the time from one object to the next.
5. **Any other length but 0** ends the packet: FFmpeg passes over the rest of it. A payload with no
   replicated data carries neither size nor time, and FFmpeg falls back on the stream's last ones.
   Dirnex drops such a payload.
6. **The payload's length:** with several payloads, a field of the payload length's size type;
   otherwise whatever room is left. A stated length that runs into the padding is allowed, and the
   padding shrinks by as much. One that runs past the padding fails the packet.
7. **The data.** A compressed payload's data is a run of objects, each a size byte and that many
   bytes, timed from the first time onwards by the step.

### Objects from payloads

- **Each stream builds one object at a time.** Payloads of a stream not being played are passed over.
- **FFmpeg starts a new object** when a payload states a size other than the one being built, or its
  piece would run past the end. Whatever was built is dropped. **Dirnex also starts one** when the
  object number changes, or a piece starts at offset 0, so two objects of the same size are never
  merged when a piece of the first went missing.
- **A piece that does not start at 0, with no object being built, is passed over.** Its object began
  before the reading did. A piece that does not fit inside its object is passed over too.
- **Pieces are written at their offsets.** The object is complete when the bytes written add up to its
  size; FFmpeg fills a gap with zeros.
- **The object's time is the presentation time of the payload that started it, less the preroll.** Its
  key flag is that payload's, and **every sound object counts as a key frame.**
- **At the end of the file,** FFmpeg hands out an object it read only part of, cut to what it read.
  Dirnex drops it.
- **Unscrambling a sound** (span over 1): a complete object of span × the virtual packet length is cut
  into chunks of the virtual chunk length. Chunk *k* of the result is chunk *r* + *c* × (packet length ÷
  chunk length) of the object, where *r* = *k* ÷ span and *c* = *k* mod span. An object of another
  size is left as it is.
- **FFmpeg drops an MPEG-2 picture of over 100 bytes that is all zeros,** which some DVR-MS
  recordings carry. Dirnex plays no MPEG-2 out of ASF, so it has no such case.

### Sound a frame at a time

- **One object can hold several sound frames,** and a frame can run on into the next object.
  FFmpeg's muxer writes one frame to an object. No file on this Mac packs more.
- **FFmpeg runs its parser over every sound stream but AAC.** The parser cuts the objects into
  frames by their headers. The first frame of an object takes the object's time. Each later frame
  takes the time of the frame before it plus that frame's length, counted in whole milliseconds.
- **Dirnex cuts a sound into frames only when it plays it,** and only for codecs whose frames carry
  headers: MP3, MP2, AC-3 and DTS. The system's decoders take one frame to a packet. Each frame is
  timed as FFmpeg times it, in nanoseconds. A frame that started in an earlier object goes on from
  the frame before it.
- **Uncompressed sound is not cut.** An object of PCM lasts as many frames as its bytes hold.
- **Read without a format,** as the tests that compare it with FFmpeg's `-fflags +noparse` do, every
  stream comes out an object at a time.

### Seeking

- **FFmpeg reads the simple index the first time it seeks,** walking the objects after the data
  object's end until it finds one. It uses the index only when it has more than one entry.
- **The simple index:** a file ID (16 bytes), the time between entries (64, in 100 ns), the largest
  packet count (32), the entry count (32), then each entry's packet number (32) and packet count (16).
- **Entry *i* stands for *i* × the interval, less the preroll,** and never below 0. FFmpeg keeps an
  entry only where its packet differs from the entry before.
- **A seek to *t* starts at the packet of the last entry at or before *t*:** the first packet's
  position plus the packet size times the packet number. Both samples' indexes name, for each second,
  the packet where the latest key picture before it starts.
- **From there, a picture stream passes over pieces until a key frame's first piece.** A sound starts
  at its first piece at offset 0.
- **A seek to 0 starts at the first packet.**
- **With no index,** FFmpeg searches by reading timestamps. Dirnex walks the packets from the first, and
  starts at the packet holding the first piece of the picture stream's last key frame at or before
  *t*.

### Pictures shown out of order

A WMV3 sequence whose header allows B-pictures (MAXBFRAMES above 0) stores each one after the anchor
it is shown before ([VC1-VIDEO.md](VC1-VIDEO.md) ▸ B-pictures). Probed 2026-12-10 on the minted
`b-main-modes` stream.

- **ASF times such a stream's objects in the order they are stored,** not as they are shown. FFmpeg
  9.1's muxer wrote objects timed 0, 40, 80 ms and on in stored order, and wrote the same file byte
  for byte whether the RCV it read timed each frame as it is shown or as it is stored. A 2007 thread on
  doom9.org ("Muxing VC-1 in ASF") reports the same of a sample from Microsoft, timed 40 ms apart in
  stored order with its B-pictures among them. No file from Microsoft's tools with B-pictures is on
  this Mac.
- **FFmpeg hands the stored times on.** Its decoder holds each anchor until the next one and times each
  picture it gives out by the packet that let it out. Its pictures come out in the order they are
  shown, each a frame late: the first at 40 ms, and the last with no time.
- **Dirnex times them again, which FFmpeg does not** (`VC1PresentationTimes`). In stored order, anchors
  count up and each B- or BI-picture sorts just before the latest anchor. Of the pictures read and not
  yet timed, the one first in that order takes the lowest time, once a picture after it has been read.
  The objects keep their stored order, which the decoder takes them in. So the first picture shown takes
  the first time, and a file that does time each picture as it is shown keeps its times. Whether
  Microsoft's player shows the first picture at 0, as this does, or a frame late, as FFmpeg does, is
  not known.
- **PTYPE alone says which frames are B- or BI-pictures:** its first two bits are 00, after INTERPFRM,
  FRMCNT and RANGEREDFRM where the sequence has them. A frame of one byte or none is a skipped
  P-picture, which a sequence with B-pictures never codes (ST 421 §8.3.1).
- **After a seek,** the B-pictures stored after the key picture and shown before it lean on an anchor
  the decoder never saw. They are let go, each taking the lowest time held first, so the key picture
  keeps its own.
- **Tests** (`VC1PresentationTimesTests`). `lavf-wmv3-b.wmv` is FFmpeg's ASF of `b-main-modes` five
  times over, 80 pictures, written by `scripts/generate_asf_fixtures.py`. PTYPE is checked against the
  whole picture header on every frame of the B-picture fixtures. Times are checked in stored order and
  as shown, and after a reset. The file's objects are checked as FFmpeg reads them, its pictures
  decoded in stored order and sorted by time against FFmpeg's, and a seek into it. Ten faults put in
  one at a time each failed a test, among them B-pictures sorted after their anchor, a reorder depth
  of 0, and INTERPFRM or RANGEREDFRM not skipped in PTYPE.

### Where Dirnex reads less

- **FFmpeg searches up to 32 KiB for the next `82 00 00`** once a file uses it, to find a packet after
  damage. Dirnex reads each packet where the packet size puts it.
- **Encrypted streams** are listed and never decoded; FFmpeg decrypts one old scheme with a key it is
  given.

## WMA

Read 2026-12-09 in FFmpeg 9.1 (tag `n9.1`): `libavcodec/wmadec.c`, `wma.c`, `wma.h`,
`wma_common.c`, `wma_freqs.c` and `wmadata.h`, which FFmpeg registers as the `wmav1` and `wmav2`
decoders, and the sine window of `sinewin_tablegen.h`. WMA has no published specification. The
inverse transform was measured rather than read (▸ The inverse transform). The tables come over as
numbers through `scripts/generate_wma_tables.py` (▸ Tables).

The bits are read from the top of each byte down, as MPEG's are.

### The format

- **Format tag `0x0160` is version 1, `0x0161` version 2.** Pro (`0x0162`), Lossless (`0x0163`) and
  Voice (`0x000A`) are other codecs, and keep the card.
- **The flags are 16 bits of the format's extra data** (the bytes after the `WAVEFORMATEX`'s 18): at
  byte 2 for version 1, when there are at least 4, and at byte 4 for version 2, when there are at least
  6. Otherwise they are 0.
  - Bit 0: exponents are coded by a Huffman code; clear, by line spectral pairs (▸ Exponents).
  - Bit 1: the bit reservoir: a packet is a superframe holding several frames (▸ Superframes).
  - Bit 2: blocks of several lengths (▸ Blocks).
  - Bits 3–4: how many block lengths (▸ Frames and blocks).
  - **A version 2 stream with at least 8 bytes of extra data whose flags are exactly `0x000D`** has
    blocks of one length, whatever bit 2 says. FFmpeg does this for one file it was sent.
- **The bit rate is the format's average bytes a second times 8.** FFmpeg refuses a rate over 50 000,
  more than two channels, a bit rate of 0 and a block alignment of 0.
- **The WMV sample's** is version 2 at 44.1 kHz in stereo, 128 016 bit/s, a block alignment of 5 945
  and flags `0x000F`. **FFmpeg's encoder** writes flags `0x0001` and nothing else: no reservoir, one
  block length, and Huffman-coded exponents. The ASF sample's are those.

### Frames and blocks

- **A frame is 2^*b* samples a channel**: *b* is 9 at 16 kHz or under, 10 at 22 050 Hz or under (and
  at 32 kHz or under for version 1), and 11 above.
- **With blocks of several lengths**, the count of lengths is bits 3–4 of the flags plus 1, plus 2 more
  when the bit rate per channel is 32 000 or more, at most *b* − 7, and then plus 1. A block of length
  number *k* is the frame length shifted right by *k*: 2 048, 1 024, 512, 256 and 128 at *b* = 11 with
  all five. Otherwise every block is a whole frame.
- **Rates are rounded down for version 2** to 44 100, 22 050, 16 000, 11 025 or 8 000, the first one
  the rate reaches, for the choices below. Version 1 uses its rate as it is, and so does every
  computation below that names the rate rather than the rounded rate.
- **Bits a sample** is the bit rate over channels times the rate, in single precision. For stereo the
  choices below use it times 1.6 ("the stereo figure"); for mono, as it is.
- **The reservoir's offset field** is *n* + 2 bits wide, where 2^*n* is the largest power of two at or
  under the integer part of bits a sample × frame length ÷ 8 + 0.5. FFmpeg refuses a stream where that
  width plus 3 is over 25.
- **Noise coding** is on unless the rule below turns it off, and the top of the coded spectrum, the
  high frequency, starts at half the rate:

  | Rounded rate | Rule |
  |---|---|
  | 44 100 | stereo figure 0.61 or more: off; otherwise × 0.4 |
  | 22 050 | stereo figure 1.16 or more: off; 0.72 or more: × 0.7; otherwise × 0.6 |
  | 16 000 | bits a sample over 0.5: × 0.5; otherwise × 0.3 |
  | 11 025 | × 0.7 |
  | 8 000 | bits a sample 0.625 or less: × 0.5; over 0.75: off; otherwise × 0.65 |
  | any other | bits a sample 0.8 or more: × 0.75; 0.6 or more: × 0.6; otherwise × 0.5 |

  The high frequency is single precision, multiplied in double and stored back.
- **The first coded coefficient** is 3 for version 1 and 0 for version 2.
- **For each block length**, with *L* its length:
  - **The exponent bands** (▸ below).
  - **The last coded coefficient** is the frame length less 9 % of it (an integer division), shifted
    right by *k*.
  - **The high band starts** at the integer part of 2*L* × high frequency ÷ rate (single precision),
    plus 0.5.
  - **The high bands** are the exponent bands cut to start no lower than the high band's start and to
    end no higher than the last coded coefficient, keeping those left with any width. There are at
    most 16.
- **Version 2's exponent bands.** When *b* − 7 − *k* is under 3 and the rate is at least 22 050, they
  come from a table for 44 100, 32 000 or 22 050, the highest the rate reaches, at row *b* − 7 − *k*.
  Otherwise each of the 25 critical frequencies *f* gives a position: 2*L*·*f* + 2·rate, divided by 4 ×
  rate, times 4 (integer arithmetic), at most *L*. Each position above the one before adds a band
  of the difference; the walk stops at the first position that reaches *L*.
- **Version 1's exponent bands.** Each critical frequency gives 2*L*·*f* + rate ÷ 2 (integer), divided
  by the rate, at most *L*. Every difference from the position before is a band, even 0, and the walk
  stops after the band that reaches *L*.
  - **FFmpeg writes every block length's version 1 bands into the first length's row.** So that row
    ends up holding the shortest block's bands, with any entries beyond them left from longer
    blocks, and the other rows stay empty. The high bands are worked out as each row is written, so the
    first length's are right and the others have none. Dirnex does the same, and the version 1
    stream minted for the tests (▸ Tests) holds it to FFmpeg with blocks of several lengths.
  - **With Huffman-coded exponents FFmpeg has no answer to hold to.** A length whose row is empty
    reads each 0 as a band of 4 (▸ Exponents), so a block of 256 values or more runs past the 25
    entries of its row, past the table's last row, and on into the fields FFmpeg stores after the
    table: the high band starts and the coefficient bounds. Dirnex reads a 0 for every entry past
    its table. No file here is such a stream, and the minted one uses line spectral pairs for this
    reason.
- **The noise table** holds 8 192 values. A 32-bit seed starts at 1, and each value steps it to seed ×
  314 159 + 1 (modulo 2³²) and takes it as a signed number times √3 × the noise scale ÷ 2³¹. The noise
  scale is 0.02 with Huffman-coded exponents and 0.04 with line spectral pairs. One position runs
  through the table for the whole stream, across both channels.
- **The coefficient codes come in three pairs.** Pair 2 serves, unless the rate is 32 000 or more:
  then pair 0 when the stereo figure is under 0.72, and pair 1 when it is under 1.16. The pair's first
  code serves every channel but the second channel of a block in mid/side stereo, which takes the
  second.

### Superframes

- **A packet is block alignment bytes.** One that is shorter is refused. One that is longer is that
  many bytes, and FFmpeg hands the rest back to be decoded as the next packet. So an ASF object of
  several block alignments is that many packets; a remainder shorter than one is dropped.
- **Without the reservoir,** a packet is one frame, from its first bit.
- **With the reservoir,** a packet is a superframe:
  1. **4 bits** of index, which FFmpeg passes over.
  2. **4 bits of frame count.** The frames to decode are the count, less 1 when no remainder is held
     from the packet before.
  3. **When that leaves none:** with fewer than 0, or 8 bits or fewer left in the packet, the packet is
     refused. Otherwise every byte after the first is added to the held remainder and nothing comes
     out. FFmpeg then counts the remainder's length as if each byte were a bit, so it is wrong from
     there on; Dirnex counts bytes. No file here has such a packet: each needs a frame longer than a
     packet.
  4. **The bit offset,** in the width worked out above: how many bits at the packet's start finish
     the frame the remainder began. More than are left in the packet is refused.
  5. **With a remainder held,** those bits are added to it, and one frame is decoded from it, starting
     at the bit the remainder starts at. That frame counts as one of the frames to decode.
  6. **The rest of the frames** follow one after another from bit 4 + 4 + the offset field's width +
     the bit offset. A start past the packet's end is refused. The first of them begins with block
     lengths of its own (▸ Blocks).
  7. **The new remainder** is the packet from the byte where the last frame ended to the packet's end,
     with the bit it starts at.
- **A refused packet gives no sound,** not even a frame it finished before the one refused. Dirnex
  then drops the remainder and goes on with the object's next packet. FFmpeg drops it only when a frame
  fails or would overflow the reservoir. A count below 0 (or no frames with 8 bits or fewer left)
  and frames starting past the packet's end leave it held, so the next packet finishes the same frame
  again. Only a damaged stream tells the two apart.

### Blocks

A frame is decoded block by block until the blocks fill it. Each block:

1. **Its lengths,** with blocks of several lengths. Each field is ⌊log₂(count − 1)⌋ + 1 bits, and a
   field's value *v* means a block of length number *v*; *v* past the last length is refused.
   - **The first frame of a superframe's own,** and the first frame of the stream, start with two
     fields: the previous block's length and this block's.
   - **Every other block** takes the previous block's length from the block before, and this one's from
     the "next" it gave.
   - **Every block then reads the next block's length.**
   - **With one length,** all three are the frame's.
   - A block that would run past the frame's end is refused.
2. **For stereo, 1 bit:** mid/side.
3. **For each channel, 1 bit:** whether it is coded. With none coded, the block goes straight to the
   transform (▸ step 13).
4. **The total gain:** 1, plus 7-bit fields, read until one is not 127. A field with fewer than 7 bits
   left is refused.
5. **The escape's level width,** from the total gain: 13 under 15, 12 under 32, 11 under 40, 10 under
   45, and 9 from there on.
6. **Coefficients sent** per channel: the last coded coefficient less the first.
7. **With noise coding:** for each coded channel, a bit for each high band: set, the band is noise and
   its coefficients are not sent. Then for each coded channel, each noise band's gain: the first 7
   bits less 19, every later one the one before plus a high-gain code.
8. **Whether the exponents are new:** always for a block of the frame's length; otherwise 1 bit. New
   exponents are read for every coded channel (▸ Exponents), and each channel remembers the length
   number they were read at. A coded channel with none yet is refused.
9. **The coefficients of each coded channel** (▸ Coefficients). Version 1 in stereo moves to the next
   whole byte after each channel's turn, coded or not.
10. **The scale** is 1 ÷ (*L* ÷ 2), times √(*L* ÷ 2) for version 1.
11. **Each coded channel's spectrum** (▸ The spectrum).
12. **Mid/side,** when set and the second channel is coded: a first channel that is not coded is made
    coded and silent, then each pair of values becomes their sum and their difference.
13. **The transform** (▸ The inverse transform), and the window into the frame (▸ Windows).

### Exponents

Read at block length *L*, for one channel. The first coefficient's exponent and the band rows are
for that length.

- **Coded by Huffman:** exponent steps of 10^(1/16), from 10^(−60/16) to 10^(95/16).
  - **Version 1 starts** with 5 bits plus 10, as a step, filling the first band.
  - **Version 2 starts** at step 36, with nothing filled.
  - **Then until *L* values are filled:** a scale code moves the step by its value less 60, and the
    step's value fills the next band. A step outside the range is refused.
  - **A band of width 0 fills 4 values**, as FFmpeg's fill does, and the last band may run past *L*.
  - **The channel's largest exponent** is the largest value filled.
- **Line spectral pairs:** ten indices, the first and the last two of 3 bits and the rest of 4, each
  picking a value from its row of the code book. Then for each *i* below *L*:
  - *w* = 2 cos(π*i* ÷ the frame length). The cosine runs over the frame's length even in a shorter
    block, as FFmpeg has it.
  - *p* and *q* start at 0.5. For each odd *j* from 1 to 9, *q* is multiplied by *w* less value *j* − 1,
    and *p* by *w* less value *j*.
  - The exponent is (*p*²(2 − *w*) + *q*²(2 + *w*))^(−1/4), and the largest is the channel's largest.
  - **FFmpeg takes the power by table:** a single-precision value's exponent byte *e* picks 2^(−(*e* −
    126)/4), and its top 7 mantissa bits *m* pick a line *A*[*m*] + *B*[*m*]·*t*, where *t* is the
    value's mantissa as a number from 1 to 2. Working down from *m* = 127 with *b* = 1: *a* = ((128 +
    *m*) ÷ 256)^(−1/4), *A*[*m*] = 2*a* − *b*, *B*[*m*] = *b* − *a*, then *b* = *a*. Dirnex does the same.

### Coefficients

- **A coefficient code's symbols:** 0 is an escape, 1 ends the block, and from 2 on each is a level and
  a run. The code's level table gives how many runs each level has: level 1 takes the first count of
  symbols, with runs 0, 1, 2 and so on, level 2 the next, and so on.
- **Decoding** keeps a position from 0 up to the coefficients sent:
  - **A level:** the position moves on by the run, then 1 bit gives the sign (1 positive, 0 negative),
    and the level goes at the position.
  - **An escape:** the level in the escape's width, then a run in the frame's length bits (*b*, not the
    block's), then the sign, then the same.
  - **The position then steps by one,** and the next code is read, until the block ends or the position
    reaches the coefficients sent.
  - A position past the coefficients sent is refused. FFmpeg writes each value at the position modulo
    *L*, and so does Dirnex; a refused block is not heard anyway.

### The spectrum

Each coded channel's *L* values, from its coefficients and exponents. The exponent for coefficient *i*
is the one at *i* shifted left by this block's length number and right by the exponents' own. The
multiplier is 10^(total gain × 0.05) ÷ the channel's largest exponent, times the scale.

- **With noise coding,** taking a noise value for every coefficient, in order:
  1. **Below the first coded coefficient:** noise × exponent × multiplier.
  2. **The power of each noise band:** the mean of its exponents squared.
  3. **From the first coded coefficient to the high band's start,** then each high band, with the
     exponents now counted from the first coded coefficient:
     - **A noise band:** noise × exponent × a multiplier of its own: the square root of its power over
       the last noise band's, times 10^(gain × 0.05), divided by the largest exponent times the noise
       scale, times the scale.
     - **Anything else:** (the next coefficient sent + noise) × exponent × multiplier.
  4. **Past the last coded coefficient:** noise × multiplier × the exponent just before where the
     bands ended, by as many positions as one coefficient spans.
- **Without noise coding:** zeros below the first coded coefficient, then each coefficient sent ×
  exponent × multiplier, and zeros past the last. Here the exponents are counted from position 0, not
  from the first coded coefficient, as FFmpeg has it; it matters to version 1 alone.

### The inverse transform

- ***L* values give 2*L* samples:** sample *n* is −1 ÷ 32 768 × the sum over *k* of value *k* × cos(π
  ÷ *L* × (*n* + ½ + *L* ÷ 2) × (*k* + ½)). Measured 2026-12-09 on FFmpeg's `AV_TX_FLOAT_MDCT` (inverse,
  full, scale 1) against that sum without the −1: every impulse came back negated, within 8 × 10⁻⁸.
- **A channel that is not coded** gives silence, except the second channel of a mid/side block, which
  gives the first channel's samples.

### Windows

The frame keeps 2 × frame length samples a channel. A block of length *L* at position *p* in the frame
writes from *F* ÷ 2 + *p* − *L* ÷ 2, where *F* is the frame length. Its window of length *N* is
sin((*i* + ½) × π ÷ 2*N*) for *i* below *N*.

- **Its first *L* samples,** when the previous block was no shorter: added in, × the window of length
  *L*. When it was shorter, of length *P*: the middle *P* added in, × the window of length *P*, and the
  (*L* − *P*) ÷ 2 after them written as they are; the ones before are left alone.
- **Its last *L* samples,** when the next block is no shorter: written, × the window of length *L*
  backwards. When it is shorter, of length *N*: the first (*L* − *N*) ÷ 2 written as they are, the
  middle *N* × the window of length *N* backwards, and the rest written as zeros.
- **Once the blocks fill the frame,** its first *F* samples are the frame's sound, and the second *F*
  move down to the start for the next frame.

### Output

- **Each frame gives frame length samples a channel,** so a superframe gives as many frames as it
  decodes. FFmpeg's output is planar single precision, from −1 to 1.
- **FFmpeg drops the first 2 × frame length samples** after it opens the decoder and after every seek,
  and times what is left from where the dropped ones started. The WMV sample's sound starts at
  0.093 s and the ASF sample's at 0.085 s, two frames in.
- **At the end FFmpeg adds one more frame,** the first half of what the frame keeps.
- **ASF times a superframe with reservoir loosely.** The WMV sample's first object is stated at 0 and
  decodes 16 384 samples (0.3715 s), while its second is stated at 0.325 s. Each later object then
  starts where the one before ends. FFmpeg passes the stated times on, and its own output runs on
  sample after sample.
- **Dirnex gives the same samples,** as 32-bit float PCM with the channels interleaved, an object at
  a time (`WMADecodingDemuxer`). It drops the first two frames after the start and after every seek,
  and adds the last at the end, as FFmpeg does. It times its packets by their samples
  (`MediaSampleClock`, as for decoded DTS): a stated time within half a packet of where the sound has
  reached is taken as that, so the WMV sample's loose objects run on without a gap. An object that
  gives no sound starts the count again from the next one's stated time.
- **For a seek, the ASF demuxer times a WMA object by its superframe headers,** without decoding it:
  the frames each count states, or one a packet without the reservoir. A count is the frames its
  packet finishes, or one more when nothing is held before it, so an object never lasts less than it
  decodes to, and a seek keeps the object that holds its target.

### Tests

`scripts/generate_wma_fixtures.py` writes the fixtures and FFmpeg's decodes of them:

- **Seven files from FFmpeg's encoder,** versions 1 and 2 at several rates and bit rates. Its encoder
  writes Huffman-coded exponents, one block length and no reservoir.
- **Three streams minted by the script,** which FFmpeg's encoder never writes: the reservoir with
  frames across packets, blocks of several lengths, mid/side stereo, noise coding with its high-band
  gains, escaped coefficients, and line spectral pairs. Version 2 is minted with each kind of
  exponent, and version 1 with line spectral pairs (▸ Frames and blocks).
- **Dirnex matches FFmpeg** to over 130 dB on every fixture, which is single precision's rounding.
  Four faults put in on purpose (windows at the block's own length, exponents not shifted for a
  shorter block, noise bands' gains dropped, the frame across packets dropped) each left the encoder's
  files above that bar and took every minted one to 63 dB or less.
- **The two Windows Media samples on this Mac are silent,** FFmpeg's decode of both peaking at 0, so
  they hold the superframes' layout and FFmpeg's sample counts and nothing of the sound.

### Tables

`scripts/generate_wma_tables.py` takes them as numbers from FFmpeg 9.1, recording each file's SHA-256:

- **From `wmadata.h`:** the six coefficient codes (code and length for each symbol) and their level
  tables, the exponent band rows for 22 050, 32 000 and 44 100, the high-gain code, and the line
  spectral pairs' code book.
  - **The high-gain code** is 37 (symbol, length) pairs in the order of their codes: the first takes the
    code of all zeros at its length, and each next one the code after the one before, at its own
    length. A symbol's value is its number less 18.
- **From `aactab.c`:** the scale code, which is AAC's scale factor code (121 codes and lengths).
- **From `wma_freqs.c`:** the 25 critical frequencies.

All seven codes are complete: their lengths' Kraft sums are exactly 1. The exponent steps are not
taken: FFmpeg's table of them is 10^(*i* ÷ 16) for *i* from −60 to 95, and all 156 match that,
computed in double and stored in single precision.
