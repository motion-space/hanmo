#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// SwiftUI colour effects for the desk: walnut boards and the wool felt under the paper.

static float shash(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static float snoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(shash(i), shash(i + float2(1, 0)), u.x),
               mix(shash(i + float2(0, 1)), shash(i + float2(1, 1)), u.x), u.y);
}

static float sfbm(float2 p) {
    float a = 0.5, s = 0.0;
    for (int i = 0; i < 4; i++) {
        s += a * snoise(p);
        p = p * 2.07 + 13.1;
        a *= 0.5;
    }
    return s / 0.9375;
}

// Timber laid in boards along x: growth rings, fibre, pores, the odd knot, joints and a varnish sheen.
static float3 timber(float2 pos, float3 dark, float3 light, float plankH, float ringFreq, float knots) {
    float plank = floor(pos.y / plankH);
    float shift = shash(float2(plank, 3.0));
    // Boards are butted end to end at staggered joints.
    float boardL = plankH * 6.5;
    float bx = pos.x + shift * boardL;
    float board = floor(bx / boardL);
    float id = shash(float2(plank * 7.0 + 1.0, board));

    float2 q = float2(pos.x * 0.0035 + id * 20.0, pos.y * 0.03 + id * 9.0);
    float warp = sfbm(float2(q.x * 0.8, q.y * 0.35)) * 3.2;

    // A knot bends the grain around itself.
    float2 cell = float2(floor(bx / 760.0), plank);
    float kh = shash(cell + 17.0);
    float2 kc = float2((cell.x + 0.25 + 0.5 * shash(cell + 5.0)) * 760.0, (plank + 0.3 + 0.4 * shash(cell + 9.0)) * plankH);
    float2 kd = (float2(bx, pos.y) - kc) / float2(46.0, 15.0);
    float kr = length(kd);
    float knot = step(1.0 - knots, kh) * exp(-kr * kr * 0.55);
    float phase = (q.y + warp) * ringFreq + knot * (6.0 - kr * 3.0);

    float rings = 0.5 + 0.5 * sin(phase);
    rings = mix(rings, rings * rings, 0.5);
    float fibre = snoise(float2(pos.x * 0.045, pos.y * 2.3 + id * 50.0));
    float fine = snoise(float2(pos.x * 0.3, pos.y * 5.0));
    float tone = 0.55 * rings + 0.3 * fibre + 0.15 * fine;
    float3 c = mix(dark, light, tone) * (0.86 + 0.28 * id);

    // Open pores: short dark dashes along the grain.
    float pore = snoise(float2(pos.x * 0.11, pos.y * 3.4 + 40.0)) * snoise(float2(pos.x * 0.6, pos.y * 1.1));
    c *= 1.0 - 0.3 * smoothstep(0.42, 0.62, pore) * (0.4 + 0.6 * rings);
    // Rays that catch the light across the grain.
    c += light * 0.1 * smoothstep(0.72, 0.9, snoise(float2(pos.x * 0.02 + 9.0, pos.y * 0.5)));
    c = mix(c, dark * 0.45, knot * smoothstep(1.3, 0.2, kr) * 0.9);

    // Joints: a dark gap with the far edge just catching the light.
    float fy = fract(pos.y / plankH) * plankH;
    float seam = min(fy, plankH - fy);
    c *= 0.62 + 0.38 * smoothstep(0.0, 1.8, seam);
    c += light * 0.12 * (1.0 - smoothstep(0.0, 1.5, abs(fy - 2.6)));
    float fx = fract(bx / boardL) * boardL;
    c *= 0.7 + 0.3 * smoothstep(0.0, 1.5, min(fx, boardL - fx));
    return c;
}

// Carbonised bamboo, laminated in narrow strips.
static float3 bamboo(float2 pos, float3 dark, float3 light) {
    float stripH = 46.0;
    float strip = floor(pos.y / stripH);
    float id = shash(float2(strip, 11.0));
    float fy = fract(pos.y / stripH);
    float fibre = snoise(float2(pos.x * 0.012, pos.y * 3.6 + id * 30.0));
    float fine = snoise(float2(pos.x * 0.08, pos.y * 9.0));
    float3 c = mix(dark, light, 0.35 + 0.4 * fibre + 0.2 * fine) * (0.85 + 0.3 * id);
    // Each strip is very slightly crowned.
    c *= 0.93 + 0.1 * sin(fy * 3.14159);
    // Nodes.
    float nodeL = 430.0;
    float nx = fract((pos.x + id * nodeL) / nodeL) * nodeL;
    float wob = (snoise(float2(pos.y * 0.3, strip)) - 0.5) * 3.0;
    float nd = abs(nx - nodeL * 0.5 + wob);
    c *= 1.0 - 0.38 * (1.0 - smoothstep(0.5, 2.6, nd));
    c += light * 0.1 * (1.0 - smoothstep(2.0, 9.0, nd));
    // Dark flecks of the vascular bundles.
    c *= 1.0 - 0.22 * smoothstep(0.6, 0.78, snoise(float2(pos.x * 0.25, pos.y * 6.0 + 3.0)));
    float seam = min(fy, 1.0 - fy) * stripH;
    c *= 0.68 + 0.32 * smoothstep(0.0, 1.4, seam);
    return c;
}

// Honed slate.
static float3 slate(float2 pos, float3 dark, float3 light) {
    float2 q = pos * 0.004;
    float cloud = sfbm(q * 1.3 + sfbm(q * 2.0) * 1.5);
    float layer = sfbm(float2(pos.x * 0.002, pos.y * 0.02) + cloud);
    float3 c = mix(dark, light, 0.25 + 0.5 * cloud + 0.25 * layer);
    // Pale mineral veins.
    float v = abs(sfbm(q * 2.2 + 31.0) - 0.5);
    c += light * 0.35 * (1.0 - smoothstep(0.0, 0.012, v)) * smoothstep(0.35, 0.7, sfbm(q * 0.9 + 4.0));
    // Grit.
    float grit = shash(floor(pos * 1.5));
    c *= 0.94 + 0.1 * grit;
    c += 0.05 * step(0.992, grit);
    return c;
}

// A flat modern finish: matte laminate or lacquer, with only the faintest tooth.
static float3 solid(float2 pos, float3 base) {
    float tooth = shash(floor(pos * 2.0)) - 0.5;
    float drift = sfbm(pos * 0.0025) - 0.5;
    return base * (1.0 + 0.012 * tooth + 0.03 * drift);
}

// Trowelled micro-cement.
static float3 concrete(float2 pos, float3 dark, float3 light) {
    float2 q = pos * 0.0032;
    float cloud = sfbm(q + sfbm(q * 1.7 + 8.0) * 0.9);
    // Long, faint arcs left by the trowel.
    float sweep = sfbm(float2(length(pos - float2(-300.0, 1400.0)) * 0.018, atan2(pos.y - 1400.0, pos.x + 300.0) * 3.0));
    float3 c = mix(dark, light, 0.2 + 0.6 * cloud + 0.2 * sweep);
    float sand = shash(floor(pos * 1.8));
    c *= 0.96 + 0.07 * sand;
    // Pinholes.
    float hole = snoise(pos * 0.35) * snoise(pos * 0.09 + 40.0);
    c *= 1.0 - 0.35 * smoothstep(0.62, 0.7, hole);
    return c;
}

// kind: 0 timber, 1 bamboo, 2 stone, 3 flat colour, 4 concrete. p = board height, ring frequency, sheen, knots.
// A plain function, so the fragment shader at the end of this file can call it too: one made
// stitchable for SwiftUI is not linked into an ordinary pipeline.
static half4 deskTop(float2 pos, half4 color, float2 size, float kind, half4 darkC, half4 lightC, float4 p) {
    float3 dark = float3(darkC.rgb), light = float3(lightC.rgb);
    float3 c;
    if (kind < 0.5) {
        c = timber(pos, dark, light, p.x, p.y, p.w);
    } else if (kind < 1.5) {
        c = bamboo(pos, dark, light);
    } else if (kind < 2.5) {
        c = slate(pos, dark, light);
    } else if (kind < 3.5) {
        c = solid(pos, light);
    } else {
        c = concrete(pos, dark, light);
    }
    // Modern finishes are lit evenly; the old timber tops get the moody corners.
    float mood = kind > 2.5 ? 0.22 : 1.0;
    // Light from a window to the upper left: a broad sheen on the finish, falling away to the corners.
    float2 uv = pos / size;
    float band = (uv.x * 0.8 + uv.y * 0.6 - 0.32) / 0.42;
    float lum = dot(c, float3(0.3, 0.5, 0.2));
    c += p.z * exp(-band * band) * (0.035 + 0.5 * lum) * float3(1.0, 0.96, 0.9);
    float2 v = uv - 0.5;
    c *= 1.0 - 0.55 * mood * dot(v, v);
    c *= 1.0 + mood * (0.05 - 0.14 * uv.y);
    return half4(half3(c), 1.0h) * color.a;
}

[[ stitchable ]] half4 deskSurface(float2 pos, half4 color, float2 size, float kind, half4 darkC, half4 lightC, float4 p) {
    return deskTop(pos, color, size, kind, darkC, lightC, p);
}

static half4 wool(float2 pos, half4 color, float2 size, half4 felt) {
    float fine = shash(floor(pos * 2.0));
    float fibre = snoise(float2(pos.x * 0.9, pos.y * 0.22) + 5.0) * snoise(float2(pos.x * 0.2, pos.y * 0.8) + 11.0);
    float mottle = sfbm(pos * 0.012);
    // Stray hairs lying on the nap.
    float hairs = smoothstep(0.47, 0.5, 0.5 - abs(sfbm(pos * 0.05 + 3.0) - 0.5)) * smoothstep(0.55, 0.8, snoise(pos * 0.02 + 20.0));
    float3 base = float3(felt.rgb);
    float3 c = base * (0.84 + 0.13 * fine + 0.22 * fibre + 0.16 * (mottle - 0.5));
    c += base * 0.07 * hairs;
    // A soft, slightly worn edge.
    float2 e = min(pos, size - pos);
    c *= 0.9 + 0.1 * smoothstep(0.0, 14.0, min(e.x, e.y));
    float2 v = pos / size - 0.5;
    c *= 1.0 - 0.3 * dot(v, v);
    return half4(half3(c), 1.0h) * color.a;
}

// 托盘: how far `p`, measured from the middle of a box of half-size `b`, lies outside the box's
// rounded outline (inside it is negative). `r`: the radii of its corners, top left, top right,
// bottom right, bottom left.
static float trayOutline(float2 p, float2 b, float4 r) {
    float2 side = p.x > 0.0 ? r.yz : r.xw;      // this side's top and bottom corners
    // No rounder than the box is small: past that the two halves would not meet.
    float radius = min(p.y > 0.0 ? side.y : side.x, min(b.x, b.y));
    float2 q = abs(p) - b + radius;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - radius;
}

// How deep into a tray `p` lies, as `trayOutline` has it, where the well is not as sharp at the
// corners as the outline may be: `well` is how wide the rim is and the least radius the well is
// rounded for. Between the two outlines the rim is stretched to fill.
static float trayDepth(float2 p, float2 b, float4 r, float2 well) {
    float outer = trayOutline(p, b, r);
    if (outer >= 0.0) return outer;
    float inner = trayOutline(p, b - well.x, max(r, well.y) - well.x);
    if (inner <= 0.0) return inner - well.x;
    return well.x * outer / (inner - outer);
}

// 托盘: the light and shade of a tray's rim, and the shadow the tray throws, for a tray of any
// outline. `rim` is a render of a round tray read off along its radii (design/desk-tools/
// tray.py): across it is which way the rim faces, down it how far from the tray's outer edge,
// from `reach.x` outside it to `reach.y` inside. `well` is as `trayDepth` has it. `size` is the tray's, which lies `reach.x` in
// from the edges of the view this is drawn in.
[[ stitchable ]] half4 trayRim(float2 pos, half4 color, float2 size, float4 radii, float2 reach, float2 well, texture2d<half> rim) {
    constexpr sampler round(s_address::repeat, t_address::clamp_to_edge, filter::linear);
    float2 b = size * 0.5;
    float2 p = pos - reach.x - b;
    float d = trayDepth(p, b, radii, well);
    if (d > reach.x || d < -reach.y) return half4(0.0h);
    // Which way the edge nearest to here faces.
    float e = 0.75;
    float2 n = float2(trayDepth(p + float2(e, 0.0), b, radii, well) - trayDepth(p - float2(e, 0.0), b, radii, well),
                      trayDepth(p + float2(0.0, e), b, radii, well) - trayDepth(p - float2(0.0, e), b, radii, well));
    float turn = atan2(n.y, n.x) / 6.2831853;
    half4 c = rim.sample(round, float2(turn, (reach.x - d) / (reach.x + reach.y)));
    // Dies away into the floor, so nothing shows where the reading ends.
    c *= half(smoothstep(-reach.y, -reach.y + 8.0, d));
    // Past where a corner is round, one side's light would meet the next one's along a crease:
    // there the one goes over into the other, the wider the further in.
    float2 in_ = b - abs(p);
    float2 corner = p.x > 0.0 ? radii.yz : radii.xw;
    float past = min(in_.x, in_.y) - max(p.y > 0.0 ? corner.y : corner.x, well.y);
    // It begins before the round is quite at its middle, where every way the rim faces would meet.
    if (past > -14.0) {
        half4 across = rim.sample(round, float2(p.x > 0.0 ? 0.0 : 0.5, (reach.x + in_.x) / (reach.x + reach.y)))
                     * half(smoothstep(-reach.y, -reach.y + 8.0, -in_.x));
        half4 down = rim.sample(round, float2(p.y > 0.0 ? 0.25 : 0.75, (reach.x + in_.y) / (reach.x + reach.y)))
                   * half(smoothstep(-reach.y, -reach.y + 8.0, -in_.y));
        half4 both = mix(down, across, half(smoothstep(-12.0, 12.0, in_.y - in_.x)));
        c = mix(c, both, half(smoothstep(-14.0, 0.0, past)));
    }
    // The render's shadow has not quite died away where the reading ends, which on a pale desk
    // shows as an edge of its own: it is let down to nothing before that.
    c *= half(1.0 - smoothstep(reach.x * 0.15, reach.x * 0.95, d));
    // On the tray itself its shade is of the colour this is filled with; off it, a shadow is black.
    c.rgb += color.rgb * (c.a - c.rgb) * half(smoothstep(0.5, -0.5, d));
    return c * color.a;
}

// Where along a rendered side of `side` a point `x` along a side of `length` reads: the corners,
// `corner` long, as they are, and what is between them over and over, every other time the
// other way round, so that it meets itself and the far corner.
static float feltAlong(float x, float length, float side, float corner) {
    corner = min(corner, length * 0.5);
    if (x < corner) return x;
    if (x > length - corner) return side - (length - x);
    float between = side - 2.0 * corner;
    float run = length - 2.0 * corner;
    // An odd number of times, to end the right way round.
    float times = max(1.0, 2.0 * floor(run / between * 0.5 + 0.25) + 1.0);
    float v = (x - corner) / run * times;
    float k = floor(v);
    float f = v - k;
    if (fmod(k, 2.0) > 0.5) f = 1.0 - f;
    return corner + f * between;
}

// The felt's edge, laid round a mat of any size: `edge` is a render of a square mat `shape.y`
// a side with `shape.x` of desk around it (design/desk-tools/felt.py), its corners `shape.z`
// long. `size` is the mat's, which lies `shape.x` in from the edges of the view this is drawn in.
static half4 feltSquare(float2 pos, half4 color, float2 size, float3 shape, texture2d<half> edge) {
    constexpr sampler still(address::clamp_to_edge, filter::linear);
    float2 p = pos - shape.x;
    float2 q = float2(feltAlong(p.x, size.x, shape.y, shape.z), feltAlong(p.y, size.y, shape.y, shape.z));
    return edge.sample(still, (q + shape.x) / (shape.y + 2.0 * shape.x)) * color.a;
}

[[ stitchable ]] half4 feltEdge(float2 pos, half4 color, float2 size, float3 shape, texture2d<half> edge) {
    return feltSquare(pos, color, size, shape, edge);
}

// Where along a rendered side a point `x` reads on a side of `length` whose ends are rounded
// off, `r0` and `r1` of it: only what the render has between its corners, over and over, every
// other time the other way round, from where one round ends to where the other begins.
static float feltBetween(float x, float length, float r0, float r1, float side, float corner) {
    float between = side - 2.0 * corner;
    float run = max(1.0, length - r0 - r1);
    float times = max(1.0, 2.0 * floor(run / between * 0.5 + 0.25) + 1.0);
    float v = clamp((x - r0) / run, 0.0, 1.0) * times;
    float k = min(floor(v), times - 1.0);
    float f = v - k;
    if (fmod(k, 2.0) > 0.5) f = 1.0 - f;
    return corner + f * between;
}

// The felt's edge round a mat some of whose corners are cut round, `radii` of them (top left,
// top right, bottom right, bottom left; none where a corner is left square, which is then the
// render's own). The render's corners are square, so at a round one neither is used: each
// side's edge is carried on round the corner along the arc (the render read on past the side's
// end, the other way round, so that it meets itself), and half way round it gives way to the
// edge of the side it is turning into, which is lit as that side is.
static half4 feltRound(float2 pos, half4 color, float2 size, float3 shape, float4 radii, texture2d<half> edge) {
    constexpr sampler still(address::clamp_to_edge, filter::linear);
    float2 p = pos - shape.x;
    float side = shape.y, deep = shape.y * 0.5;
    float most = min(size.x, size.y) * 0.5;
    float corner = min(shape.z, most);
    bool right = p.x > size.x * 0.5, low = p.y > size.y * 0.5;
    // How far in from the nearer side each way.
    float2 e = float2(right ? size.x - p.x : p.x, low ? size.y - p.y : p.y);
    float4 rr = min(radii, most);
    // How much of a side each corner takes: its round, or the render's corner where it is square.
    float4 ends = float4(rr.x > 0.5 ? rr.x : corner, rr.y > 0.5 ? rr.y : corner, rr.z > 0.5 ? rr.z : corner, rr.w > 0.5 ? rr.w : corner);
    float r = low ? (right ? rr.z : rr.w) : (right ? rr.y : rr.x);
    float2 across = low ? float2(ends.w, ends.z) : float2(ends.x, ends.y);
    float2 down = right ? float2(ends.y, ends.z) : float2(ends.x, ends.w);
    float whole = side + 2.0 * shape.x;
    float2 a, b;
    float share;
    if (r <= 0.5 && e.x < corner && e.y < corner) {
        // A square corner: the render's, as it is.
        a = float2(right ? side - e.x : e.x, low ? side - e.y : e.y);
        b = a;
        share = 0.0;
    } else if (r > 0.5 && e.x < r && e.y < r) {
        // From the middle of the round out towards the corner.
        float2 v = float2(r - e.x, r - e.y);
        float depth = r - length(v);
        // 0 where the side across ends, a quarter turn where the side down does.
        float turn = atan2(v.x, v.y);
        float sa = r * turn, sb = r * (1.5707963 - turn);
        a = float2(right ? side - shape.z - sa : shape.z + sa, low ? side - depth : depth);
        b = float2(right ? side - depth : depth, low ? side - shape.z - sb : shape.z + sb);
        share = smoothstep(0.3, 0.7, turn / 1.5707963);
    } else {
        a = float2(feltBetween(p.x, size.x, across.x, across.y, side, shape.z), low ? side - min(e.y, deep) : min(e.y, deep));
        b = float2(right ? side - min(e.x, deep) : min(e.x, deep), feltBetween(p.y, size.y, down.x, down.y, side, shape.z));
        share = e.x < e.y ? 1.0 : 0.0;
    }
    half4 ca = edge.sample(still, (a + shape.x) / whole);
    half4 cb = edge.sample(still, (b + shape.x) / whole);
    return mix(ca, cb, half(share)) * color.a;
}

[[ stitchable ]] half4 feltEdgeRound(float2 pos, half4 color, float2 size, float3 shape, float4 radii, texture2d<half> edge) {
    return feltRound(pos, color, size, shape, radii, edge);
}

// The same, of a mat of which only a band is drawn, `down` from its top: what is there is as it
// is in the whole of it.
[[ stitchable ]] half4 feltEdgeBand(float2 pos, half4 color, float2 size, float3 shape, float4 radii, float down, texture2d<half> edge) {
    return feltRound(float2(pos.x, pos.y + down), color, size, shape, radii, edge);
}
[[ stitchable ]] half4 feltEdgeSquareBand(float2 pos, half4 color, float2 size, float3 shape, float down, texture2d<half> edge) {
    return feltSquare(float2(pos.x, pos.y + down), color, size, shape, edge);
}

// A grey picture in two colours: its darks `low`, its lights `high`. For a cloth woven of two
// yarns, whose picture says which yarn is where.
[[ stitchable ]] half4 duotone(float2 pos, half4 color, half4 low, half4 high) {
    return half4(mix(low.rgb, high.rgb, color.r), 1.0h) * color.a;
}

// 特效：光影. The picture of the light on the screen (white where the sun falls), turned by
// `move.x`, carried across and back as the sun goes over (`move.y`, a phase), and stirred as
// leaves are in wind of strength `move.w` (`move.z`, a phase). `shape.x` is how large it is
// drawn, `shape.y` how low the sun stands, which draws the shadows out, and `shape.z` is set for
// a window, which has a wall round it: past the picture's edge all is shade, where leaves go on.
// Where it is lit what is under it is multiplied by `lit`, the sun's colour; in the shade by
// `shade`, the sky's.
// `loop`, when not 0, is for a clip that plays round and round: `move.z` is then how far
// through the clip it is (0…1) and `loop` how far the wind's phase would run in the whole of it.

// The phase of a sway that goes `rate` times as fast as the wind: as it is, or in a clip the
// nearest that brings it round a whole number of times by the clip's end.
static float swayed(float rate, float t, float loop) {
    if (loop <= 0.0) return rate * t;
    return 6.2831853 * max(1.0, round(rate * loop / 6.2831853)) * t;
}

// How bright the light's picture is at `pos`.
static float lightThere(float2 pos, float2 size, float4 move, float4 shape, float loop, texture2d<half> light) {
    constexpr sampler wall(address::clamp_to_edge, filter::linear);
    constexpr sampler leaves(address::mirrored_repeat, filter::linear);
    float2 p = (pos - size * 0.5) / max(size.x, size.y);
    float wind = move.w, t = move.z;
    // The whole stand sways a little.
    float turn = move.x + wind * 0.022 * sin(swayed(0.31, t, loop));
    float c = cos(turn), s = sin(turn);
    p = float2(c * p.x - s * p.y, s * p.x + c * p.y);
    p.y /= 1.0 + 1.5 * shape.y;
    // At its own size the picture is larger than the screen, to turn and move within it.
    p /= 1.35 * shape.x;
    p += float2(0.055 * sin(move.y), 0.02 * sin(move.y * 0.7 + 1.0));
    // Each leaf by itself: gusts go across, and the leaves flutter in them.
    float gust = 0.6 + 0.4 * sin(p.x * 5.0 + p.y * 3.0 - swayed(0.45, t, loop));
    p += wind * gust * 0.0085 * float2(sin(p.y * 23.0 + swayed(0.9, t, loop)) + 0.5 * sin(p.x * 47.0 + swayed(1.7, t, loop)),
                                       sin(p.x * 19.0 - swayed(0.7, t, loop)) + 0.5 * sin(p.y * 41.0 - swayed(1.4, t, loop)));
    float2 uv = p + 0.5;
    if (shape.z > 0.5) {
        float2 past = max(-uv, uv - 1.0);
        return mix(float(light.sample(wall, uv).r), 0.62, smoothstep(-0.05, 0.0, max(past.x, past.y)));
    }
    return float(light.sample(leaves, uv).r);
}

// What the shade laid on the desk multiplies it by, and how much brighter the sun on it is than
// the desk, for a light so bright (`g`) and so strong (`power`, 0…1).
// Keep the coefficients (0.84, 1.0, 0.5, 1.1) in sync with `DeskLight.lifts(power:)` in DeskObjects.swift.
static float3 lightShade(float g, float power, float3 lit, float3 shade) {
    float deep = max(1.0 - (1.0 - g) * (0.45 + 1.1 * power), 0.12);
    // A weak sun leaves the whole desk a little dimmer: without that the sunlit part is never
    // under the desk's own brightness, however low the light is set.
    deep *= mix(0.84, 1.0, clamp(power / 0.5, 0.0, 1.0));
    return deep * mix(shade, lit, smoothstep(0.4, 1.0, g));
}
static float3 lightGain(float g, float power, float3 lit) {
    float sunlit = clamp((g - 0.62) / 0.38, 0.0, 1.0);
    return 1.0 + 1.1 * power * sunlit * sunlit * lit;
}

[[ stitchable ]] half4 deskLight(float2 pos, half4 color, float2 size, float4 move, float4 shape, float loop, half4 lit, half4 shade, texture2d<half> light) {
    float g = lightThere(pos, size, move, shape, loop, light);
    // The desk is to come out times `k`: under one in the shade, and over it where a strong sun
    // is. shape.w is 0…1, how strong the light is, for the pass multiplied on the desk, which
    // takes it as far as its own brightness; and -(1 + that) for the pass that lifts the rest
    // (dodged on it, which is the desk times more than one: a multiply can only ever take light
    // away). A light too weak to lift anything needs only the first (`DeskLight.lifts`).
    bool lift = shape.w < 0.0;
    float power = lift ? -shape.w - 1.0 : shape.w;
    float3 k = lightShade(g, power, float3(lit.rgb), float3(shade.rgb)) * lightGain(g, power, float3(lit.rgb));
    if (lift) return half4(half3(1.0 - 1.0 / max(k, 1.0)), 1.0h) * color.a;
    return half4(half3(min(k, 1.0)), 1.0h) * color.a;
}

// 回放: a picture made up on the GPU a frame at a time, from pieces drawn beforehand.

struct ReplayV {
    float4 pos [[position]];
    float2 uv;
};

// A rectangle of the target: `at` is its origin and size, 0…1 from the top left.
vertex ReplayV replay_vert(uint vid [[vertex_id]], constant float4 &at [[buffer(0)]]) {
    float2 uv = float2(vid & 1, vid >> 1);
    float2 p = at.xy + uv * at.zw;
    ReplayV o;
    o.pos = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
    o.uv = uv;
    return o;
}

constexpr sampler replaySampler(address::clamp_to_edge, filter::linear);

fragment float4 replay_plain_frag(ReplayV in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
    return picture.sample(replaySampler, in.uv);
}

// The sheet with its edge and its shadow. Whatever is laid over a sheet, a colour of it comes out
// somewhere between what black does and what white does: the two are drawn once, and the sheet as
// it is now is put between them. `inner` is where the sheet lies in it (origin, size), and
// `inner.z` below 0 stands for a sheet that is not all there (a 斗方).
fragment float4 replay_sheet_frag(ReplayV in [[stage_in]], texture2d<float> sheet [[texture(0)]],
                                  texture2d<float> white [[texture(1)]], texture2d<float> black [[texture(2)]],
                                  constant float4 &inner [[buffer(0)]]) {
    float4 s = sheet.sample(replaySampler, (in.uv - inner.xy) / float2(abs(inner.z), inner.w));
    float3 ink = inner.z < 0.0 ? s.rgb / max(s.a, 0.004) : s.rgb;
    float4 w = white.sample(replaySampler, in.uv), k = black.sample(replaySampler, in.uv);
    return float4(k.rgb + (w.rgb - k.rgb) * ink, k.a);
}

struct ReplayLight {
    float4 size;    // the picture's width and height; how strong the light is
    float4 move;
    float4 shape;
    float4 lit;
    float4 shade;
};

// 光影 across the whole picture, as `deskLight` lays it: the shade first, then the sun.
fragment float4 replay_light_frag(ReplayV in [[stage_in]], texture2d<float> picture [[texture(0)]],
                                  texture2d<half> light [[texture(1)]], constant ReplayLight &u [[buffer(0)]]) {
    float g = lightThere(in.uv * u.size.xy, u.size.xy, u.move, u.shape, 0.0, light);
    float3 c = picture.sample(replaySampler, in.uv).rgb * lightShade(g, u.size.z, u.lit.rgb, u.shade.rgb);
    return float4(min(c * lightGain(g, u.size.z, u.lit.rgb), 1.0), 1.0);
}

[[ stitchable ]] half4 feltWool(float2 pos, half4 color, float2 size, half4 felt) {
    return wool(pos, color, size, felt);
}

// 泥金 swatch: swirled satin gold paste in a small dish, with suspended gold powder glints and
// curved meniscus light, matching how gold ink renders in Inkstone.metal and Paper.metal.
static float3 goldSwatchRamp(float tone) {
    float3 c = mix(float3(0.50f, 0.27f, 0.02f), float3(0.76f, 0.51f, 0.04f), smoothstep(0.0f, 0.36f, tone));
    c = mix(c, float3(0.89f, 0.69f, 0.09f), smoothstep(0.30f, 0.64f, tone));
    c = mix(c, float3(0.98f, 0.85f, 0.20f), smoothstep(0.58f, 0.92f, tone));
    return mix(c, float3(1.0f, 0.97f, 0.66f), smoothstep(0.90f, 1.30f, tone));
}

static float2 goldSwatchTwist(float2 p, float2 o, float turn, float rad) {
    float2 d = p - o;
    float a = turn * exp(-dot(d, d) / (rad * rad));
    float k = cos(a), q = sin(a);
    return o + float2(d.x * k - d.y * q, d.x * q + d.y * k);
}

static float2 goldSwatchWarp(float2 c) {
    float2 sc = c * 0.54f + float2(0.03f, -0.02f);
    float a = 2.8f * dot(sc, sc) - 3.0f * (1.0f - smoothstep(0.06f, 0.56f, length(sc - float2(0.03f, 0.02f))));
    float k = cos(a), q = sin(a);
    float2 p = float2(sc.x * k - sc.y * q, sc.x * q + sc.y * k);
    p = goldSwatchTwist(p, float2(-0.24f, 0.18f), -1.9f, 0.22f);
    p = goldSwatchTwist(p, float2(0.22f, -0.26f), 1.8f, 0.23f);
    p = goldSwatchTwist(p, float2(0.06f, 0.04f), 4.6f, 0.34f);
    p += (float2(snoise(sc * 3.0f + 3.0f), snoise(sc * 3.0f + 17.0f)) - 0.5f) * 0.14f;
    return p;
}

static half4 goldMud(float2 pos, half4 color, float2 size) {
    float2 uv = pos / max(size, float2(1.0f));
    float2 c = uv * 2.0f - 1.0f;
    float r = length(c);
    float2 e = r > 1e-4f ? c / r : float2(0.0f);
    float2 goldLight = float2(-0.6f, -0.8f);

    float2 p = goldSwatchWarp(c);
    float eps = 2.0f / max(size.x * 2.0f, 48.0f);
    float2 px = goldSwatchWarp(c + float2(eps, 0.0f)) - p;
    float2 py = goldSwatchWarp(c + float2(0.0f, eps)) - p;
    float tight = length(float2(abs(px.x) + abs(py.x), abs(px.y) + abs(py.y)));

    float broad = snoise(p * float2(2.3f, 4.2f) + 5.3f);
    float f = fract(broad * 2.5f + p.x * 0.8f);
    float fold = smoothstep(0.0f, 0.15f, f) * (1.0f - smoothstep(0.15f, 0.88f, f));
    float wh = smoothstep(0.35f, 0.75f, snoise(p * 2.7f + 71.0f)) * (1.0f - smoothstep(0.025f, 0.075f, tight));
    float fine = (snoise(p * float2(7.0f, 24.0f) + 11.0f) * 0.6f + snoise(p * float2(14.0f, 48.0f) + 37.0f) * 0.4f - 0.5f)
               * (1.0f - smoothstep(0.012f, 0.045f, tight));
    float silkX = (broad - 0.5f) * 1.15f + (fold - 0.35f) * 0.55f * wh;

    float climb = smoothstep(0.72f, 1.0f, r);
    float w1 = sin(length(c - float2(-0.10f, -0.08f)) * 13.0f - 0.9f) * exp(-r * 1.5f);
    float2 swell = e * (w1 * (1.0f - climb) * 0.075f);
    float2 lean = -swell - e * climb * climb * 0.48f;
    float2 lq = (c + lean * 0.8f - float2(-0.16f, -0.20f)) / 0.48f;
    float lamp = exp(-dot(lq, lq));

    float tone = 0.38f + 0.34f * lamp + 0.74f * dot(lean, goldLight)
               + max(silkX, -0.42f) * (0.50f + 0.25f * lamp)
               + fine * (0.13f + 0.12f * lamp);

    float grain = snoise(uv * 64.0f) * 0.6f + snoise(uv * 128.0f + float2(19.0f, 31.0f)) * 0.4f - 0.5f;
    float2 g = uv * 28.0f;
    float2 cell = floor(g), fuv = fract(g);
    float2 center = float2(0.22f + 0.56f * shash(cell + float2(5.0f, 11.0f)),
                           0.22f + 0.56f * shash(cell + float2(17.0f, 23.0f)));
    float fd = length(fuv - center);
    float spark = smoothstep(0.78f, 0.96f, shash(cell + float2(13.0f, 29.0f)))
                * exp(-fd * fd * 28.0f)
                * smoothstep(0.05f, 0.65f, lamp + dot(lean, goldLight) * 0.65f);
    tone += grain * (0.065f + 0.075f * lamp) + spark * 0.36f;

    float3 col = goldSwatchRamp(tone);

    float across = (r - 0.83f) / 0.052f;
    float lit = dot(e, normalize(float2(0.85f, 0.52f)));
    float window = (1.0f - smoothstep(0.1f, 1.0f, abs(across) + 0.85f * smoothstep(0.98f, 0.84f, lit)))
                 * smoothstep(0.82f, 0.94f, lit);
    float back = exp(-pow((r - 0.90f) / 0.030f, 2.0f))
               * smoothstep(0.48f, 0.92f, dot(e, normalize(float2(-0.84f, -0.54f))));
    col = mix(col, float3(1.0f, 0.985f, 0.85f), max(window * 0.80f, back * 0.44f));

    float rimShade = smoothstep(0.76f, 1.0f, r) * saturate(dot(e, normalize(float2(-0.52f, -0.85f))) * 1.2f);
    col *= float3(1.0f - 0.15f * rimShade, 1.0f - 0.24f * rimShade, 1.0f - 0.30f * rimShade);
    return half4(half3(saturate(col)), 1.0h) * color.a;
}

[[ stitchable ]] half4 goldInkSwatch(float2 pos, half4 color, float2 size) {
    return goldMud(pos, color, size);
}

// The same two surfaces drawn once into a picture, for systems without SwiftUI shader effects
// (before iOS 17). See SurfacePicture.swift.

struct SurfaceVertex {
    float4 position [[position]];
};

struct SurfaceUniforms {
    float2 size;
    float scale;
    float kind;
    float4 dark;
    float4 light;
    float4 p;
};

vertex SurfaceVertex surfaceVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    SurfaceVertex out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

fragment half4 deskSurfaceFragment(SurfaceVertex in [[stage_in]], constant SurfaceUniforms &u [[buffer(0)]]) {
    return deskTop(in.position.xy / u.scale, half4(1.0h), u.size, u.kind, half4(u.dark), half4(u.light), u.p);
}

fragment half4 feltWoolFragment(SurfaceVertex in [[stage_in]], constant SurfaceUniforms &u [[buffer(0)]]) {
    return wool(in.position.xy / u.scale, half4(1.0h), u.size, half4(u.light));
}

fragment half4 goldInkSwatchFragment(SurfaceVertex in [[stage_in]], constant SurfaceUniforms &u [[buffer(0)]]) {
    return goldMud(in.position.xy / u.scale, half4(1.0h), u.size);
}

/// What a bead of glass, a capsule of `size` lying `down` from the middle of `bounds`, shows at
/// `position`. Its middle is flat and shows what is under it; toward its rim it curves, and shows
/// what lies further in, drawn out, the blue a little further than the red. `ground` is how light
/// what the layer lies on is: it is what shows where one colour has left the ink and another not.
[[ stitchable ]] half4 beadLens(float2 position, SwiftUI::Layer layer, float4 bounds, float2 size, float down, float ground) {
    float2 half_ = size * 0.5;
    float r = min(half_.x, half_.y);
    float2 q = position - (bounds.xy + bounds.zw * 0.5 + float2(0, down));
    float2 n = q - clamp(q, r - half_, half_ - r);
    float len = length(n);
    float deep = r - len;
    if (deep <= 0 || len < 1e-3) return layer.sample(position);
    n /= len;
    // Wide at the ends, where the names come in, and narrow along the sides, clear of the one at rest.
    float along = size.x > size.y ? abs(n.x) : abs(n.y);
    float band = mix(10.0, 18.0, along * along);
    if (deep >= band) return layer.sample(position);
    // Two thirds of the band would draw what is at the rim out without end, and its colours with
    // it, and more would fold the letters over.
    float2 bend = n * (band * 0.54) * pow(1 - deep / band, 1.5);
    half4 green = layer.sample(position - bend);
    // A tinge of colour, not a rainbow.
    half4 red = mix(green, layer.sample(position - bend * 0.96), 0.45h);
    half4 blue = mix(green, layer.sample(position - bend * 1.04), 0.45h);
    half3 cover = half3(red.a, green.a, blue.a);
    half a = max3(cover.r, cover.g, cover.b);
    return half4(half3(red.r, green.g, blue.b) + (a - cover) * half(ground), a);
}

struct DialUniforms {
    float2 size;
    float2 beadSize;
    float scale;
    float total;
    float thickness;
    float position;
    float here;
    float fade;
    float ink;
    float ground;
    int count;
    int upright;
};

// `here` is how far along the names the capsule's middle is, and `ends` where each name's room ends.
static half4 dialNameSample(float2 p, constant DialUniforms &u, constant float *ends, texture2d<half> atlas) {
    if (p.x < 0.0f || p.x > u.size.x || p.y < 0.0f || p.y > u.size.y) return half4(0.0h);
    float alongT = (u.upright != 0) ? (p.y / u.size.y) : (p.x / u.size.x);
    float mask = min(clamp((alongT - 0.03f) / (u.fade - 0.03f), 0.0f, 1.0f),
                     clamp((0.97f - alongT) / (u.fade - 0.03f), 0.0f, 1.0f));
    if (mask <= 0.0f) return half4(0.0h);

    float2 d = p - u.size * 0.5f;
    // Upright, the names are turned 90° clockwise, read from the top down.
    float lx = (u.upright != 0) ? d.y : d.x;
    float ly = (u.upright != 0) ? -d.x : d.y;

    float totalW = u.total;
    float atlasX = lx + u.here;
    float atlasY = ly + u.thickness * 0.5f;
    if (atlasX <= 0.0f || atlasX >= totalW || atlasY <= 0.0f || atlasY >= u.thickness) return half4(0.0h);

    int idx = 0;
    while (idx < u.count - 1 && atlasX >= ends[idx]) idx++;
    float fade = 1.0f - 0.35f * min(1.0f, abs(float(idx) - u.position));

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    half glyph = atlas.sample(s, float2(atlasX / totalW, atlasY / u.thickness)).a;
    half a = glyph * half(fade * mask);
    return half4(half3(u.ink) * a, a);
}

/// Single-pass dial track: slides the pre-rasterized group names, fades them toward the capsule's
/// ends, and refracts + disperses them through the middle bead's rim with zero offscreen passes.
fragment half4 dialTrackFragment(SurfaceVertex in [[stage_in]], constant DialUniforms &u [[buffer(0)]],
                                 constant float *ends [[buffer(1)]],
                                 texture2d<half> atlas [[texture(0)]]) {
    float2 pos = in.position.xy / u.scale;
    float2 half_ = u.beadSize * 0.5f;
    float r = min(half_.x, half_.y);
    float2 q = pos - u.size * 0.5f;
    float2 n = q - clamp(q, r - half_, half_ - r);
    float len = length(n);
    float deep = r - len;
    if (deep <= 0.0f || len < 1e-3f) return dialNameSample(pos, u, ends, atlas);
    n /= len;
    float along = u.beadSize.x > u.beadSize.y ? abs(n.x) : abs(n.y);
    float band = mix(10.0f, 18.0f, along * along);
    if (deep >= band) return dialNameSample(pos, u, ends, atlas);
    float2 bend = n * (band * 0.54f) * pow(1.0f - deep / band, 1.5f);
    half4 green = dialNameSample(pos - bend, u, ends, atlas);
    half4 red = mix(green, dialNameSample(pos - bend * 0.96f, u, ends, atlas), 0.45h);
    half4 blue = mix(green, dialNameSample(pos - bend * 1.04f, u, ends, atlas), 0.45h);
    half3 cover = half3(red.a, green.a, blue.a);
    half a = max3(cover.r, cover.g, cover.b);
    return half4(half3(red.r, green.g, blue.b) + (a - cover) * half(u.ground), a);
}

// A tall casement of four panes, `half_` from its middle to its edges, seen lying aslant in the
// varnish. `soft` is how far its edges are spread.
static float casement(float2 p, float2 half_, float soft) {
    float2 q = float2(p.x + 0.42 * p.y, p.y);
    float2 in_ = smoothstep(-half_ - soft, -half_ + soft, q) * (1.0 - smoothstep(half_ - soft, half_ + soft, q));
    float2 bar = smoothstep(-5.0 - soft * 0.5, -5.0 + soft * 0.5, q) * (1.0 - smoothstep(5.0 - soft * 0.5, 5.0 + soft * 0.5, q));
    return in_.x * in_.y * (1.0 - 0.75 * bar.x) * (1.0 - 0.75 * bar.y);
}

static float swing(float2 p) { return (snoise(p) - 0.5) * 4.0; }

/// A photograph of a wood laid in tiles `tile` points wide over a top of `size`, in the room's
/// light, which falls from the upper left and dies away across it. The light brings the wood's
/// own colours up: white laid over them would grey the dark grain, as a film of dust does.
struct PhotographedWood {
    texture2d<float> picture;
    float2 size;
    float tile;

    float3 sample(float2 p) const {
        constexpr sampler tiled(address::repeat, filter::linear, mip_filter::linear);
        float3 a = picture.sample(tiled, p / tile).rgb;
        float far = length((p / size - float2(0.15, 0.0)) / 1.15) * 2.0;
        float b = far < 1.0 ? mix(0.70, 0.52, far) : mix(0.52, 0.34, min(far - 1.0, 1.0));
        // Soft light, as it is defined for pictures.
        float3 d = select(sqrt(a), ((16.0 * a - 12.0) * a + 4.0) * a, a <= 0.25);
        return b <= 0.5 ? a - (1.0 - 2.0 * b) * a * (1.0 - a) : a + (2.0 * b - 1.0) * (d - a);
    }
};

/// Gloss varnish over the wood in `layer`: the wood under it is deeper and richer, as when wet,
/// and the window it lies before is seen in it. The board is never quite flat, so the window's
/// edges wander; the grain stands a little proud, so they fray along it, and open pores give
/// nothing back. `side` is what the window is measured by, `gain` how strong it is.
static float3 varnish(float2 position, PhotographedWood layer, float2 size, float side, float gain) {
    const float3 weigh = float3(0.2126, 0.7152, 0.0722);
    float3 here = layer.sample(position);
    float l = dot(here, weigh);
    float up = dot(layer.sample(position - float2(0, 0.8)), weigh);
    float down = dot(layer.sample(position + float2(0, 0.8)), weigh);
    float left = dot(layer.sample(position - float2(1.2, 0)), weigh);
    float right = dot(layer.sample(position + float2(1.2, 0)), weigh);
    float far = 0.5 * (dot(layer.sample(position - float2(0, 4)), weigh) + dot(layer.sample(position + float2(0, 4)), weigh));
    float around = 0.2 * (up + down + left + right + far) + 0.03;
    float2 slope = clamp(float2(right - left, down - up) / around * 5.0, -3.0, 3.0);
    float pore = clamp((around - 0.03 - l) / around * 5.0, 0.0, 2.2);

    float2 p = position;
    float brushed = swing(p / float2(150, 4) + 31.0);
    float2 board = float2(swing(p / float2(300, 85)), swing(p / float2(300, 85) + 57.0));
    float2 peel = float2(swing(p / float2(22, 12) + 11.0), swing(p / float2(22, 12) + 83.0));
    float2 smooth_ = p + board * float2(7, 9) + peel * float2(1.6, 2.2);
    float2 rough = smooth_ + slope * float2(1.2, 3.0) + float2(brushed * 2.5, 0);

    float2 middle = float2(0.42 * size.x, 0.40 * side);
    float2 half_ = float2(0.36, 0.42) * side;
    float2 away = (p - float2(0.40 * size.x, 0.16 * side)) / (float2(0.55, 0.5) * side);
    float fall = exp(-dot(away, away));
    float glare = 0.6 * casement(rough - middle, half_, 14.0) * (0.25 + 0.75 * fall)
                + 0.4 * casement(smooth_ - middle, half_, 80.0) * (0.3 + 0.7 * fall)
                + 0.1 * fall;
    glare *= (1.0 - 0.22 * pore) * (1.0 + 0.06 * brushed);

    float3 wood = clamp(l + (here - l) * 1.12, 0.0, 1.0);
    wood = pow(wood, 1.1);
    float3 seen = wood + clamp(gain * glare, 0.0, 1.0) * float3(1.0, 0.95, 0.87) * (1.0 - wood);
    // The light fades so slowly that it would show in steps.
    seen += (shash(p * 3.0) - 0.5) / 255.0;
    return seen;
}

struct WoodUniforms {
    float2 size;
    float scale;
    float tile;
    float side;
    float gain;
};

fragment half4 varnishedWoodFragment(SurfaceVertex in [[stage_in]], constant WoodUniforms &u [[buffer(0)]],
                                     texture2d<float> picture [[texture(0)]]) {
    PhotographedWood wood = { picture, u.size, u.tile };
    return half4(half3(varnish(in.position.xy / u.scale, wood, u.size, u.side, u.gain)), 1.0h);
}

/// 金属: blasted aluminium, anodised in the colour `base`. It has no figure: what makes it metal
/// is that it gives the room back, spread so wide by the blasting that a window is no more than a
/// broad bank of light, and the dark side of the room a broad shade. Its grain is as fine as the
/// screen can show, and a grain here and there turns to the light and glints.
fragment half4 blastedMetalFragment(SurfaceVertex in [[stage_in]], constant SurfaceUniforms &u [[buffer(0)]]) {
    float2 p = in.position.xy / u.scale;
    float side = u.p.x;
    float2 at = p / u.size;
    float2 middle = float2(0.36 * u.size.x, 0.34 * side);
    float2 away = p - middle;
    // Leaning as the window's light does on varnish, with nothing left of its shape.
    away = float2(away.x + 0.42 * away.y, away.y) / (float2(0.40, 0.46) * side);
    float bank = exp(-dot(away, away));
    // A second, dimmer light from the far side of the room.
    float2 beyond = (at - float2(0.80, 0.90)) / float2(0.80, 0.17);
    float back = exp(-dot(beyond, beyond));
    float shade = smoothstep(0.05, 0.80, 0.3 * at.x + 0.7 * at.y);
    float lit = 0.98 + u.p.y * bank + 0.55 * u.p.y * back - 0.20 * shade;

    float2 dot_ = floor(in.position.xy);
    float grain = shash(dot_) + shash(dot_ + 71.0) - 1.0;
    float glint = smoothstep(0.985, 1.0, shash(dot_ + 193.0));
    float3 c = u.light.rgb * (lit + 0.055 * grain * (0.7 + 0.5 * bank) + glint * (0.03 + 0.10 * bank));
    // The light is a little warm, the shade a little cold.
    c *= mix(float3(0.985, 0.995, 1.012), float3(1.008, 1.0, 0.988), saturate(bank + 0.4 * back));
    // What comes back from the very surface has not been through the dye: the light is paler.
    c = mix(c, float3(dot(c, float3(0.2126, 0.7152, 0.0722))), 0.38 * saturate(bank + 0.5 * back));
    // The brightest of it nears white and does not reach it.
    c = select(c, 0.84 + 0.11 * (1.0 - exp(-(c - 0.84) / 0.11)), c > 0.84);
    return half4(half3(saturate(c)), 1.0h);
}

struct JadeUniforms {
    float2 size;
    float scale;
    /// How wide one tile of the stone's picture lies, and how wide the picture of the light.
    float tile;
    float side;
    float gain;
};

/// 玉: jade, polished. `stone` is a photograph of it and `gloss` a render of what its polish gives
/// back of a window (design/desk-jade). It is not opaque: light goes in, is scattered and comes
/// out again, so its figure hangs at more than one depth, and where it is in the shade it does
/// not turn grey but deeper in its own colour.
fragment half4 polishedJadeFragment(SurfaceVertex in [[stage_in]], constant JadeUniforms &u [[buffer(0)]],
                                    texture2d<float> stone [[texture(0)]], texture2d<float> gloss [[texture(1)]]) {
    constexpr sampler tiled(s_address::repeat, t_address::repeat, filter::linear, mip_filter::linear);
    constexpr sampler once(s_address::clamp_to_edge, t_address::clamp_to_edge, filter::linear);
    float2 p = in.position.xy / u.scale;
    float2 at = p / u.size;

    // What lies near the surface, and through it, blurred and a little aside, what lies deeper.
    float2 q = p / u.tile;
    float3 c = stone.sample(tiled, q).rgb;
    float3 under = stone.sample(tiled, q + float2(0.018, 0.026), bias(4.5)).rgb;
    c = mix(c, under, 0.20);

    // The room's light goes in from the upper left, and has less far to come out again there.
    float far = smoothstep(0.0, 1.15, length((at - float2(0.10, 0.0)) / float2(1.15, 1.05)));
    c = pow(c, float3(mix(0.90, 1.32, far))) * mix(1.02, 0.95, far);

    // The polish. Round the window the stone itself is lit up from within, in its own colour.
    float light = gloss.sample(once, p / u.side).r;
    light = saturate((light - 0.24) / 0.76);
    float glow = smoothstep(0.0, 0.55, light);
    c = mix(c, sqrt(saturate(c)) * float3(1.02, 1.0, 0.95), 0.30 * glow);
    c += u.gain * light * light * float3(1.0, 0.99, 0.955) * (1.0 - c);
    c += (shash(in.position.xy) - 0.5) / 220.0;
    return half4(half3(saturate(c)), 1.0h);
}
