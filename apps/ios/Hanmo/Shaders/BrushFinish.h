// Shared with WebGL. All lighting is evaluated in the viewer's frame. The Blender
// bake holds albedo only, so reflections stay with the light as the brush turns.
float3 turnTool(float3 point, float4 q) {
    float3 v = 2.0 * cross(q.xyz, point);
    return point + q.w * v + cross(q.xyz, v);
}

#ifndef BRUSH_VERTEX
// Feather a magnified detail at an internal pane boundary in the existing
// depth pass. Both hosts composite the result as premultiplied colour.
float4 studioColor(float3 rgb, float edge) {
    return float4(rgb, 1.0) * (1.0 - smoothstep(0.90, 1.0, edge));
}

float2 brushAtlas(int part, float2 uv) {
    float2 band = part == 0 ? float2(0, 896) :
                  part == 1 ? float2(896, 896) : part == 2 ? float2(1792, 160) :
                  part == 4 ? float2(2008, 40) : float2(1952, 56);
    return (float2(0, band.x) + 4.0 + uv * float2(1016, band.y - 8.0)) / float2(1024, 2048);
}

// Front and back meet at the two sides. The scale is in circumferences, so the
// aspect of a photo stays the same on a slender shaft and a broad one.
float2 wrapPhoto(float2 local, float4 pattern) {
    float arc = 0.5 - 2.0 * abs(fract(0.5 - local.x) - 0.5);
    return float2(arc, (local.y - 0.26 - pattern.y) * 2.0 * pattern.z) / pattern.x + 0.5;
}

float speckle(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float cloud(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(speckle(i), speckle(i + float2(1,0)), f.x),
               mix(speckle(i + float2(0,1)), speckle(i + 1.0), f.x), f.y);
}

// The two narrow lights have a definite edge, softened by the roughness of the surface.
float windowLight(float at, float roughness) {
    return 1.0 - smoothstep(0.025, 0.025 + roughness, abs(at));
}

float grainWave(float phase) {
    return sin(phase) * (1.0 - smoothstep(1.4, 4.8, fwidth(phase)));
}

float3 brushFinish(int part, float3 n, float2 local, float3 base, int finish, float4 photo) {
    float key = max(0.0, dot(n, float3(-0.42, -0.56, 0.71)));
    float light = 0.38 + 0.51 * key + 0.20 * max(0.0, n.z);
    float a = n.y + 0.40 * n.z;
    float b = n.y - 1.45 * n.z;
    float fresnel = pow(1.0 - clamp(n.z, 0.0, 1.0), 3.0);
    float rim = 0.28 * fresnel;
    if (part == 0) {
        // Keep the fine relief along each lock below the pixel footprint.
        float strand = 6.2831853 * local.x;
        float fibre = sin(219.0 * strand + 1.4 * sin(7.0 * local.y + 3.0 * strand));
        float relief = fibre * (1.0 - smoothstep(1.3, 4.0, 219.0 * fwidth(strand)));
        float root = 1.0 - 0.46 * smoothstep(0.88, 1.0, local.y);
        return (base * (light + 0.045 * relief) + 0.12 * pow(key, 9.0) + 0.14 * fresnel) * root;
    }
    if (part == 1) {
        // Cylindrical coordinates shared by all finishes. Integral periods round
        // the shaft keep the back as continuous as the front.
        float theta = local.x * 6.2831853;
        float2 point = float2(cos(theta), sin(theta));
        float2 p = point * 1.85 + float2(4.3, 9.7) * local.y;
        float grain = dot(base, float3(0.3, 0.55, 0.15));
        float shine = 0.16 * windowLight(a, 0.23) + 0.12 * windowLight(b, 0.21);
        float3 body = base * light;
        if (finish == 1) {
            float wave = cloud(point * 4.0 + local.y * 1.7);
            float bands = sin(theta * 19.0 + wave * 7.0 + sin(local.y * 3.0));
            body = mix(float3(0.15, 0.041, 0.028), float3(0.64, 0.24, 0.12),
                       clamp(0.56 * wave + 0.13 * bands + 0.4 * grain, 0.0, 1.0)) * light;
            shine += 0.16 * windowLight(a, 0.08);
        } else if (finish == 2) {
            float mist = 0.53 * cloud(p) + 0.27 * cloud(p * 3.1) + 0.14 * cloud(p * 9.2) + 0.06 * cloud(p * 31.0);
            float vein = smoothstep(0.45, 0.78, mist);
            body = mix(float3(0.066, 0.33, 0.255), float3(0.82, 0.93, 0.81), mist + 0.20 * vein);
            body *= 0.47 + 0.56 * light;
            body += float3(0.05, 0.16, 0.12) * (1.0 - abs(n.z));
            shine = 0.30 * windowLight(a, 0.16) + 0.15 * windowLight(b, 0.12);
        } else if (finish == 3) {
            float2 cell = float2(102.0 * local.x, 102.0 * local.y);
            float2 i = floor(cell);
            float radius = 0.08 + 0.23 * speckle(i + 9.0);
            float edge = length(fract(cell) - 0.5) - radius;
            float flake = smoothstep(0.968, 0.99, speckle(i)) * (1.0 - smoothstep(-0.08, 0.1, edge));
            body = mix(float3(0.044, 0.040, 0.043), float3(1.0, 0.79, 0.38), flake) * light;
            shine = 0.24 * windowLight(a, 0.11) + 0.16 * windowLight(b, 0.09) + 0.06 * key;
        } else if (finish == 4) {
            float line = (cloud(float2(local.y * 360.0, 1.0)) - 0.5) * 0.09;
            body = float3(0.77, 0.79, 0.81) * (0.36 + 0.48 * key + 0.20 * sin(n.y * 6.2) + line);
            shine = 0.23 * windowLight(a, 0.44) + 0.52 * windowLight(b, 0.54);
        }
        return body * (1.0 - photo.a) + photo.rgb * light + shine * (1.0 - 0.42 * photo.a) + rim * 0.5;
    }
    // Light grazes the edge of a rounded binding before falling into the
    // recess. Keep the microstructure below the pixel footprint band-limited.
    float across = 6.2831853 * local.x;
    float2 grain = float2(sin(across), cos(across));
    float edge = smoothstep(0.02, 0.36, min(local.y, 1.0 - local.y));
    if (part == 2) {
        float polish = 0.12 * windowLight(a, 0.33) + 0.10 * windowLight(a, 0.095)
                     + 0.095 * windowLight(b, 0.19);
        return base * (light + 0.10 * cloud(grain * 14.0 + local.y)) + (polish + rim) * (0.36 + 0.64 * edge);
    }
    if (part == 4) {
        float silk = 0.052 * grainWave(133.0 * across + 11.0 * local.y);
        return base * (light + silk) * (0.72 + 0.28 * edge) + 0.07 * key;
    }
    if ((part == 5 && finish == 0) || ((part == 5 || part == 6) && (finish == 2 || finish == 4)))
        return float3(0.08, 0.13, 0.11) * light + 0.05 * key;
    if (part == 5 || part == 6) return float3(0.92, 0.74, 0.40) * light + 0.14 * key;
    // Slightly tarnished brass. The reflected softboxes are wider in the
    // buffing direction; the lip and the interior see less of the room.
    float wear = cloud(grain * 16.0 + local.y * 3.5);
    float lathe = grainWave(87.0 * local.y + wear);
    float roughness = 0.115 + 0.13 * wear + 0.022 * lathe;
    float spec = 0.50 * windowLight(a, roughness) + 0.38 * windowLight(b, 1.3 * roughness);
    float reflection = light + 0.09 * sin(n.y * 8.0) + 0.05 * lathe;
    float3 brass = mix(float3(0.81, 0.59, 0.31), base, 0.58);
    float3 highlight = mix(float3(1.0, 0.86, 0.66), float3(0.94, 0.94, 0.92), fresnel);
    return (brass * reflection + highlight * (spec + rim)) * (0.55 + 0.45 * edge);
}
#endif
