#!/usr/bin/env python3
"""Generate the MPEG-4 video decoder's code tables from Android's PacketVideo decoder.

Usage:
    python3 -I scripts/generate_mpeg4_tables.py <dec/src folder> <tag>

The folder is AOSP's `frameworks/av` `media/module/codecs/m4v_h263/dec/src` at the given tag
(android-16.0.0_r1 for the first copy). Every file read carries PacketVideo's Apache 2.0 header, the
same licence as Dirnex, and NOTICE credits it. The numbers come over unchanged: the coefficient,
motion-vector, MCBPC and CBPY codes, the escape limits, the three scans, the DC scaler's reciprocals
and the two default matrices. Only their layout changes: a four-field entry is packed into one
`UInt32` and a two-field one into one `Int32`, as the comment above each array says. The file this
writes records the tag and each source file's SHA-256.
"""

import hashlib
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(ROOT, 'DirnexCore/Sources/MPEG4Video/MPEG4Tables.swift')
WIDTH = 100
NUMBER = re.compile(r'VLC_ERROR|-?\s*0x[0-9a-fA-F]+|-?\s*\d+')


def table(source, name):
    source = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', '', source, flags=re.S))
    match = re.search(r'\b' + re.escape(name) + r'\s*(\[[^\]]*\])+\s*=\s*\{', source)
    if not match:
        sys.exit(f'{name} is not in the file')
    start = end = match.end()
    depth = 1
    while depth:
        depth += {'{': 1, '}': -1}.get(source[end], 0)
        end += 1
    values = []
    for token in NUMBER.findall(source[start:end - 1]):
        token = token.replace(' ', '')
        values.append(-1 if token == 'VLC_ERROR' else int(token, 0))
    return values


def pairs(values):
    if len(values) % 2:
        sys.exit('a two-field table has an odd count')
    return [(values[i] << 8) | (values[i + 1] & 0xFF) for i in range(0, len(values), 2)]


def quads(values):
    if len(values) % 4:
        sys.exit('a four-field table has a count not divisible by four')
    packed = []
    for i in range(0, len(values), 4):
        run, level, last, length = values[i:i + 4]
        packed.append(run | level << 8 | last << 16 | length << 24)
    return packed


def swift_array(name, swift_type, values, doc, hexadecimal=False, access='static'):
    items = [f'0x{v:08X}' if hexadecimal else str(v) for v in values]
    lines, line = [], '       '
    for item in items:
        if len(line) + len(item) + 2 > WIDTH:
            lines.append(line.rstrip())
            line = '       '
        line += f' {item},'
    # SwiftFormat's `trailingCommas` takes the last comma away.
    lines.append(line.rstrip().removesuffix(','))
    text = ''.join(f'    /// {d}\n' for d in doc)
    text += f'    {access} let {name}: [{swift_type}] = [\n'
    text += '\n'.join(lines) + '\n'
    text += '    ]\n'
    return text


def main():
    folder, tag = sys.argv[1], sys.argv[2]
    names = ['vlc_tab.cpp', 'zigzag_tab.cpp', 'scaling_tab.cpp', 'vop.cpp']
    sources, digests = {}, []
    for name in names:
        raw = open(os.path.join(folder, name), 'rb').read()
        sources[name] = raw.decode('latin-1')
        digests.append(f'//   {name}  SHA-256 {hashlib.sha256(raw).hexdigest()}')

    vlc = sources['vlc_tab.cpp']
    blocks = []
    packed_pair = ['Each entry is `value << 8 | length`, so `>> 8` gives the value with its sign.']
    packed_quad = ['Each entry is `run | level << 8 | last << 16 | length << 24`; `length` leaves out',
                   'the sign bit.']
    for swift_name, c_name, count in [
        ('motionVector0', 'PV_TMNMVtab0', 14),
        ('motionVector1', 'PV_TMNMVtab1', 96),
        ('motionVector2', 'PV_TMNMVtab2', 124),
        ('mcbpcInter', 'PV_MCBPCtab', 256),
        ('mcbpcIntra', 'PV_MCBPCtabintra', 32),
        ('cbpy', 'PV_CBPYtab', 48),
    ]:
        values = pairs(table(vlc, c_name))
        if len(values) != count:
            sys.exit(f'{c_name} has {len(values)} entries, not {count}')
        blocks.append(swift_array(swift_name, 'Int32', values, [f'`{c_name}`. ' + packed_pair[0]]))
    for swift_name, c_name, count in [
        ('interCoefficients0', 'PV_DCT3Dtab0', 112), ('interCoefficients1', 'PV_DCT3Dtab1', 96),
        ('interCoefficients2', 'PV_DCT3Dtab2', 120), ('intraCoefficients0', 'PV_DCT3Dtab3', 112),
        ('intraCoefficients1', 'PV_DCT3Dtab4', 96), ('intraCoefficients2', 'PV_DCT3Dtab5', 120),
    ]:
        values = quads(table(vlc, c_name))
        if len(values) != count:
            sys.exit(f'{c_name} has {len(values)} entries, not {count}')
        doc = [f'`{c_name}`. ' + packed_quad[0], packed_quad[1]]
        blocks.append(swift_array(swift_name, 'UInt32', values, doc, hexadecimal=True))
    for swift_name, c_name, count in [
        ('intraMaxLevel', 'intra_max_level', 128), ('interMaxLevel', 'inter_max_level', 128),
        ('intraMaxRun0', 'intra_max_run0', 28), ('intraMaxRun1', 'intra_max_run1', 9),
        ('interMaxRun0', 'inter_max_run0', 13), ('interMaxRun1', 'inter_max_run1', 4),
    ]:
        values = table(vlc, c_name)
        if len(values) != count:
            sys.exit(f'{c_name} has {len(values)} entries, not {count}')
        doc = [f'`{c_name}`' + (', `last` 0 then `last` 1.' if count == 128 else '.')]
        blocks.append(swift_array(swift_name, 'Int32', values, doc))
    scans = table(sources['zigzag_tab.cpp'], 'zigzag_inv')
    if len(scans) != 192:
        sys.exit(f'zigzag_inv has {len(scans)} entries')
    # MS-MPEG-4 v3's decoder in VC1Video reads the scans too (docs/MSMPEG4-VIDEO.md ▸ Tables).
    blocks.append(swift_array('scans', 'Int32', scans, [
        '`zigzag_inv`: the zigzag scan, then the alternate vertical and alternate horizontal ones.'],
        access='package static'))
    scale = table(sources['scaling_tab.cpp'], 'scale')
    if len(scale) != 63:
        sys.exit(f'scale has {len(scale)} entries')
    blocks.append(swift_array('dcScalerReciprocal', 'Int32', scale, [
        '`scale`: about `(1 << 18) / n`, for dividing by the DC scaler.']))
    for swift_name, c_name in [('defaultIntraMatrix', 'mpeg_iqmat_def'),
                               ('defaultInterMatrix', 'mpeg_nqmat_def')]:
        values = table(sources['vop.cpp'], c_name)
        if len(values) != 64:
            sys.exit(f'{c_name} has {len(values)} entries')
        blocks.append(swift_array(swift_name, 'Int32', values, [f'`{c_name}`, in raster order.']))

    header = '\n'.join([
        '// Copyright (C) 1998-2009 PacketVideo',
        '//',
        '// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file',
        '// except in compliance with the License. You may obtain a copy of the License at',
        '// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed',
        '// to in writing, software distributed under the License is distributed on an "AS IS"',
        '// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.',
        '//',
        '// Generated by scripts/generate_mpeg4_tables.py from Android\'s MPEG-4 decoder',
        f'// (frameworks/av, media/module/codecs/m4v_h263/dec/src, tag {tag}). Changed: the',
        '// numbers are rewritten as Swift arrays and packed as each comment says. Do not edit.',
        *digests,
        '',
        '/// The decoder\'s fixed tables (NOTICE).',
        'package enum MPEG4Tables {',
    ])
    with open(OUTPUT, 'w') as out:
        out.write(header + '\n' + '\n'.join(blocks) + '}\n')


if __name__ == '__main__':
    main()
