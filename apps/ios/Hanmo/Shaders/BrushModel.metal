#include <metal_stdlib>
using namespace metal;
#include "BrushFinish.h"

struct BrushVertex {
    short4 position;
    char4 normal;
    half2 uv;
};

struct BrushUniforms {
    float4 frame;     // clip scale, optical centre, upright or on the tray
    float4 rotation;  // unit quaternion in camera coordinates
    float4 turn;      // strip cos, sin, shaft start, reciprocal circumference
    float4 optics;    // pivot, reciprocal camera distance, pane edge in eye space
    float4 pattern;   // scale, shift, aspect, has image
    float4 surface;   // finish, face width, previous finish, interpolation
    float4 previousPattern;
};

struct BrushPoint {
    float4 position [[position]];
    float3 normal [[centroid_perspective]];
    float2 uv [[centroid_perspective]];
    float along;
    float edge [[center_no_perspective]];
    int part [[flat]];
};

vertex BrushPoint brushModelVertex(uint id [[vertex_id]], const device BrushVertex *vertices [[buffer(0)]],
                                   constant BrushUniforms &u [[buffer(1)]]) {
    BrushVertex v = vertices[id];
    float3 p = float3(v.position.xyz) / float3(80, 1600, 1600);
    float3 eye = turnTool(float3(p.x - u.optics.x, p.yz), u.rotation);
    float2x2 strip(float2(u.turn.x, -u.turn.y), u.turn.yx);
    float2 at = strip * eye.yx;
    float w = 1.0 - eye.z * u.optics.y;
    float2 xy = u.frame.w == 0 ? float2(at.x * u.frame.x, u.frame.z * w - at.y * u.frame.y)
                               : float2(p.x * u.frame.x - 1.0, p.y * u.frame.y);
    float3 n = turnTool(float3(v.normal.xyz), u.rotation);
    return {float4(xy, 0.5 * w - eye.z / 2048.0, w), n, float2(v.uv), p.x, dot(eye.xy, u.optics.zw) / w, v.position.w};
}

fragment float4 brushModelFragment(BrushPoint p [[stage_in]], constant BrushUniforms &u [[buffer(1)]],
                                   texture2d<float> image [[texture(0)]], texture2d<float> atlas [[texture(1)]],
                                   texture2d<float> previous [[texture(3)]]) {
    constexpr sampler tile(filter::linear, mip_filter::linear, address::mirrored_repeat);
    constexpr sampler surface(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
    bool printed = u.pattern.w > 0;
    if ((u.frame.w > 0 && p.along < u.turn.z) || (printed && (p.part == 5 || p.part == 6))) discard_fragment();
    float2 local = p.part == 1 ? float2(p.uv.x, (p.along - u.turn.z) * u.turn.w) : p.uv;
    float4 photo = float4(0);
    if (p.part == 1 && printed) photo = image.sample(tile, wrapPhoto(local, u.pattern));
    float3 base = atlas.sample(surface, brushAtlas(p.part, p.uv)).rgb;
    float3 normal = normalize(p.normal);
    float3 result = brushFinish(p.part, normal, local, base, int(u.surface.x), photo);
    if (u.surface.w < 1 && (p.part == 1 || p.part >= 5)) {
        float4 old = float4(0);
        if (p.part == 1 && u.previousPattern.w > 0)
            old = previous.sample(tile, wrapPhoto(local, u.previousPattern));
        result = mix(brushFinish(p.part, normal, local, base, int(u.surface.z), old), result, u.surface.w);
    }
    return studioColor(result, p.edge);
}

// The seal uses the Blender mesh already used by SealStoneView. Its axis is Z,
// the cut face is at zero, and the carving begins two units above the foot.
struct StoneVertex { packed_float3 xyz; packed_float2 uv; };
struct StonePoint {
    float4 position [[position]];
    float3 stone;
    float2 uv;
    float3 view;
    float edge [[center_no_perspective]];
};

vertex StonePoint studioStoneVertex(uint id [[vertex_id]], const device StoneVertex *vertices [[buffer(0)]],
                                    constant BrushUniforms &u [[buffer(1)]]) {
    StoneVertex v = vertices[id];
    float3 p = v.xyz;
    float3 eye = turnTool(float3(1.34 - p.z, p.x, -p.y), u.rotation).yxz;
    float w = 1.0 - 0.13 * eye.z;
    float4 clip = float4(eye.x * u.frame.x, u.frame.z * w - eye.y * u.frame.y, 0.5 * w - eye.z * 0.20, w);
    if (u.frame.w == 1.0) {
        // Same orthographic camera as design/seal/render_art.py:seal_side.
        clip = float4((p.z + 0.03) / 1.43 - 1.0, p.y / 0.63, 0.5 + p.x * 0.4, 1.0);
    } else if (u.frame.w == 2.0) {
        clip = float4(float2(v.uv) * float2(2, -2) + float2(-1, 1), 0.5, 1);
    }
    return {clip, p, v.uv, eye, dot(eye.yx, u.optics.zw) / w};
}

static float3 stoneFinish(float z, float3 shade, float2 local, float3 base, int finish, float4 photo) {
    if (z >= 1.985 && finish == 0) return base;
    float3 decorated = brushFinish(1, shade, local, base, finish, photo);
    float detail = dot(base, float3(0.3, 0.55, 0.15));
    if (finish > 0 || photo.a > 0) decorated *= clamp(0.45 + detail, 0.3, 1.26);
    return decorated;
}

fragment float4 studioStoneFragment(StonePoint p [[stage_in]], constant BrushUniforms &u [[buffer(1)]],
                                    texture2d<float> image [[texture(0)]], texture2d<float> jade [[texture(1)]],
                                    texture2d<float> mask [[texture(2)]], texture2d<float> previous [[texture(3)]]) {
    constexpr sampler tile(filter::linear, mip_filter::linear, address::mirrored_repeat);
    constexpr sampler once(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float3 pos = p.stone;
    float3 base = jade.sample(once, p.uv).rgb;
    float width = u.surface.y;
    float3 n = normalize(cross(dfdx(p.view), dfdy(p.view)));
    if (n.z < 0) n = -n;
    bool preview = u.frame.w == 0.0;
    if (pos.z < 0.0001 && preview) {
        float2 at = pos.xy / float2(width, -1) + 0.5;
        float high = mask.sample(once, at).r;
        float edge = mask.sample(once, at + 0.002).r - high;
        return studioColor(mix(base * 0.46, float3(0.75, 0.16, 0.09), high) + 0.23 * edge, p.edge);
    }
    if (pos.z < 0.028) return studioColor(base, p.edge);
    // A continuous wrap around the bevels. Never print on the foot or the carved lion.
    float2 xy = pos.xy / float2(width, 1);
    float around = atan2(xy.x, -xy.y) / (2 * M_PI_F);
    float2 local = float2(0.25 - around, (2.0 - pos.z) / (2.0 + 2.0 * width));
    float4 photo = float4(0);
    if (u.pattern.w > 0 && pos.z < 1.98) photo = image.sample(tile, wrapPhoto(local, u.pattern));
    // The fine carved detail already carries Cycles lighting. A second faceted
    // highlight would make the decimated lion read as a set of flat triangles.
    float3 shade = preview && pos.z < 1.985 ? float3(n.y, n.x, n.z) : float3(0, 0, 1);
    float3 decorated = stoneFinish(pos.z, shade, local, base, int(u.surface.x), photo);
    if (u.surface.w < 1) {
        float4 old = float4(0);
        if (u.previousPattern.w > 0 && pos.z < 1.98)
            old = previous.sample(tile, wrapPhoto(local, u.previousPattern));
        decorated = mix(stoneFinish(pos.z, shade, local, base, int(u.surface.z), old), decorated, u.surface.w);
    }
    return studioColor(mix(base, decorated, smoothstep(0.028, 0.045, pos.z)), p.edge);
}
