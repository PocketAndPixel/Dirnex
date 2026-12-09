#!/usr/bin/env python3
"""Writes the WMA decoder's test fixtures (PLAN.md §M44 ▸ Slice 2, docs/WINDOWS-MEDIA.md ▸ WMA).

Run from the repository's root:

    python3 -I scripts/generate_wma_fixtures.py

Each file is 0.3 s of tones and a little pseudo-random noise, through FFmpeg's WMA encoder into its
ASF muxer, chosen so that between them they take each rule a stream's rate, bit rate and channels
choose (docs/WINDOWS-MEDIA.md ▸ Frames and blocks):

| File | Version | Rate | Channels | Bit rate | Frame | Noise coding | Code pair |
|---|---|---|---|---|---|---|---|
| lavc-wmav2-44k-32k | 2 | 44 100 | 2 | 32 000 | 2 048 | on, 44 100's | 0 |
| lavc-wmav2-48k-64k | 2 | 48 000 | 2 | 64 000 | 2 048 | off | 1 |
| lavc-wmav2-22k-40k | 2 | 22 050 | 2 | 40 000 | 1 024 | off | 2 |
| lavc-wmav2-16k-24k | 2 | 16 000 | 1 | 24 000 | 512 | on, 16 000's | 2 |
| lavc-wmav1-22k-24k | 1 | 22 050 | 1 | 24 000 | 1 024 | on, 22 050's | 2 |
| lavc-wmav1-32k-48k | 1 | 32 000 | 2 | 48 000 | 1 024 | on, any other rate's | 2 |
| lavc-wmav1-44k-64k | 1 | 44 100 | 2 | 64 000 | 2 048 | off | 2 |

FFmpeg's encoder writes Huffman-coded exponents, one block length and no reservoir, and never codes a
high band as noise. Three more files are minted here, bit by bit, for the rest:

| File | Version | Rate | Channels | Bit rate | Exponents | Block lengths |
|---|---|---|---|---|---|---|
| minted-wmav2-lsp-44k | 2 | 44 100 | 2 | 32 000 | line spectral pairs | 2 048 to 128 |
| minted-wmav2-huffman-22k | 2 | 22 050 | 2 | 24 000 | Huffman, version 2's bands | 1 024 to 128 |
| minted-wmav1-lsp-32k | 1 | 32 000 | 2 | 48 000 | line spectral pairs | 1 024 to 256 |

Each uses the bit reservoir, with frames running over packets, and blocks of every length in a random
order, so every join of two lengths is windowed. Each has noise coding on, with high bands coded as
noise and their gains, and mid/side blocks, among them the rare one whose first channel is not coded
and the one whose second is not. Exponents are kept for later blocks of other lengths, the total gain
takes every escape width and a second field, and coefficients come as codes and as escapes. The
content is pseudo-random from a fixed seed: it need not sound like anything, only take the paths.
The codes come from the repository's own generated tables (`WMATables.swift`,
`WMACoefficientTables*.swift`), so FFmpeg's decoding checks those as well. The ASF around them is
laid out with `generate_asf_fixtures.py`'s writers.

Beside each goes FFmpeg's decoding of it, `<name>.f32.deflate`: interleaved 32-bit float samples as
`ffmpeg -i <file> -f f32le` writes them, compressed with DEFLATE (no zlib header), which
`NSData.decompressed(using: .zlib)` reads. FFmpeg's decoding leaves out the first two frames and adds
one at the end (docs/WINDOWS-MEDIA.md ▸ Output).

The files depend on the FFmpeg that writes them: 9.1 wrote the checked-in ones.
"""

import importlib.util
import os
import random
import re
import struct
import subprocess
import sys
import zlib

OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "WMA")

FIXTURES = [
    ("lavc-wmav2-44k-32k", "wmav2", 44100, 2, "32k"),
    ("lavc-wmav2-48k-64k", "wmav2", 48000, 2, "64k"),
    ("lavc-wmav2-22k-40k", "wmav2", 22050, 2, "40k"),
    ("lavc-wmav2-16k-24k", "wmav2", 16000, 1, "24k"),
    ("lavc-wmav1-22k-24k", "wmav1", 22050, 1, "24k"),
    ("lavc-wmav1-32k-48k", "wmav1", 32000, 2, "48k"),
    ("lavc-wmav1-44k-64k", "wmav1", 44100, 2, "64k"),
]

# Tones that start loud and fall away, so the total gain moves and the escapes are reached, a
# high one for the top of the spectrum, and noise from the expression evaluator's seeded `random`.
SOURCE = (
    "aevalsrc="
    "0.7*sin(2*PI*220*t)*exp(-4*t)+0.2*sin(2*PI*1500*t)+0.05*sin(2*PI*6100*t)"
    "+0.03*(random(0)-0.5)"
    "|0.4*sin(2*PI*330*t)+0.15*sin(2*PI*2500*t)*gt(t\\,0.1)+0.04*sin(2*PI*9300*t)"
    "+0.03*(random(1)-0.5)"
    ":s={rate}:d=0.3:c=stereo"
)


def run(arguments):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *arguments], check=True)


# The minted files: name, version, rate, channels, bit rate, the format's flags, block alignment,
# frames, and the seed. Flags: 1 Huffman exponents, 2 the reservoir, 4 several block lengths, and
# bits 3 and 4 how many (docs/WINDOWS-MEDIA.md ▸ WMA ▸ The format).
MINTED = [
    ("minted-wmav2-lsp-44k", 2, 44100, 2, 32000, 0x02 | 0x04 | 3 << 3, 160, 16, 1),
    ("minted-wmav2-huffman-22k", 2, 22050, 2, 24000, 0x01 | 0x02 | 0x04 | 3 << 3, 160, 24, 2),
    # Version 1 with line spectral pairs: with several block lengths, its Huffman-coded exponents run
    # past FFmpeg's band table (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Frames and blocks), leaving nothing to
    # hold a decoder to.
    ("minted-wmav1-lsp-32k", 1, 32000, 2, 48000, 0x02 | 0x04 | 1 << 3, 160, 24, 3),
]

TABLES = os.path.join("DirnexCore", "Sources", "DirnexCore", "Services")


def swift_table(name):
    """A table from the generated Swift files, as integers, a nested table as a list of rows."""
    for file in sorted(os.listdir(TABLES)):
        if not (file.startswith("WMA") and "Tables" in file):
            continue
        with open(os.path.join(TABLES, file)) as source:
            text = source.read()
        match = re.search(r"static let %s: \S+ = \[\n(.*?)\n    \]\n" % name, text, re.S)
        if match is None:
            continue
        number = r"0x[0-9A-Fa-f]+|\d+"
        body = match.group(1)
        if body.lstrip().startswith("["):
            return [[int(v, 0) for v in re.findall(number, row)] for row in re.findall(r"\[([^\]]*)\]", body)]
        return [int(v, 0) for v in re.findall(number, body)]
    raise KeyError(name)


def f32(value):
    """`value` rounded to single precision, as C's float arithmetic rounds each operation."""
    return struct.unpack("<f", struct.pack("<f", value))[0]


def floor_log2(value):
    return value.bit_length() - 1 if value >= 2 else 0


class Stream:
    """What a format decides, as docs/WINDOWS-MEDIA.md ▸ WMA ▸ Frames and blocks gives it: only what
    the minter needs to lay out the bits."""

    def __init__(self, version, rate, channels, bit_rate, flags, block_align):
        self.version, self.rate, self.channels, self.bit_rate = version, rate, channels, bit_rate
        self.flags, self.block_align = flags, block_align
        self.huffman = bool(flags & 1)
        assert flags & 2 and flags & 4, "the minter writes the reservoir and several block lengths"
        self.frame_bits = 9 if rate <= 16000 else 10 if rate <= 22050 or (version == 1 and rate <= 32000) else 11
        self.frame_length = length = 1 << self.frame_bits
        count = (flags >> 3 & 3) + 1 + (2 if bit_rate // channels >= 32000 else 0)
        self.count = min(count, self.frame_bits - 7) + 1
        rounded = rate
        if version == 2:
            rounded = next((r for r in (44100, 22050, 16000, 11025, 8000) if rate >= r), rate)
        per_sample = f32(f32(bit_rate) / f32(channels * rate))
        figure = f32(per_sample * 1.6) if channels == 2 else per_sample
        self.offset_bits = floor_log2(int(f32(per_sample * length) / 8.0 + 0.5)) + 2 + 3
        high, self.noise = f32(rate * 0.5), True
        if rounded == 44100:
            self.noise = figure < 0.61
            high = f32(high * 0.4)
        elif rounded == 22050:
            self.noise = figure < 1.16
            high = f32(high * (0.7 if figure >= 0.72 else 0.6))
        elif rounded == 16000:
            high = f32(high * (0.5 if per_sample > 0.5 else 0.3))
        elif rounded == 11025:
            high = f32(high * 0.7)
        elif rounded == 8000:
            self.noise = per_sample <= 0.75
            high = f32(high * (0.5 if per_sample <= 0.625 else 0.65))
        else:
            high = f32(high * (0.75 if per_sample >= 0.8 else 0.6 if per_sample >= 0.6 else 0.5))
        assert self.noise, "the minted files code high bands as noise"
        self.pair = 0 if rate >= 32000 and figure < 0.72 else 1 if rate >= 32000 and figure < 1.16 else 2
        self.first = 3 if version == 1 else 0
        critical = swift_table("criticalFrequencies")
        rows, sizes = [[0] * 25 for _ in range(5)], [0] * 5
        self.last, self.high_bands = [], []
        for number in range(self.count):
            block = length >> number
            widths, previous = [], 0
            table = None
            if version == 2 and self.frame_bits - 7 - number < 3:
                name = "exponentBands" + ("44100" if rate >= 44100 else "32000" if rate >= 32000 else "22050")
                table = swift_table(name)[self.frame_bits - 7 - number] if rate >= 22050 else None
            if table is not None:
                widths = table
            else:
                for frequency in critical:
                    if version == 1:
                        position = min(block, (block * 2 * frequency + rate // 2) // rate)
                        widths.append(position - previous)
                    else:
                        position = min(block, (block * 2 * frequency + rate * 2) // (4 * rate) * 4)
                        if position > previous:
                            widths.append(position - previous)
                    if position >= block:
                        break
                    previous = position
            # Version 1 writes every length's bands into the first row (▸ Frames and blocks).
            row = 0 if version == 1 else number
            rows[row][:len(widths)] = widths
            sizes[row] = len(widths)
            last = (length - length * 9 // 100) >> number
            start = int(f32(f32(f32(block * 2) * high) / rate) + 0.5)
            position, bands = 0, []
            for index in range(sizes[number]):
                band_start = max(position, start)
                position += rows[number][index]
                if min(position, last) > band_start:
                    bands.append(min(position, last) - band_start)
            self.last.append(last)
            self.high_bands.append(bands)
        self.bands = [width for row in rows for width in row]


class Codes:
    """The codes the minter writes, from the repository's tables."""

    def __init__(self, pair):
        self.scale = swift_table("scaleCode")
        coefficients = {}
        for table in range(6):
            coefficients[table] = swift_table(f"coefficientCode{table}")
        self.coefficients = [coefficients[2 * pair], coefficients[2 * pair + 1]]
        self.runs_and_levels = []
        for table in (2 * pair, 2 * pair + 1):
            entries = [None, None]
            for level, count in enumerate(swift_table(f"coefficientRuns{table}"), start=1):
                entries += [(run, level) for run in range(count)]
            self.runs_and_levels.append(entries)
        # The high-gain code: each symbol takes the next code at its length, in the table's order.
        self.high_gain, following = {}, 0
        for entry in swift_table("highGainCode"):
            symbol, size = entry >> 8, entry & 0xFF
            self.high_gain[symbol] = (following >> (32 - size)) | size << 24
            following += 1 << (32 - size)


class Minter:
    """Lays out a minted stream's frames bit by bit, then cuts them into packets."""

    def __init__(self, stream, seed):
        self.stream = stream
        self.random = random.Random(seed)
        self.codes = Codes(stream.pair)
        self.bits = []
        self.chunk = stream.block_align * 8 - 8 - stream.offset_bits
        self.has_exponents = [False] * stream.channels
        self.seen = set()

    def put(self, value, width):
        self.bits += [(int(value) >> shift) & 1 for shift in range(width - 1, -1, -1)]

    def code(self, packed):
        self.put(packed & 0xFFFFFF, packed >> 24)

    def align(self, frame_start):
        # Bytes are counted from the packet the frame starts in, its header included.
        chunk_start = frame_start // self.chunk * self.chunk
        while (8 + self.stream.offset_bits + len(self.bits) - chunk_start) % 8:
            self.bits.append(0)

    def plan(self, frames):
        """Each frame's block length numbers, filling it."""
        stream, plan = self.stream, []
        for index in range(frames):
            if index % 4 == 1:
                plan.append([0])
                continue
            left, blocks = stream.frame_length, []
            while left:
                number = self.random.choice([n for n in range(1, stream.count) if stream.frame_length >> n <= left])
                blocks.append(number)
                left -= stream.frame_length >> number
            plan.append(blocks)
        return plan

    def mint(self, frames):
        stream = self.stream
        plan = self.plan(frames)
        numbers = [n for blocks in plan for n in blocks]
        following = numbers[1:] + [0]
        previous = self.random.randrange(stream.count)
        spans, at, budget = [], 0, 4.0
        lowest, highest = self.chunk // 13 + 1, min(self.chunk // 2, (1 << stream.offset_bits) - 1)
        for blocks in plan:
            start = len(self.bits)
            reset = not spans or start // self.chunk != spans[-1][0] // self.chunk
            for _ in range(400):
                saved = list(self.has_exponents)
                for index, number in enumerate(blocks):
                    self.block(number, previous if index == 0 else blocks[index - 1], following[at + index],
                               reset and index == 0, start, budget)
                size = len(self.bits) - start
                if lowest <= size <= highest:
                    break
                budget = budget * 0.8 if size > highest else budget * 1.25 + 0.5
                del self.bits[start:]
                self.has_exponents = saved
            else:
                sys.exit("no frame of the right size")
            spans.append((start, len(self.bits)))
            at += len(blocks)
            previous = blocks[-1]
        return self.packets(spans), len(plan), sorted(self.seen)

    def block(self, number, previous, following, reset, frame_start, budget):
        stream, rng, codes = self.stream, self.random, self.codes
        width = floor_log2(stream.count - 1) + 1
        if reset:
            self.put(previous, width)
            self.put(number, width)
        self.put(following, width)
        channels = stream.channels
        mid_side = channels == 2 and rng.random() < 0.5
        if channels == 2:
            self.put(mid_side, 1)
        coded = [rng.random() < 0.8 for _ in range(channels)]
        if mid_side and rng.random() < 0.15:
            coded = [False, True]
        for flag in coded:
            self.put(flag, 1)
        if mid_side and coded == [False, True]:
            self.seen.add("mid/side, first not coded")
        if mid_side and coded == [True, False]:
            self.seen.add("mid/side, second not coded")
        if not any(coded):
            return

        gain = rng.choice([rng.randint(1, 14), rng.randint(15, 31), rng.randint(32, 39), rng.randint(40, 44)]
                          + [rng.randint(45, 100)] * 6 + [rng.randint(128, 140)])
        rest = gain - 1
        while rest >= 127:
            self.put(127, 7)
            rest -= 127
            self.seen.add("a second gain field")
        self.put(rest, 7)
        escape = 13 if gain < 15 else 12 if gain < 32 else 11 if gain < 40 else 10 if gain < 45 else 9
        self.seen.add(f"escapes of {escape} bits")

        counts = [stream.last[number] - stream.first] * channels
        bands = stream.high_bands[number]
        noise = [[False] * len(bands) for _ in range(channels)]
        for channel in range(channels):
            if coded[channel]:
                for index, band in enumerate(bands):
                    noise[channel][index] = rng.random() < 0.4
                    self.put(noise[channel][index], 1)
                    if noise[channel][index]:
                        counts[channel] -= band
        for channel in range(channels):
            level = None
            for index in range(len(bands)):
                if not (coded[channel] and noise[channel][index]):
                    continue
                if level is None:
                    level = rng.randint(30, 90)
                    self.put(level + 19, 7)
                    self.seen.add("a noise band")
                else:
                    step = max(-18, min(18, rng.randint(-12, 12), 100 - level), -19 - level)
                    level += step
                    self.code(codes.high_gain[step + 18])
                    self.seen.add("a noise band's gain step")

        needed = any(coded[c] and not self.has_exponents[c] for c in range(channels))
        send = number == 0 or needed or rng.random() < 0.5
        if number:
            self.put(send, 1)
            if not send:
                self.seen.add("exponents kept from another length")
        if send:
            for channel in range(channels):
                if coded[channel]:
                    self.exponents(number)
                    self.has_exponents[channel] = True

        for channel in range(channels):
            if coded[channel]:
                self.coefficients(1 if channel == 1 and mid_side else 0, counts[channel], escape, budget)
            if stream.version == 1 and channels >= 2:
                self.align(frame_start)

    def exponents(self, number):
        stream, rng = self.stream, self.random
        if not stream.huffman:
            for index in range(10):
                wide = index == 0 or index >= 8
                self.put(rng.randrange(8 if wide else 16), 3 if wide else 4)
            return
        length = stream.frame_length >> number
        bands = stream.bands[number * 25:]
        filled, band = 0, 0

        def fill():
            nonlocal filled, band
            width = bands[band] if band < len(bands) else 0
            band += 1
            filled += width or 4
            if width == 0:
                self.seen.add("an exponent band of no width")

        if stream.version == 1:
            step = rng.randint(20, 40)
            self.put(step - 10, 5)
            fill()
        else:
            step = 36
        while filled < length:
            change = max(-step, min(90 - step, rng.choice([0, 0, 0, 0, -1, 1, -3, 3, -5, 5])))
            step += change
            self.code(self.codes.scale[change + 60])
            fill()

    def coefficients(self, table, count, escape, budget):
        stream, rng = self.stream, self.random
        code, entries = self.codes.coefficients[table], self.codes.runs_and_levels[table]
        position = 0
        for _ in range(rng.randint(0, max(1, int(budget)))):
            if rng.random() < 0.15:
                level, run = rng.randint(1, 200), rng.randint(0, 30)
                if position + run >= count:
                    break
                self.code(code[0])
                self.put(level, escape)
                self.put(run, stream.frame_bits)
                self.seen.add("an escaped coefficient")
            else:
                symbol = rng.randrange(2, len(entries))
                run, _ = entries[symbol]
                if position + run >= count:
                    break
                self.code(code[symbol])
            self.put(rng.random() < 0.5, 1)
            position += run + 1
        if position < count:
            self.code(code[1])

    def packets(self, spans):
        """The bits cut into packets: each a superframe header, then its share of the frames."""
        stream, chunk = self.stream, self.chunk
        packets = []
        for number in range((len(self.bits) + chunk - 1) // chunk):
            low, high = number * chunk, (number + 1) * chunk
            running = [end for start, end in spans if start < low < end]
            offset = running[0] - low if running else 0
            whole = sum(1 for start, end in spans if low <= start and end <= high)
            # A packet with nothing held from before must finish a frame of its own (▸ Superframes):
            # only the last, which ends a frame begun before it, may finish none.
            assert (whole >= 1 or running) and whole <= 14 and offset < 1 << stream.offset_bits
            header = Minter.__new__(Minter)
            header.bits = []
            header.put(number & 15, 4)
            header.put(whole + 1, 4)
            header.put(offset, stream.offset_bits)
            bits = header.bits + self.bits[low:high]
            bits += [0] * (stream.block_align * 8 - len(bits))
            packets.append((bytes(int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits), 8)),
                            sum(1 for _, end in spans if end <= low)))
        return packets


def asf_file(stream, packets):
    """The packets in an ASF file of one sound stream, a packet to an object (▸ the ASF script)."""
    spec = importlib.util.spec_from_file_location(
        "generate_asf_fixtures", os.path.join(os.path.dirname(os.path.abspath(__file__)), "generate_asf_fixtures.py")
    )
    asf = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True  # no __pycache__ left in scripts/
    spec.loader.exec_module(asf)
    if stream.version == 1:
        extra = struct.pack("<HH", 0, stream.flags)
    else:
        extra = struct.pack("<IHI", 0, stream.flags, 0)
    wave = struct.pack("<HHIIHHH", 0x15F + stream.version, stream.channels, stream.rate, stream.bit_rate // 8,
                       stream.block_align, 16, len(extra)) + extra
    sound = asf.stream_properties(asf.AUDIO, 1, wave, asf.NO_CORRECTION)
    size, preroll = stream.block_align + 32, 0
    written = []
    for number, (data, frames_before) in enumerate(packets):
        time = preroll + frames_before * stream.frame_length * 1000 // stream.rate
        body = asf.payload(1, number & 0xFF, 0, asf.replicated(len(data), time), data, key=True)
        padding = size - 10 - len(body)
        written.append(struct.pack("<BBH", 0x10, asf.PROPERTY, padding) + struct.pack("<IH", time, 0)
                       + body + b"\0" * padding)
    data = asf.asf_object(asf.DATA, b"\0" * 16 + struct.pack("<QBB", len(written), 1, 1) + b"".join(written))
    played = (packets[-1][1] + 1) * stream.frame_length * 10_000_000 // stream.rate

    def header(file_size):
        properties = asf.asf_object(
            asf.FILE_PROPERTIES,
            b"\0" * 16 + struct.pack("<QQQQQQIIII", file_size, 0, len(written), played, played, preroll, 2,
                                     size, size, stream.bit_rate),
        )
        return asf.asf_object(asf.HEADER, struct.pack("<IBB", 2, 1, 2) + properties + sound)

    return header(len(header(0)) + len(data)) + data


def ffmpeg_decoding(path):
    """FFmpeg's samples of `path`, refusing any complaint from its decoder."""
    result = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-"],
                            check=True, capture_output=True)
    if result.stderr:
        sys.exit(f"FFmpeg complained about {path}: {result.stderr.decode()}")
    return result.stdout


def write_reference(name, decoded):
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    with open(os.path.join(OUT, name + ".f32.deflate"), "wb") as target:
        target.write(packer.compress(decoded) + packer.flush())


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, codec, rate, channels, bit_rate in FIXTURES:
        path = os.path.join(OUT, name + ".wma")
        run(["-f", "lavfi", "-i", SOURCE.format(rate=rate), "-ac", str(channels), "-c:a", codec,
             "-b:a", bit_rate, "-fflags", "+bitexact", "-flags:a", "+bitexact", path])
        decoded = ffmpeg_decoding(path)
        write_reference(name, decoded)
        print(name, os.path.getsize(path), len(decoded) // 4 // channels, "samples a channel")
    for name, version, rate, channels, bit_rate, flags, block_align, frames, seed in MINTED:
        stream = Stream(version, rate, channels, bit_rate, flags, block_align)
        path = os.path.join(OUT, name + ".wma")
        packets, frame_count, report = Minter(stream, seed).mint(frames)
        with open(path, "wb") as target:
            target.write(asf_file(stream, packets))
        decoded = ffmpeg_decoding(path)
        expected = (frame_count - 1) * stream.frame_length * channels * 4
        if len(decoded) != expected:
            sys.exit(f"{name}: FFmpeg gave {len(decoded)} bytes, not {expected}")
        write_reference(name, decoded)
        print(name, os.path.getsize(path), len(decoded) // 4 // channels, "samples a channel;", report)


if __name__ == "__main__":
    sys.exit(main())
