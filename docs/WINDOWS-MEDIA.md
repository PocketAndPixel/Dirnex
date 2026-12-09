# Windows Media

What `DirnexCore` does with Windows Media files (PLAN.md §M44): the ASF container, and later WMA
and WMV3. FFmpeg's demuxer and decoders are the reference. Their licence is the LGPL, so the core
must not become a work based on their code (PLAN.md §M43 ▸ Decided 2026-12-08):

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

### Where Dirnex reads less

- **FFmpeg searches up to 32 KiB for the next `82 00 00`** once a file uses it, to find a packet after
  damage. Dirnex reads each packet where the packet size puts it.
- **Encrypted streams** are listed and never decoded; FFmpeg decrypts one old scheme with a key it is
  given.
