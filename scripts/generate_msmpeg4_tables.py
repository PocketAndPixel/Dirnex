#!/usr/bin/env python3
"""Generate MS-MPEG-4 v3's and WMV1's tables from FFmpeg's copy of them (docs/MSMPEG4-VIDEO.md ▸
Tables).

Usage:
    curl -fsSLO https://raw.githubusercontent.com/FFmpeg/FFmpeg/n9.1/libavcodec/msmpeg4data.c
    python3 -I scripts/generate_msmpeg4_tables.py <folder holding it> n9.1

The decoding process is written from docs/MSMPEG4-VIDEO.md, which describes FFmpeg's decoder in our
own words. FFmpeg licenses `msmpeg4data.c` under the LGPL, so only its numbers come over (NOTICE):

- the DC steps, `ff_old_ff_y_dc_scale_table` for luma and `ff_wmv1_c_dc_scale_table` for chroma,
  and WMV1's for luma, `ff_wmv1_y_dc_scale_table`;
- WMV1's inter-intra direction code, `ff_table_inter_intra`: a code and a length for each of 4;
- the P-picture macroblock code, `ff_table_mb_non_intra`: a code and a length for each symbol;
- the two vector codes, `ff_msmp4_mv_table0` and `1`, with their lengths: a symbol and a length for
  each entry, and no codes. Each entry's code comes from the lengths in the table's order: the first
  takes the code of all zeros at its length, and each next one the code after the one before, at its
  own length.

The block pattern, DC and coefficient codes are VC-1's (`scripts/generate_vc1_tables.py`), and the
scans MPEG-4's. The script stops unless every code is prefix-free with no code longer than its
length, and unless the macroblock, direction and vector codes are complete (their lengths' Kraft
sums are exactly 1), each vector code's entries are 1 100 different symbols, one of them the escape, 0, and
each DC step table is 32 entries with steps from 8 up.
"""

import hashlib
import os
import re
import sys
from fractions import Fraction

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'DirnexCore/Sources/VC1Video')
WIDTH = 100
NUMBER = re.compile(r'-?0x[0-9a-fA-F]+|-?\d+')


def body(source, name):
    """The text inside the braces of the array `name`, comments removed."""
    source = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', '', source, flags=re.S))
    match = re.search(r'\b' + re.escape(name) + r'\s*(\[[^\]]*\])+\s*=\s*\{', source)
    if not match:
        sys.exit(f'{name} is not in the file')
    start = end = match.end()
    depth = 1
    while depth:
        depth += {'{': 1, '}': -1}.get(source[end], 0)
        end += 1
    return source[start:end - 1]


def integers(source, name):
    return [int(token, 0) for token in NUMBER.findall(body(source, name))]


def vector_symbols(source, name):
    """The vector table's entries: `ESCAPE` is 0, and `E(x, y)` is x × 256 + y."""
    out = []
    for token in re.finditer(r'ESCAPE|E\(\s*(\d+)\s*,\s*(\d+)\s*\)', body(source, name)):
        if token.group(0) == 'ESCAPE':
            out.append(0)
        else:
            x, y = int(token.group(1)), int(token.group(2))
            if not (0 <= x < 64 and 0 <= y < 64):
                sys.exit(f'{name} holds a value past 6 bits')
            out.append(x << 8 | y)
    return out


def codes_from_lengths(lengths):
    """Each entry's code, the first all zeros and each next the one after the one before."""
    codes, next_code, longest = [], 0, max(lengths)
    for length in lengths:
        shift = longest - length
        if next_code & ((1 << shift) - 1):
            sys.exit('a length is shorter than the code before it allows')
        codes.append(next_code >> shift)
        next_code += 1 << shift
    return codes


def check_code(entries, name, total=Fraction(1)):
    """Stops unless the (code, length) pairs are prefix-free, fit their lengths and have the
    Kraft sum `total`: 1 for a complete code."""
    if any(code >> length for code, length in entries):
        sys.exit(f'a code of {name} is longer than its length')
    words = sorted(format(code, f'0{length}b') for code, length in entries)
    for shorter, longer in zip(words, words[1:]):
        if longer.startswith(shorter):
            sys.exit(f'{name} is not prefix-free')
    found = sum(Fraction(1, 2 ** length) for _, length in entries)
    if found != total:
        sys.exit(f'{name}\'s Kraft sum is {found}, not {total}')


def swift_array(name, swift_type, items, doc):
    lines, line = [], '       '
    for item in items:
        if len(line) + len(item) + 2 > WIDTH:
            lines.append(line.rstrip())
            line = '       '
        line += f' {item},'
    # SwiftFormat's `trailingCommas` takes the last comma away.
    lines.append(line.rstrip().removesuffix(','))
    text = ''.join(f'    /// {d}\n' for d in doc)
    text += f'    static let {name}: [{swift_type}] = [\n'
    text += '\n'.join(lines) + '\n'
    text += '    ]\n'
    return text


def main():
    folder, tag = sys.argv[1], sys.argv[2]
    raw = open(os.path.join(folder, 'msmpeg4data.c'), 'rb').read()
    source = raw.decode('latin-1')
    blocks, vectors = [], [[], []]

    for name, swift, part in [('ff_old_ff_y_dc_scale_table', 'lumaDCStep', 'luma'),
                              ('ff_wmv1_c_dc_scale_table', 'chromaDCStep', 'chroma'),
                              ('ff_wmv1_y_dc_scale_table', 'wmv1LumaDCStep', 'WMV1 luma')]:
        steps = integers(source, name)
        if len(steps) != 32 or steps[0] != 0 or min(steps[1:]) != 8:
            sys.exit(f'{name} is not 32 steps from 8 up')
        blocks.append(swift_array(swift, 'UInt8', [str(v) for v in steps], [
            f'`{name}`: the {part} DC step for each quantiser, 1 to 31.']))

    pairs = integers(source, 'ff_table_inter_intra')
    directions = list(zip(pairs[0::2], pairs[1::2]))
    if len(directions) != 4:
        sys.exit('the inter-intra direction code is not 4 symbols')
    check_code(directions, 'the inter-intra direction code')
    blocks.append(swift_array('interIntraCodes', 'UInt32', [f'0x{c:X}' for c, _ in directions], [
        '`ff_table_inter_intra`: WMV1\'s inter-intra direction code, symbol the direction, 0 to 3.',
        'Its lengths are `interIntraLengths`.']))
    blocks.append(swift_array('interIntraLengths', 'UInt8', [str(n) for _, n in directions], [
        'The length of each of `interIntraCodes`.']))

    pairs = integers(source, 'ff_table_mb_non_intra')
    macroblock = list(zip(pairs[0::2], pairs[1::2]))
    if len(macroblock) != 128:
        sys.exit('the P-picture macroblock code is not 128 symbols')
    check_code(macroblock, 'the P-picture macroblock code')
    blocks.append(swift_array('interMacroblockCodes', 'UInt32', [f'0x{c:X}' for c, _ in macroblock], [
        '`ff_table_mb_non_intra`: the P-picture macroblock code, symbol the value: bit 6 set for an',
        'inter macroblock, and the block pattern in bits 5 to 0. Its lengths are',
        '`interMacroblockLengths`.']))
    blocks.append(swift_array('interMacroblockLengths', 'UInt8', [str(n) for _, n in macroblock], [
        'The length of each of `interMacroblockCodes`.']))

    for index in (0, 1):
        symbols = vector_symbols(source, f'ff_msmp4_mv_table{index}')
        lengths = integers(source, f'ff_msmp4_mv_table{index}_lens')
        if len(symbols) != 1100 or len(lengths) != 1100:
            sys.exit(f'vector table {index} is not 1 100 entries')
        if symbols.count(0) != 1 or len(set(symbols)) != 1100:
            sys.exit(f'vector table {index} has no escape, or repeats a symbol')
        codes = codes_from_lengths(lengths)
        check_code(list(zip(codes, lengths)), f'vector code {index}')
        name = f'motionVector{index}'
        # Each vector code goes in a file of its own, under SwiftLint's file and type lengths.
        out = vectors[index]
        out.append(swift_array(f'{name}Symbols', 'UInt16', [str(s) for s in symbols], [
            f'`ff_msmp4_mv_table{index}`: each entry\'s x × 256 + y, both 0 to 63, and 0 the escape.',
            f'`{name}Codes` and `{name}Lengths` hold its code.']))
        out.append(swift_array(f'{name}Codes', 'UInt32', [f'0x{c:X}' for c in codes], [
            f'Each entry\'s code, from `ff_msmp4_mv_table{index}_lens` in order.']))
        out.append(swift_array(f'{name}Lengths', 'UInt8', [str(n) for n in lengths], [
            f'`ff_msmp4_mv_table{index}_lens`: the length of each of `{name}Codes`.']))

    def header(contents, opening):
        return '\n'.join([
            f'// Generated by scripts/generate_msmpeg4_tables.py from FFmpeg {tag}\'s libavcodec',
            f'// ({contents}). Numbers only (NOTICE); do not edit.',
            f'//   msmpeg4data.c  SHA-256 {hashlib.sha256(raw).hexdigest()}',
            '',
            *opening,
        ])

    files = [
        ('MSMPEG4Tables.swift', header(
            'MS-MPEG-4 v3\'s and WMV1\'s DC steps and macroblock codes',
            ['/// MS-MPEG-4 v3\'s and WMV1\'s tables beyond VC-1\'s (docs/MSMPEG4-VIDEO.md ▸ Tables).',
             'enum MSMPEG4Tables {']), blocks),
    ] + [
        (f'MSMPEG4VectorCode{index}.swift', header(
            f'MS-MPEG-4 v3\'s vector code {index}', ['extension MSMPEG4Tables {']), vectors[index])
        for index in (0, 1)
    ]
    for name, text, parts in files:
        path = os.path.join(OUT, name)
        with open(path, 'w') as out:
            out.write(text + '\n' + '\n'.join(parts) + '}\n')
        print(f'wrote {path}')


if __name__ == '__main__':
    main()
