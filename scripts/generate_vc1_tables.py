#!/usr/bin/env python3
"""Generate the WMV3 decoder's tables from FFmpeg's copies of them.

Usage:
    for f in msmpeg4_vc1_data.c vc1_vlc_data.h vc1acdata.h vc1data.c wmv2data.c; do
        curl -fsSLO https://raw.githubusercontent.com/FFmpeg/FFmpeg/n9.1/libavcodec/$f
    done
    python3 -I scripts/generate_vc1_tables.py <folder holding the five> n9.1

VC-1's decoding process is written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md), and FFmpeg's
decoder is the oracle. FFmpeg licenses these files under the LGPL, so only their numbers come over
(NOTICE), as the WMA and DTS tables did:

- from `msmpeg4_vc1_data.c`: the I-picture coded block pattern code (ST 421 Table 168), the four DC
  differential codes (Tables 173 to 176), the three intra scans (Table 233 and the two after it) and
  the inter 8x8 scan (Table 236);
- from `vc1_vlc_data.h`: the eight AC coefficient codes (Tables 177 to 232, one in each set), and the
  P-picture codes: the four vector difference codes (Tables 246 to 249), the four P-picture coded
  block pattern codes (Tables 169 to 172), the transform type codes TTMB and TTBLK (Tables 54 to 56
  and 62 to 64), the 4x4 subblock pattern codes (Tables 65 to 67) and the Norm-6 tile code (Table 81);
- from `vc1acdata.h`: each set's run and level for an index, the first index that ends a block, and
  the four delta tables the escapes use;
- from `vc1data.c`: PQINDEX's picture quantizer for the implicit quantizer (Table 36), which transform
  type each TTBLK symbol stands for, and the inter 4x4 scan (Table 239);
- from `wmv2data.c`: the inter 8x4 and 4x8 scans (Tables 237 and 238).

A code is written as two arrays, the codes and their lengths, a symbol each. The script stops unless
every code is prefix-free with no code longer than its length, unless the I-picture pattern, DC and
AC codes are complete (their lengths' Kraft sums are exactly 1, or 511/512 for the two mid-rate
sets, which leave one 9-bit code unused, and 8047/8192 for Norm-6, as Table 81 builds it), and unless
each scan is a permutation of its block's places starting at 0.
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
# FFmpeg's order of the eight coding sets (vc1data.h's CS_ enum), and ST 421's names for them.
# The two mid-rate sets leave one 9-bit code unused, as ST 421's Tables 205 and 212 do; every other
# code is complete.
MID_RATE = Fraction(511, 512)
SETS = ['highMotionIntra', 'highMotionInter', 'lowMotionIntra', 'lowMotionInter',
        'midRateIntra', 'midRateInter', 'highRateIntra', 'highRateInter']
# ST 421 Table 54's first eight rows, in order: each transform type and the parts of it that are
# coded, in FFmpeg's names. TTMB's symbols are Table 54's rows, a 16 added for the macroblock level,
# and TTBLK's symbols are written as the same numbers, so a type means the same from either.
TYPES = ['TT_8X8', 'TT_8X4_BOTTOM', 'TT_8X4_TOP', 'TT_8X4', 'TT_4X8_RIGHT', 'TT_4X8_LEFT', 'TT_4X8',
         'TT_4X4']
# Table 81 composes a first code that leaves 00001111 unused, a three-set-bit tile in five bits
# after one escape (20 of the 32 values used), and the first code again after the other escape.
NORM6 = Fraction(8047, 8192)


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


def groups(text):
    """The top-level brace groups of `text`, each as its own text."""
    out, depth, start = [], 0, 0
    for index, char in enumerate(text):
        if char == '{':
            if depth == 0:
                start = index + 1
            depth += 1
        elif char == '}':
            depth -= 1
            if depth == 0:
                out.append(text[start:index])
    return out


def pairs(text):
    values = [int(token, 0) for token in NUMBER.findall(text)]
    return list(zip(values[0::2], values[1::2]))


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


def code_arrays(name, entries, doc):
    return [
        swift_array(f'{name}Codes', 'UInt32', [f'0x{code:X}' for code, _ in entries],
                    doc + ['The codes, a symbol each; `' + name + 'Lengths` holds their lengths.']),
        swift_array(f'{name}Lengths', 'UInt8', [str(length) for _, length in entries],
                    [f'The length of each of `{name}Codes`.']),
    ]


def write(path, header, blocks):
    with open(os.path.join(OUT, path), 'w') as out:
        out.write(header + '\n' + '\n'.join(blocks) + '}\n')


def main():
    folder, tag = sys.argv[1], sys.argv[2]
    names = ['msmpeg4_vc1_data.c', 'vc1_vlc_data.h', 'vc1acdata.h', 'vc1data.c', 'wmv2data.c']
    sources, digests = {}, []
    for name in names:
        raw = open(os.path.join(folder, name), 'rb').read()
        sources[name] = raw.decode('latin-1')
        digests.append(f'//   {name}  SHA-256 {hashlib.sha256(raw).hexdigest()}')

    def header(contents):
        return '\n'.join([
            f'// Generated by scripts/generate_vc1_tables.py from FFmpeg {tag}\'s libavcodec',
            f'// ({contents}). Numbers only (NOTICE); do not edit.',
            *digests,
            '',
            'extension VC1Tables {',
        ])

    msmpeg4 = sources['msmpeg4_vc1_data.c']
    blocks = []

    pattern = pairs(body(msmpeg4, 'ff_msmp4_mb_i_table'))
    if len(pattern) != 64:
        sys.exit('the I-picture pattern code is not 64 symbols')
    check_code(pattern, 'the I-picture pattern code')
    blocks += code_arrays('intraPattern', pattern, [
        '`ff_msmp4_mb_i_table`: the I-picture CBPCY code (ST 421 Table 168), symbol the six-bit value.'])

    dc = [pairs(group) for table in groups(body(msmpeg4, 'ff_msmp4_dc_tables')) for group in groups(table)]
    if [len(code) for code in dc] != [120] * 4:
        sys.exit('the DC codes are not four of 120 symbols')
    dc_names = ['lowMotionLumaDC', 'lowMotionChromaDC', 'highMotionLumaDC', 'highMotionChromaDC']
    dc_tables = [173, 174, 175, 176]
    for code, name, table in zip(dc, dc_names, dc_tables):
        check_code(code, name)
        blocks += code_arrays(name, code, [
            f'`ff_msmp4_dc_tables`: ST 421 Table {table}, symbol the DC differential, 119 the escape.'])

    scans = groups(body(msmpeg4, 'ff_wmv1_scantable'))
    scan_names = ['', 'intraNormalScan', 'intraHorizontalScan', 'intraVerticalScan']
    for index in (1, 2, 3):
        values = [int(token, 0) for token in NUMBER.findall(scans[index])]
        if sorted(values) != list(range(64)) or values[0] != 0:
            sys.exit(f'scan {index} is not a permutation of 0 to 63 from 0')
        blocks.append(swift_array(scan_names[index], 'UInt8', [str(v) for v in values], [
            f'`ff_wmv1_scantable[{index}]`: where the coefficient at each place in the run lands, as',
            'row × 8 + column.']))

    quantizers = integers(sources['vc1data.c'], 'ff_vc1_pquant_table')[:32]
    blocks.append(swift_array('implicitQuantizer', 'UInt8', [str(v) for v in quantizers], [
        '`ff_vc1_pquant_table[0]`: PQUANT for each PQINDEX under the implicit quantizer (Table 36).']))
    small = blocks

    vlc = sources['vc1_vlc_data.h']
    sizes = integers(vlc, 'ff_vc1_ac_sizes')
    codes = [pairs(group) for group in groups(body(vlc, 'vc1_ac_tables'))]
    acdata = sources['vc1acdata.h']
    lasts = integers(acdata, 'vc1_last_decode_table')
    indexes = [pairs(group) for group in groups(body(acdata, 'vc1_index_decode_table'))]
    deltas = {name: [[int(t, 0) for t in NUMBER.findall(group)] for group in groups(body(acdata, name))]
              for name in ['vc1_delta_level_table', 'vc1_last_delta_level_table',
                           'vc1_delta_run_table', 'vc1_last_delta_run_table']}
    if len(sizes) != 8 or len(codes) != 8 or len(lasts) != 8 or len(indexes) != 8:
        sys.exit('the AC tables are not eight sets')
    write('VC1Tables.swift', header('the I-picture pattern, DC, scan and quantizer tables'), small)
    halves = [[0, 1, 2, 3], [4, 5, 6, 7]]
    for half, members in enumerate(halves):
        blocks = []
        for index in members:
            name = SETS[index]
            entries = codes[index][:sizes[index]]
            if len(entries) != sizes[index] or len(indexes[index]) < sizes[index] - 1:
                sys.exit(f'set {name} does not hold {sizes[index]} symbols')
            check_code(entries, name, MID_RATE if 'midRate' in name else 1)
            blocks += code_arrays(f'{name}AC', entries, [
                f'`vc1_ac_tables[{index}]`: the {name} AC code, symbol the index, the last the escape.'])
            runs_levels = indexes[index][:sizes[index] - 1]
            if any(level < 1 for _, level in runs_levels):
                sys.exit(f'set {name} decodes a level of 0')
            blocks.append(swift_array(f'{name}RunLevel', 'UInt16',
                                      [f'0x{run << 8 | level:04X}' for run, level in runs_levels], [
                                          f'`vc1_index_decode_table[{index}]`: each index\'s `run << 8 | level`;',
                                          f'an index from {lasts[index]} on ends the block.']))
            for table, label in [('vc1_delta_level_table', 'DeltaLevel'),
                                 ('vc1_last_delta_level_table', 'LastDeltaLevel'),
                                 ('vc1_delta_run_table', 'DeltaRun'),
                                 ('vc1_last_delta_run_table', 'LastDeltaRun')]:
                values = deltas[table][index]
                indexed = 'run' if 'level' in table else 'level'
                notes = [f'`{table}[{index}]`, indexed by {indexed}.']
                if 'run' in table:
                    # FFmpeg spells the level-0 entry -1 in a uint8_t array. No code decodes a
                    # level of 0 (checked above), so it is never read, and it is written as 0.
                    if any(v < 0 for v in values[1:]):
                        sys.exit(f'{table}[{index}] holds a negative delta past level 0')
                    values = [max(values[0], 0)] + values[1:]
                    notes.append('Level 0 never occurs; FFmpeg spells its entry -1.')
                if any(v < 0 for v in values):
                    sys.exit(f'{table}[{index}] holds a negative delta')
                blocks.append(swift_array(f'{name}{label}', 'UInt8', [str(v) for v in values], notes))
            fields = [('codes', 'ACCodes'), ('lengths', 'ACLengths'), ('runLevel', 'RunLevel'),
                      ('firstLast', None), ('deltaLevel', 'DeltaLevel'),
                      ('lastDeltaLevel', 'LastDeltaLevel'), ('deltaRun', 'DeltaRun'),
                      ('lastDeltaRun', 'LastDeltaRun')]
            arguments = ',\n'.join(
                f'        {field}: {lasts[index] if suffix is None else name + suffix}'
                for field, suffix in fields)
            blocks.append(f'    /// The {name} set\'s tables together.\n'
                          f'    static let {name} = VC1CodingSetTables(\n{arguments}\n    )\n')
        write(f'VC1CoefficientCodes{half}.swift',
              header(f'the AC coefficient sets {members[0]} to {members[-1]}'), blocks)
    write('VC1InterTables.swift', header('the P-picture codes and the inter scans'),
          inter_tables(sources))


def code_groups(source, name, count, size):
    """FFmpeg's `name_codes` and `name_bits`, `count` codes of `size` symbols, as (code, length)
    lists."""
    def values(suffix):
        text = body(source, name + suffix)
        parts = groups(text) if count > 1 else [text]
        return [[int(token, 0) for token in NUMBER.findall(part)] for part in parts]
    codes, lengths = values('_codes'), values('_bits')
    if len(codes) != count or len(lengths) != count or \
            any(len(c) != size or len(l) != size for c, l in zip(codes, lengths)):
        sys.exit(f'{name} is not {count} codes of {size} symbols')
    return [list(zip(c, l)) for c, l in zip(codes, lengths)]


def sparse_code_arrays(name, symbols, size, doc, total=Fraction(1)):
    """A code whose symbols are given as {symbol: (code, length)}, the rest of 0 to `size` - 1
    having none."""
    if len(symbols) != len(set(symbols)) or any(not 0 <= key < size for key in symbols):
        sys.exit(f'{name}\'s symbols are not distinct places below {size}')
    check_code(list(symbols.values()), name, total)
    entries = [symbols.get(key, (0, 0)) for key in range(size)]
    return code_arrays(name, entries, doc + ['A length of 0 is a symbol with no code.'])


def scan_array(name, values, places, doc):
    if sorted(values) != sorted(places) or values[0] != 0:
        sys.exit(f'{name} is not a permutation of its block\'s places from 0')
    return swift_array(name, 'UInt8', [str(v) for v in values], doc)


def inter_tables(sources):
    vlc, data = sources['vc1_vlc_data.h'], sources['vc1data.c']
    blocks = []
    for index, code in enumerate(code_groups(vlc, 'vc1_mv_diff', 4, 73)):
        check_code(code, f'vector difference code {index}')
        blocks += code_arrays(f'motionVector{index}', code, [
            f'`vc1_mv_diff_codes[{index}]`: ST 421 Table {246 + index}, symbol the index (Figure 50 adds 1).'])
    for index, code in enumerate(code_groups(vlc, 'vc1_cbpcy_p', 4, 64)):
        check_code(code, f'P-picture pattern code {index}')
        blocks += code_arrays(f'interPattern{index}', code, [
            f'`vc1_cbpcy_p_codes[{index}]`: the P-picture CBPCY code (ST 421 Table {169 + index}), symbol the',
            'six-bit value.'])
    rates = ['PQUANT up to 4', 'PQUANT 5 to 12', 'PQUANT 13 and up']
    for index, code in enumerate(code_groups(vlc, 'vc1_ttmb', 3, 16)):
        symbols = {row + (8 if row >= 8 else 0): entry for row, entry in enumerate(code)}
        blocks += sparse_code_arrays(f'macroblockTransform{index}', symbols, 24, [
            f'`vc1_ttmb_codes[{index}]`: TTMB for {rates[index]} (ST 421 Table {54 + index}), symbol the',
            'transform type (Table 54\'s row), plus 16 at the macroblock level.'])
    meanings = [re.findall(r'TT_\w+', group) for group in groups(body(data, 'ff_vc1_ttblk_to_tt'))]
    if len(meanings) != 3 or any(len(row) != 8 or not set(row) <= set(TYPES) for row in meanings):
        sys.exit('ff_vc1_ttblk_to_tt is not three rows of eight transform types')
    for index, code in enumerate(code_groups(vlc, 'vc1_ttblk', 3, 8)):
        symbols = {TYPES.index(meaning): entry for meaning, entry in zip(meanings[index], code)}
        blocks += sparse_code_arrays(f'blockTransform{index}', symbols, 8, [
            f'`vc1_ttblk_codes[{index}]` through `ff_vc1_ttblk_to_tt[{index}]`: TTBLK for {rates[index]}',
            f'(ST 421 Table {62 + index}), symbol the transform type as TTMB numbers it.'])
    for index, code in enumerate(code_groups(vlc, 'vc1_subblkpat', 3, 15)):
        symbols = {symbol + 1: entry for symbol, entry in enumerate(code)}
        blocks += sparse_code_arrays(f'subblockPattern{index}', symbols, 16, [
            f'`vc1_subblkpat_codes[{index}]`: SUBBLKPAT for {rates[index]} (ST 421 Table {65 + index}),',
            'symbol the pattern: 8 the top-left 4x4 block coded, 4 top-right, 2 bottom-left, 1 bottom-right.'])
    norm6 = code_groups(vlc, 'vc1_norm6', 1, 64)[0]
    check_code(norm6, 'the Norm-6 code', NORM6)
    blocks += code_arrays('normal6', norm6, [
        '`vc1_norm6_codes`: Table 81 as one code, symbol the tile\'s six bits, its first the lowest.'])

    msmpeg4, wmv2 = sources['msmpeg4_vc1_data.c'], sources['wmv2data.c']
    first = [int(token, 0) for token in NUMBER.findall(groups(body(msmpeg4, 'ff_wmv1_scantable'))[0])]
    places = {(8, 8): [], (8, 4): [], (4, 8): [], (4, 4): []}
    for width, height in places:
        places[(width, height)] = [row * 8 + column for row in range(height) for column in range(width)]
    blocks.append(scan_array('interScan8x8', first, places[(8, 8)], [
        '`ff_wmv1_scantable[0]`: ST 421 Table 236, where each coefficient of the run lands, as',
        'row × 8 + column.']))
    blocks.append(scan_array('interScan8x4', integers(wmv2, 'ff_wmv2_scantableA')[:32], places[(8, 4)], [
        '`ff_wmv2_scantableA`: ST 421 Table 237, eight wide and four high, as row × 8 + column.']))
    blocks.append(scan_array('interScan4x8', integers(wmv2, 'ff_wmv2_scantableB')[:32], places[(4, 8)], [
        '`ff_wmv2_scantableB`: ST 421 Table 238, four wide and eight high, as row × 8 + column.']))
    blocks.append(scan_array('interScan4x4', integers(data, 'ff_vc1_simple_progressive_4x4_zz'),
                             places[(4, 4)], [
        '`ff_vc1_simple_progressive_4x4_zz`: ST 421 Table 239, as row × 8 + column.']))
    return blocks



if __name__ == '__main__':
    main()
