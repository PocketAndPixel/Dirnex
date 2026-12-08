#include <metal_stdlib>
using namespace metal;

// One field of an interlaced picture made whole, the way FFmpeg's yadif does it (PLAN.md §M42 ▸
// Deinterlacing). The kept field's rows are copied. Each row the field leaves out is guessed from the
// rows above and below along the edge that fits them best, and the guess is held near the other field
// as it was around the field's moment, the average of the pictures either side, by as much as the
// picture moves there. Where nothing moves the other field's row comes back as it was; where things
// move the guess follows the kept field. Measured 2026-12-08 on a PAL MPEG-2 picture and its
// neighbours, as VideoToolbox decoded them, against FFmpeg's `yadif=1` given the same three pictures:
// every luma byte the same away from the edges, and 305 and 346 of 414 720 different within three
// columns of the sides or two rows of the top and bottom, where yadif reads past the edge its own way.

struct FieldParameters {
    // 0 when the field kept is the top one, its rows even; 1 for the bottom one.
    uint keptParity;
    // 1 for the later field of the picture, whose moment lies between it and the next picture.
    uint secondField;
    // How the plane's bytes are laid out: 1 a plane of one sample each, 2 interleaved Cb and Cr,
    // 0 packed 4:2:2 (`2vuy`: Cb Y Cr Y, so a luma byte's neighbour is 2 on and a chroma byte's 4).
    uint layout;
};

// How far along the row the same kind of sample comes again.
static inline int sampleStep(uint layout, uint x) {
    if (layout == 0) {
        return (x & 1) ? 2 : 4;
    }
    return int(layout);
}

// The sample at `x`, `y`, a step at a time back inside the row past either end.
static inline int at(texture2d<uint, access::read> plane, int x, int y, int width, int step) {
    while (x < 0) {
        x += step;
    }
    while (x >= width) {
        x -= step;
    }
    return int(plane.read(uint2(uint(x), uint(y))).r);
}

kernel void deinterlaceField(
    texture2d<uint, access::read> previous [[texture(0)]],
    texture2d<uint, access::read> current [[texture(1)]],
    texture2d<uint, access::read> following [[texture(2)]],
    texture2d<uint, access::write> output [[texture(3)]],
    constant FieldParameters &parameters [[buffer(0)]],
    uint2 position [[thread_position_in_grid]]
) {
    const int width = int(output.get_width());
    const int height = int(output.get_height());
    if (int(position.x) >= width || int(position.y) >= height) {
        return;
    }
    const int x = int(position.x);
    const int y = int(position.y);
    if ((uint(y) & 1) == parameters.keptParity) {
        output.write(uint4(current.read(position).r), position);
        return;
    }
    const int step = sampleStep(parameters.layout, position.x);
    const int up = y - 1 >= 0 ? y - 1 : y + 1;
    const int down = y + 1 < height ? y + 1 : y - 1;
    // The pictures either side of the field's moment: the first field's lies between the picture
    // before and this one, the second's between this one and the next.
    texture2d<uint, access::read> before = parameters.secondField ? current : previous;
    texture2d<uint, access::read> after = parameters.secondField ? following : current;
    const int c = at(current, x, up, width, step);
    const int e = at(current, x, down, width, step);
    const int beforeHere = at(before, x, y, width, step);
    const int afterHere = at(after, x, y, width, step);
    const int d = (beforeHere + afterHere) >> 1;

    // How much the picture moves here: the missing row across the field's moment, and the kept rows
    // since the picture before and until the next.
    const int across = abs(beforeHere - afterHere) >> 1;
    const int sincePrevious = (abs(at(previous, x, up, width, step) - c)
        + abs(at(previous, x, down, width, step) - e)) >> 1;
    const int untilNext = (abs(at(following, x, up, width, step) - c)
        + abs(at(following, x, down, width, step) - e)) >> 1;
    int allowance = max(across, max(sincePrevious, untilNext));

    // The rows above and below, read along whichever of five slopes matches them best.
    int best = abs(at(current, x - step, up, width, step) - at(current, x - step, down, width, step))
        + abs(c - e)
        + abs(at(current, x + step, up, width, step) - at(current, x + step, down, width, step)) - 1;
    int spatial = (c + e) >> 1;
    for (int side = -1; side <= 1; side += 2) {
        for (int reach = 1; reach <= 2; reach++) {
            const int j = side * reach * step;
            const int score = abs(at(current, x - step + j, up, width, step)
                    - at(current, x - step - j, down, width, step))
                + abs(at(current, x + j, up, width, step) - at(current, x - j, down, width, step))
                + abs(at(current, x + step + j, up, width, step)
                    - at(current, x + step - j, down, width, step));
            if (score >= best) {
                break;
            }
            best = score;
            spatial = (at(current, x + j, up, width, step) + at(current, x - j, down, width, step)) >> 1;
        }
    }

    // Where the other field's row sits outside both its neighbours and the rows two away, the two
    // fields disagree, which is combing: let the guess go as far as that.
    if (y >= 2 && y + 2 < height) {
        const int b = (at(before, x, y - 2, width, step) + at(after, x, y - 2, width, step)) >> 1;
        const int f = (at(before, x, y + 2, width, step) + at(after, x, y + 2, width, step)) >> 1;
        const int high = max(max(d - e, d - c), min(b - c, f - e));
        const int low = min(min(d - e, d - c), max(b - c, f - e));
        allowance = max(allowance, max(low, -high));
    }
    const int value = clamp(spatial, d - allowance, d + allowance);
    output.write(uint4(uint(clamp(value, 0, 255))), position);
}
