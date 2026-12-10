#!/usr/bin/env python3
"""Writes the ASF reader's test fixtures (PLAN.md §M44 ▸ Slice 1, docs/WINDOWS-MEDIA.md ▸ ASF).

Run from the repository's root:

    python3 -I scripts/generate_asf_fixtures.py [--capture <a .wmv>]

Three files come from FFmpeg's ASF muxer, from its test patterns, and two more from the muxer over a
VC-1 fixture five times over, since FFmpeg has no VC-1 encoder: `lavf-wmv3.wmv` from `p-simple.rcv`
(PLAN.md §M44 ▸ Slice 4) and `lavf-wmv3-b.wmv` from `b-main-modes.rcv`, whose B-pictures are stored
after the anchors they are shown before (§M44 ▸ Slice 5). Each repeat's frames are timed 40 ms apart in
the order they are stored, which is how the muxer times them whatever it is handed: it wrote the same
file from the RCV's own times, the times the pictures are shown at. FFmpeg's RCV reader reports invalid
data after the last frame of the B-picture RCV, from four repeats on, having read all 80: the file's
objects are the stream's frames five times in order, and FFmpeg decodes it to its own pictures of the
stream five times over (checked 2026-12-10). Four more hold a VC-1 fixture once each, for the
main-profile tools (§M44 ▸ Slice 5, app pass): `lavf-wmv3-bi.wmv` (overlap, RANGERED and BI-pictures),
`lavf-wmv3-range.wmv` (range-reduced pictures and intensity compensation), and `lavf-wmv3-dquant.wmv`
and `lavf-wmv3-dquant2.wmv`. One more is minted here byte by byte
for what neither the muxer nor any file on this Mac writes: compressed payloads, a scrambled sound,
packets with no error correction, a packet shorter than the packet size, a payload whose length runs
into the padding, payload extensions of a fixed and a stated size, a language list, a pixel shape,
and a stream properties object inside the extended stream properties.

A second minted file, `minted-mp3-packed.asf`, holds MP3 three frames to an object, which FFmpeg's
muxer never writes. Its frames are FFmpeg's (`libmp3lame`), and the file is laid out here.

Beside each file goes FFmpeg's reading of it, `<name>.objects.csv`: per object, the stream's number,
its time in milliseconds, its size, whether it is a key frame, and its MD5. FFmpeg reads with
`-fflags +nofillin+noparse`, so its packets are the demuxer's own objects, unsplit by a parser.
Beside the MP3 file also goes `<name>.frames.csv`, the same with FFmpeg's parser on and its times
filled in: one line a frame, each after an object's first timed by the frames before it.

`--capture` writes `sample-1440p.wmv.sparse` from the WMV sample: its header, the headers of its first
120 packets and of 60 packets around its second key picture, and its simple index, at their own
offsets (`SparseCaptureSource`). No picture or sound bytes are kept.

The FFmpeg files depend on the FFmpeg that writes them: 9.1 wrote the checked-in ones.
"""

import hashlib
import os
import struct
import subprocess
import sys
import tempfile
import uuid

OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "ASF")

GENERATED = {
    # WMV2 and WMA v2, a key picture a second, 400-byte packets so a picture runs over several.
    "lavf-wmv2-wmav2.asf": [
        "-f", "lavfi", "-i", "testsrc2=s=64x48:r=25", "-f", "lavfi", "-i", "sine=f=440:r=22050",
        "-t", "3", "-c:v", "wmv2", "-g", "25", "-q:v", "5", "-c:a", "wmav2", "-b:a", "32k",
        "-ac", "1", "-packet_size", "400",
    ],
    # Sound alone, which FFmpeg's muxer gives no index.
    "lavf-wmav2.wma": [
        "-f", "lavfi", "-i", "sine=f=440:r=44100", "-t", "2", "-c:a", "wmav2", "-b:a", "64k",
        "-ac", "2",
    ],
    # WMV3, which the core decodes: the VC-1 fixture's eight pictures five times, two key pictures in each.
    "lavf-wmv3.wmv": ["-i", "wmv3.rcv", "-c", "copy"],
    # WMV3 with B-pictures: 16 pictures five times, key pictures at 0 and 12 in each.
    "lavf-wmv3-b.wmv": ["-i", "wmv3-b.rcv", "-c", "copy"],
    # Slice 5's main-profile tools, each minted stream once: overlap, RANGERED and BI-pictures under
    # MAXBFRAMES 7; range-reduced pictures and intensity compensation; DQUANT 1; DQUANT 2.
    "lavf-wmv3-bi.wmv": ["-i", "wmv3-bi.rcv", "-c", "copy"],
    "lavf-wmv3-range.wmv": ["-i", "wmv3-range.rcv", "-c", "copy"],
    "lavf-wmv3-dquant.wmv": ["-i", "wmv3-dquant.rcv", "-c", "copy"],
    "lavf-wmv3-dquant2.wmv": ["-i", "wmv3-dquant2.rcv", "-c", "copy"],
    # MPEG-4 Part 2 and MP3, which the system and the core decode.
    "lavf-mpeg4-mp3.asf": [
        "-f", "lavfi", "-i", "testsrc2=s=64x48:r=25", "-f", "lavfi", "-i", "sine=f=440:r=44100",
        "-t", "2", "-c:v", "mpeg4", "-g", "25", "-q:v", "5", "-c:a", "libmp3lame", "-b:a", "64k",
        "-ac", "1", "-packet_size", "500",
    ],
}


def guid(text):
    """A GUID written the usual way, as ASF stores it: its first three fields little-endian."""
    return uuid.UUID(text).bytes_le


def asf_object(name, body):
    return guid(name) + struct.pack("<Q", 24 + len(body)) + body


HEADER = "75B22630-668E-11CF-A6D9-00AA0062CE6C"
DATA = "75B22636-668E-11CF-A6D9-00AA0062CE6C"
SIMPLE_INDEX = "33000890-E5B1-11CF-89F4-00A0C90349CB"
FILE_PROPERTIES = "8CABDCA1-A947-11CF-8EE4-00C00C205365"
STREAM_PROPERTIES = "B7DC0791-A9B7-11CF-8EE6-00C00C205365"
HEADER_EXTENSION = "5FBF03B5-A92E-11CF-8EE3-00C00C205365"
HEADER_EXTENSION_RESERVED = "ABD3D211-A9BA-11CF-8EE6-00C00C205365"
EXTENDED_STREAM = "14E6A5CB-C672-4332-8399-A96952065B5A"
METADATA = "C5F8CBEA-5BAF-4877-8467-AA8C44FA4CCA"
LANGUAGE_LIST = "7C4346A9-EFE0-4BFC-B229-393EDE415C85"
AUDIO = "F8699E40-5B4D-11CF-A8FD-00805F5C442B"
VIDEO = "BC19EFC0-5B4D-11CF-A8FD-00805F5C442B"
AUDIO_SPREAD = "BFC3CD50-618F-11CF-8BB2-00AA00B4E220"
NO_CORRECTION = "20FB5700-5B55-11CF-A8FD-00805F5C442B"
SAMPLE_DURATION = "C6BD9450-867F-4907-83A3-C77921B733AD"
# An extension this reader skips, made up for the fixture, stated as a variable size.
OTHER_EXTENSION = "0D1D3B5A-6E7F-4C2B-9A11-5E2F00ABCDEF"

PACKET = 120
PREROLL = 1000


def stream_properties(kind, number, type_specific, correction, correction_data=b""):
    body = (
        guid(kind) + guid(correction) + struct.pack("<QII", 0, len(type_specific), len(correction_data))
        + struct.pack("<HI", number, 0) + type_specific + correction_data
    )
    return asf_object(STREAM_PROPERTIES, body)


def picture(number):
    bitmap = struct.pack("<IiiHH4sIiiII", 40, 64, 48, 1, 24, b"ZZZZ", 0, 0, 0, 0, 0)
    return stream_properties(
        VIDEO, number, struct.pack("<IIBH", 64, 48, 2, len(bitmap)) + bitmap, NO_CORRECTION
    )


def pcm(number, span=1, packet=0, chunk=0):
    wave = struct.pack("<HHIIHHH", 1, 1, 8000, 16000, 2, 16, 0)
    spread = struct.pack("<BHHH", span, packet or 2, chunk or 2, 1) + b"\0"
    return stream_properties(AUDIO, number, wave, AUDIO_SPREAD, spread[:8])


def extended_stream(number, language, frame_time, extensions, embedded=b""):
    body = struct.pack(
        "<QQIIIIIIIIHHQHH", 0, 0, 64000, 1000, 0, 0, 0, 0, 1000, 2, number, language,
        frame_time, 0, len(extensions),
    )
    for name, size in extensions:
        body += guid(name) + struct.pack("<HI", size, 0)
    return asf_object(EXTENDED_STREAM, body + embedded)


def utf16(text):
    return text.encode("utf-16-le") + b"\0\0"


def metadata(records):
    body = struct.pack("<H", len(records))
    for stream, name, value in records:
        encoded = utf16(name)
        body += struct.pack("<HHHHI", 0, stream, len(encoded), 3, 4) + encoded + struct.pack("<I", value)
    return asf_object(METADATA, body)


def languages(tags):
    body = struct.pack("<H", len(tags))
    for tag in tags:
        encoded = utf16(tag)
        body += struct.pack("<B", len(encoded)) + encoded
    return asf_object(LANGUAGE_LIST, body)


def pattern(seed, count):
    return bytes((seed + index * 7) & 0xFF for index in range(count))


# Property flags for every packet: a byte each for the replicated data's length and the object's
# number, 32 bits for the offset, and a byte for the stream number, as both samples have them.
PROPERTY = 0x5D


def payload(stream, number, offset, replicated, data, key=False, length=None):
    """A payload with a byte of length when `length` is given (several to a packet)."""
    head = struct.pack("<BBIB", stream | (0x80 if key else 0), number, offset, len(replicated))
    head += replicated
    if length is not None:
        head += struct.pack("<B", length)
    return head + data


def replicated(size, time, extensions=b""):
    return struct.pack("<II", size, time) + extensions


def minted():
    """The minted file's bytes (▸ the module's docstring)."""
    picture_ext = struct.pack("<H", 40) + struct.pack("<H", 3) + b"\x01\x02\x03"
    first_picture = pattern(1, 59)
    sound = [pattern(50 + i, 16) for i in range(2)]
    scrambled = pattern(90, 16)
    compressed = [pattern(120 + i * 10, size) for i, size in enumerate([5, 5, 3])]
    second_picture = pattern(200, 80)

    packets = []
    # 0: two payloads, the picture's first 30 bytes and a whole sound object; padding stated.
    body = payload(1, 1, 0, replicated(59, 1000, picture_ext), first_picture[:30], key=True, length=30)
    body += payload(2, 1, 0, replicated(16, 1000), sound[0], length=16)
    head_size = 1 + 1 + 1 + 6 + 1
    padding = PACKET - head_size - len(body)
    packets.append(struct.pack("<BBB", 0x09, PROPERTY, padding) + struct.pack("<IH", 0, 0)
                   + struct.pack("<B", 0x42) + body + b"\0" * padding)
    # 1: one payload, the picture's rest, in a packet stating a length of 60; the file's smallest
    # packet size makes it take 120.
    body = payload(1, 1, 30, replicated(59, 1000, picture_ext), first_picture[30:])
    assert 1 + 1 + 1 + 6 + len(body) == 60
    packets.append(struct.pack("<BBB", 0x20, PROPERTY, 60) + struct.pack("<IH", 0, 0) + body
                   + b"\0" * (PACKET - 60))
    # 2: a compressed payload of three sound objects 25 ms apart, then a scrambled sound object.
    run = b"".join(struct.pack("<B", len(c)) + c for c in compressed)
    body = struct.pack("<BBIB", 4, 1, 1000, 1) + struct.pack("<B", 25) + struct.pack("<B", len(run)) + run
    body += payload(3, 1, 0, replicated(16, 1010), scrambled, length=16)
    padding = PACKET - head_size - len(body)
    packets.append(struct.pack("<BBB", 0x09, PROPERTY, padding) + struct.pack("<IH", 0, 0)
                   + struct.pack("<B", 0x42) + body + b"\0" * padding)
    # 3: a payload stating 14 bytes where the packet leaves 10, which the padding gives up.
    body = payload(2, 2, 0, replicated(14, 1020), sound[1][:14], length=14)
    padding = PACKET - head_size - (len(body) - 4)
    packets.append(struct.pack("<BBB", 0x09, PROPERTY, padding) + struct.pack("<IH", 0, 0)
                   + struct.pack("<B", 0x41) + body + b"\0" * (padding - 4))
    # 4: the second key picture, whole.
    body = payload(1, 2, 0, replicated(80, 1080, picture_ext), second_picture, key=True)
    padding = PACKET - (1 + 1 + 1 + 6) - len(body)
    packets.append(struct.pack("<BBB", 0x08, PROPERTY, padding) + struct.pack("<IH", 0, 0) + body
                   + b"\0" * padding)
    assert all(len(p) == PACKET for p in packets)

    embedded = picture(1)
    extension = b"".join([
        extended_stream(1, 0, 400000, [(SAMPLE_DURATION, 2), (OTHER_EXTENSION, 0xFFFF)], embedded),
        extended_stream(2, 1, 0, []),
        languages(["en-us", "ru-ru"]),
        metadata([(1, "AspectRatioX", 4), (1, "AspectRatioY", 3)]),
    ])
    header_extension = asf_object(
        HEADER_EXTENSION, guid(HEADER_EXTENSION_RESERVED) + struct.pack("<HI", 6, len(extension)) + extension
    )
    data = asf_object(DATA, b"\0" * 16 + struct.pack("<QBB", len(packets), 1, 1) + b"".join(packets))
    # The index: entry i stands for i × 50 ms less the preroll. The second key picture, at 80 ms,
    # starts in packet 4, which entries from 22 on name.
    entries = b"".join(struct.pack("<IH", 0 if i < 22 else 4, 1) for i in range(24))
    index = asf_object(SIMPLE_INDEX, b"\0" * 16 + struct.pack("<QII", 500000, 1, 24) + entries)

    def header(file_size):
        properties = asf_object(
            FILE_PROPERTIES,
            b"\0" * 16 + struct.pack(
                "<QQQQQQIIII", file_size, 0, len(packets), 11_000_000, 1_000_000, PREROLL, 2, PACKET,
                PACKET, 64000,
            ),
        )
        objects = [properties, header_extension, pcm(2), pcm(3, span=2, packet=8, chunk=4), pcm(4)]
        body = struct.pack("<IBB", len(objects), 1, 2) + b"".join(objects)
        return asf_object(HEADER, body)

    size = len(header(0)) + len(data) + len(index)
    return header(size) + data + index


def mp3_frames():
    """A second of a 440 Hz tone as FFmpeg's MP3 encoder writes it, cut into its frames."""
    stream = subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "sine=f=440:r=44100",
         "-t", "1", "-c:a", "libmp3lame", "-b:a", "64k", "-ac", "1", "-write_xing", "0",
         "-id3v2_version", "0", "-fflags", "+bitexact", "-f", "mp3", "-"],
        check=True, capture_output=True,
    ).stdout
    rates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    frames = []
    at = 0
    while at + 4 <= len(stream):
        head = struct.unpack_from(">I", stream, at)[0]
        assert head >> 21 == 0x7FF and (head >> 17) & 0xF == 0xD, "an MPEG-1 layer III header"
        length = 144000 * rates[(head >> 12) & 0xF] // 44100 + ((head >> 9) & 1)
        frames.append(stream[at:at + length])
        at += length
    return frames


def minted_mp3():
    """`minted-mp3-packed.asf`: MP3 at 44.1 kHz, three frames to an object (the last one), one object
    to a 700-byte packet with no error correction and its padding stated in 16 bits, a 500 ms
    preroll, and no index."""
    frames = mp3_frames()
    size = 700
    preroll = 500
    packets = []
    for first in range(0, len(frames), 3):
        data = b"".join(frames[first:first + 3])
        time = preroll + round(first * 1152 * 1000 / 44100)
        body = payload(1, first // 3 & 0xFF, 0, replicated(len(data), time), data, key=True)
        padding = size - 10 - len(body)
        packets.append(struct.pack("<BBH", 0x10, PROPERTY, padding) + struct.pack("<IH", time, 0)
                       + body + b"\0" * padding)
    wave = struct.pack("<HHIIHHH", 0x55, 1, 44100, 8000, 1, 0, 12) + struct.pack("<HIHHH", 1, 2, 209, 1, 1393)
    sound = stream_properties(AUDIO, 1, wave, NO_CORRECTION)
    data = asf_object(DATA, b"\0" * 16 + struct.pack("<QBB", len(packets), 1, 1) + b"".join(packets))
    played = round(len(frames) * 1152 * 10_000_000 / 44100)

    def header(file_size):
        properties = asf_object(
            FILE_PROPERTIES,
            b"\0" * 16 + struct.pack(
                "<QQQQQQIIII", file_size, 0, len(packets), played + preroll * 10_000, played,
                preroll, 2, size, size, 64000,
            ),
        )
        body = struct.pack("<IBB", 2, 1, 2) + properties + sound
        return asf_object(HEADER, body)

    return header(len(header(0)) + len(data)) + data


def ffmpeg_objects(path, parsed=False):
    """FFmpeg's objects of `path`, or with `parsed` the frames its parser cuts them into, as the CSV
    lines the tests read."""
    output = subprocess.run(
        [
            "ffprobe", "-v", "error", "-fflags", "+genpts" if parsed else "+nofillin+noparse",
            "-show_data_hash", "MD5",
            "-show_entries", "packet=stream_index,dts,size,flags,data_hash:stream=index,id",
            "-of", "json", path,
        ],
        check=True, capture_output=True, text=True,
    ).stdout
    import json
    probed = json.loads(output)
    numbers = dict(enumerate(stream_numbers(open(path, "rb").read())))
    lines = []
    for packet in probed["packets"]:
        md5 = packet["data_hash"].split(":")[1]
        key = 1 if packet["flags"].startswith("K") else 0
        number = numbers[packet["stream_index"]]
        lines.append(f"{number},{packet['dts']},{packet['size']},{key},{md5}")
    # Each stream in its own order, the streams by number.
    lines.sort(key=lambda line: int(line.split(",")[0]))
    return "stream,time,size,key,md5\n" + "\n".join(lines) + "\n"


def stream_numbers(data):
    """The streams' numbers in the order FFmpeg makes its streams: as the header lists their stream
    properties, reading the header extension's objects where it stands, and a stream properties
    object inside extended stream properties after them. ffprobe prints no ASF stream's number."""
    numbers = []

    def walk(offset, end):
        while offset + 24 <= end:
            name = str(uuid.UUID(bytes_le=bytes(data[offset:offset + 16]))).upper()
            size = struct.unpack_from("<Q", data, offset + 16)[0]
            if name == STREAM_PROPERTIES:
                numbers.append(struct.unpack_from("<H", data, offset + 72)[0] & 0x7F)
            elif name == HEADER_EXTENSION:
                walk(offset + 46, offset + size)
            elif name == EXTENDED_STREAM:
                at = offset + 24 + 60
                names, extensions = struct.unpack_from("<HH", data, at)
                at += 4
                for _ in range(names):
                    at += 4 + struct.unpack_from("<H", data, at + 2)[0]
                for _ in range(extensions):
                    at += 22 + struct.unpack_from("<I", data, at + 18)[0]
                walk(at, offset + size)
            elif name == DATA:
                return
            offset += size

    walk(30, struct.unpack_from("<Q", data, 16)[0])
    return numbers


def walk_packet(data, base, size):
    """The byte ranges of one packet holding no picture or sound: its header, and each payload's."""
    o = base
    flags = data[o]
    o += 1
    if flags & 0x80:
        o += flags & 0x0F
        flags = data[o]
        o += 1
    prop = data[o]
    o += 1

    def field(kind, default):
        nonlocal o
        kind &= 3
        if kind == 0:
            return default
        width = {1: 1, 2: 2, 3: 4}[kind]
        value = int.from_bytes(data[o:o + width], "little")
        o += width
        return value

    length = field(flags >> 5, size)
    field(flags >> 1, 0)
    padding = field(flags >> 3, 0)
    o += 6
    count = 1
    payload_type = 0
    if flags & 1:
        count = data[o] & 0x3F
        payload_type = data[o] >> 6
        o += 1
    ranges = []
    start = base
    end = base + length - padding
    for _ in range(count):
        o += 1
        field(prop >> 4, 0)
        field(prop >> 2, 0)
        replicated_size = field(prop, 0)
        o += replicated_size
        if flags & 1:
            payload_length = field(payload_type, 0)
        else:
            payload_length = end - o
        ranges.append((start, o))
        o += payload_length
        start = o
    return ranges


def capture(path):
    data = open(path, "rb").read()
    header_size = struct.unpack_from("<Q", data, 16)[0]
    first_packet = header_size + 50
    size = struct.unpack_from("<I", data, 30 + 24 + 72)[0]
    ranges = [(0, first_packet)]
    for number in list(range(120)) + list(range(655, 715)):
        ranges += walk_packet(data, first_packet + number * size, size)
    data_size = struct.unpack_from("<Q", data, header_size + 16)[0]
    index_at = header_size + data_size
    ranges.append((index_at, len(data)))
    merged = []
    for start, end in sorted(ranges):
        if merged and start <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(end, merged[-1][1]))
        else:
            merged.append((start, end))
    out = b"DXSPARS1" + struct.pack(">Q", len(data))
    for start, end in merged:
        out += struct.pack(">QI", start, end - start) + data[start:end]
    return out


VC1_FIXTURES = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "VC1")


def repeated_rcv(path, times):
    """The RCV file (ST 421 Annex L) at `path` with its pictures `times` over, each 40 ms after the
    one before: its first picture is a key picture, so each repeat decodes as the first did."""
    data = open(path, "rb").read()
    count = struct.unpack_from("<I", data, 0)[0] & 0xFFFFFF
    frames, offset = [], 36
    for _ in range(count):
        size = struct.unpack_from("<I", data, offset)[0]
        frames.append((size, data[offset + 8:offset + 8 + (size & 0xFFFFFF)]))
        offset += 8 + (size & 0xFFFFFF)
    out = bytearray(data[:36])
    struct.pack_into("<I", out, 0, (count * times) | (data[3] << 24))
    for index in range(count * times):
        size, body = frames[index % count]
        out += struct.pack("<II", size, 40 * index) + body
    return bytes(out)


def main():
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        for name, stream, times in [
            ("wmv3.rcv", "p-simple.rcv", 5), ("wmv3-b.rcv", "b-main-modes.rcv", 5),
            ("wmv3-bi.rcv", "b-main-bi.rcv", 1), ("wmv3-range.rcv", "p-main-range.rcv", 1),
            ("wmv3-dquant.rcv", "p-main-dquant.rcv", 1), ("wmv3-dquant2.rcv", "p-main-dquant2.rcv", 1),
        ]:
            with open(os.path.join(scratch, name), "wb") as file:
                file.write(repeated_rcv(os.path.join(VC1_FIXTURES, stream), times))
        for name, arguments in GENERATED.items():
            path = os.path.abspath(os.path.join(OUT, name))
            subprocess.run(
                ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *arguments, "-threads", "1",
                 "-fflags", "+bitexact", "-f", "asf", path],
                check=True, cwd=scratch,
            )
    with open(os.path.join(OUT, "minted-features.asf"), "wb") as file:
        file.write(minted())
    with open(os.path.join(OUT, "minted-mp3-packed.asf"), "wb") as file:
        file.write(minted_mp3())
    with open(os.path.join(OUT, "minted-mp3-packed.asf.frames.csv"), "w") as file:
        file.write(ffmpeg_objects(os.path.join(OUT, "minted-mp3-packed.asf"), parsed=True))
    for name in [*GENERATED, "minted-features.asf", "minted-mp3-packed.asf"]:
        path = os.path.join(OUT, name)
        with open(path + ".objects.csv", "w") as file:
            file.write(ffmpeg_objects(path))
        print(name, os.path.getsize(path), hashlib.sha256(open(path, "rb").read()).hexdigest()[:16])
    if "--capture" in sys.argv:
        source = sys.argv[sys.argv.index("--capture") + 1]
        path = os.path.join(OUT, "sample-1440p.wmv.sparse")
        with open(path, "wb") as file:
            file.write(capture(source))
        print(os.path.basename(path), os.path.getsize(path))


if __name__ == "__main__":
    main()
