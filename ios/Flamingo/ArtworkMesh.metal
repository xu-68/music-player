#include <metal_stdlib>
using namespace metal;

struct MeshUniforms {
    float time;
    float aspect;
    float2 padding;
    float4 color0;
    float4 color1;
    float4 color2;
    float4 color3;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut artworkMeshVertex(uint vid [[vertex_id]]) {
    const float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

static inline float orbWeight(float2 p, float2 center, float radius) {
    float2 d = p - center;
    float distSq = dot(d, d);
    return exp(-distSq / (radius * radius));
}

fragment float4 artworkMeshFragment(VertexOut in [[stage_in]],
                                    constant MeshUniforms &u [[buffer(0)]]) {
    float t = u.time * 0.19;
    float2 uv = in.uv;

    // Normalize aspect so color fields stay organically circular on tall Pro Max screens.
    float2 p = float2((uv.x - 0.5) * u.aspect, uv.y - 0.5);

    // Gentle organic domain warp reminiscent of Apple Music's liquid cover aura.
    float2 warp;
    warp.x = sin(p.y * 2.4 + t * 0.9) * 0.14 + cos(p.x * 1.9 - t * 0.65) * 0.11;
    warp.y = cos(p.x * 2.2 - t * 0.8) * 0.14 + sin(p.y * 1.7 + t * 0.72) * 0.11;
    float2 wp = p + warp;

    // 5 moving soft radial emitters across the 4 extracted artwork colors.
    float2 c0 = float2(sin(t * 0.71) * 0.36, -0.26 + cos(t * 0.53) * 0.22);
    float2 c1 = float2(cos(t * 0.61) * 0.34,  0.30 + sin(t * 0.47) * 0.24);
    float2 c2 = float2(-0.28 + sin(t * 0.43 + 1.4) * 0.30,  0.04 + cos(t * 0.67) * 0.28);
    float2 c3 = float2( 0.26 + cos(t * 0.57 + 2.1) * 0.28, -0.08 + sin(t * 0.39) * 0.26);
    float2 c4 = float2(sin(t * 0.33 + 3.2) * 0.22, -0.34 + cos(t * 0.41) * 0.14);

    float w0 = orbWeight(wp, c0, 0.72) * 1.15;
    float w1 = orbWeight(wp, c1, 0.84) * 1.10;
    float w2 = orbWeight(wp, c2, 0.76) * 1.05;
    float w3 = orbWeight(wp, c3, 0.78) * 0.95;
    float w4 = orbWeight(wp, c4, 0.64) * 0.55;

    float wSum = w0 + w1 + w2 + w3 + w4 + 0.18;
    float3 col = (u.color0.rgb * (w0 + w4) +
                  u.color1.rgb * (w1 + 0.18) +
                  u.color2.rgb * w2 +
                  u.color3.rgb * w3) / wSum;

    // Subtle vertical Apple Music depth: gently luminous near cover, deeper under controls.
    float verticalShade = mix(1.06, 0.74, smoothstep(0.05, 0.96, uv.y));
    col *= verticalShade;

    // Soft vignette to keep edges rich and readable.
    float vig = 1.0 - smoothstep(0.45, 1.35, length(p * float2(1.1, 0.9))) * 0.18;
    col *= vig;

    // Micro-dither to eliminate 8-bit OLED gradient banding.
    float noise = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453);
    col += (noise - 0.5) / 255.0;

    return float4(clamp(col, 0.0, 1.0), 1.0);
}
