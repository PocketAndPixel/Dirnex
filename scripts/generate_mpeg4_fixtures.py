#!/usr/bin/env python3
"""Writes the MPEG-4 Part 2 decoder's test fixtures (PLAN.md §M43 ▸ Slices 2 and 3).

Each fixture is a raw stream libavcodec's encoder wrote from one of FFmpeg's test patterns, and the
pictures FFmpeg's decoder makes of it, as raw 4:2:0 compressed with DEFLATE (no zlib header), which
`NSData.decompressed(using: .zlib)` reads. Run from the repository's root:

    python3 -I scripts/generate_mpeg4_fixtures.py

The pictures depend on the FFmpeg that writes them: 9.1 wrote the checked-in ones. The encoder
starts a video packet, with its resync marker, for each of its slice threads, so the thread count
is fixed rather than left to the machine's cores. `+aic` turns on AC prediction, which the encoder
otherwise never uses. A fixture writes no B-pictures unless its options say `-bf`; FFmpeg's decoder
gives those streams' pictures in showing order.
"""

import os
import subprocess
import sys
import tempfile
import zlib

OUT = os.path.join("DirnexCore", "Tests", "DirnexCoreTests", "Fixtures", "MPEG4")


def pan(width, height, step_x, step_y, source="testsrc2=s=640x480:r=25"):
    """A window of width × height moving step_x, step_y pixels a picture over a larger pattern."""
    return (
        f"{source},crop={width}:{height}:"
        f"x='mod(n*{step_x},iw-{width})':y='mod(n*{step_y},ih-{height})'"
    )


# An intra matrix and an inter one whose rows and columns differ, so a transposed load shows.
INTRA = ",".join(str(8 if i == 0 else 10 + (i // 8) * 3 + (i % 8)) for i in range(64))
INTER = ",".join(str(14 + (i // 8) + (i % 8) * 2) for i in range(64))

# Each fixture: the filter graph, how many pictures, the encoder's options, and its extra flags.
FIXTURES = {
    # H.263 quantisation at the lowest step, a size of no whole macroblocks, vectors past the edge.
    "lavc-h263-odd": (pan(50, 38, 3, 2), 12, ["-g", "6", "-q:v", "2"], ""),
    # Four vectors a macroblock, and a pan of 21 pixels a picture, so f_code is 2 or more.
    "lavc-4mv-fcode": (
        pan(80, 64, 21, 5),
        12,
        ["-g", "12", "-q:v", "7", "-mbd", "rd"],
        "+mv4",
    ),
    # MPEG quantisation with the default matrices.
    "lavc-mpeg-quant": (
        pan(64, 48, 4, 3), 12, ["-g", "12", "-q:v", "12", "-mpeg_quant", "1"], ""
    ),
    # MPEG quantisation with matrices of its own, at a step past 24.
    "lavc-mpeg-matrices": (
        pan(64, 48, 6, 1),
        12,
        [
            "-g", "12", "-q:v", "26", "-mpeg_quant", "1",
            "-intra_matrix", INTRA, "-inter_matrix", INTER,
        ],
        "",
    ),
    # Video packets of about 60 bytes, so resync markers and their headers.
    "lavc-resync": (pan(96, 64, 5, 2), 12, ["-g", "12", "-q:v", "5", "-ps", "60"], ""),
    # Rate control with adaptive quantisation, so the step changes within a picture, and a cut
    # to another pattern in the middle of the group, so predicted pictures carry intra macroblocks.
    "lavc-dquant-cut": (
        pan(96, 64, 3, 3) + "[a];" + pan(96, 64, 2, 1, "mandelbrot=s=640x480:r=25") + "[b];"
        "[a]trim=end_frame=6[c];[b]trim=end_frame=6,setpts=PTS-STARTPTS[d];[c][d]concat",
        12,
        [
            "-g", "100", "-sc_threshold", "1000000000", "-b:v", "40k",
            "-lumi_mask", "0.4", "-p_mask", "0.4", "-dark_mask", "0.4",
        ],
        "",
    ),
    # B-pictures over a turning pattern, so predicted macroblocks with four vectors and direct mode
    # scaling each, in a size of no whole macroblocks. Groups of 12 are open, so the B-pictures before
    # each key picture predict from the group before; 30 pictures cross a second.
    "lavc-bframes-4mv": (
        "testsrc2=s=640x480:r=25,rotate=a='t*0.6':ow=640:oh=480,crop=78:58:x=281:y=211",
        30,
        ["-bf", "2", "-g", "12", "-q:v", "6", "-mbd", "rd"],
        "+mv4",
    ),
    # B-pictures with MPEG quantisation and matrices of their own, at 23.976 pictures a second, and
    # rate control choosing each macroblock's step, so dbquant moves it within B-pictures.
    "lavc-bframes-matrices": (
        "mandelbrot=s=640x480:r=24000/1001,crop=96:64:x='240+n*5':y='200+n*3'",
        30,
        [
            "-bf", "2", "-g", "12", "-b:v", "20k", "-mpv_flags", "+qp_rd", "-mbd", "rd",
            "-lumi_mask", "0.3", "-mpeg_quant", "1", "-intra_matrix", INTRA, "-inter_matrix", INTER,
        ],
        "",
    ),
    # B-pictures in video packets of about 40 bytes over a still background, so packets that end
    # before macroblocks the future reference skipped, at 10 pictures a second across three seconds.
    "lavc-bframes-resync": (
        "testsrc2=s=640x480:r=10,crop=96:64:x=400:y=60",
        30,
        ["-bf", "2", "-g", "12", "-q:v", "4", "-mpeg_quant", "1", "-ps", "40"],
        "",
    ),
    # Intra pictures only, under rate control with adaptive quantisation, so neighbouring intra
    # macroblocks differ in step and AC prediction has to rescale what it borrows.
    "lavc-intra-dquant": (
        "mandelbrot=s=640x480:r=25,crop=96:64:x='240+n*7':y='200+n*5'",
        8,
        ["-g", "1", "-b:v", "30k", "-lumi_mask", "0.5", "-dark_mask", "0.5"],
        "",
    ),
}


def run(arguments):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *arguments], check=True)


def main():
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        for name, (graph, count, options, flags) in FIXTURES.items():
            stream = os.path.join(OUT, name + ".m4v")
            run([
                "-f", "lavfi", "-i", graph, "-frames:v", str(count), "-pix_fmt", "yuv420p",
                "-c:v", "mpeg4", *([] if "-bf" in options else ["-bf", "0"]), "-threads", "2",
                *options,
                "-flags", "+bitexact+aic" + flags, "-fflags", "+bitexact", "-f", "m4v", stream,
            ])
            pictures = os.path.join(scratch, name + ".yuv")
            run([
                "-f", "m4v", "-i", stream, "-fps_mode", "passthrough",
                "-f", "rawvideo", "-pix_fmt", "yuv420p", pictures,
            ])
            with open(pictures, "rb") as source:
                raw = source.read()
            packer = zlib.compressobj(9, zlib.DEFLATED, -15)
            with open(os.path.join(OUT, name + ".yuv.deflate"), "wb") as target:
                target.write(packer.compress(raw) + packer.flush())
            print(name, os.path.getsize(stream), len(raw))


if __name__ == "__main__":
    sys.exit(main())
