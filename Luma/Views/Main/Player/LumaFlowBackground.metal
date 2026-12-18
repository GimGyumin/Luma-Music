// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Kyumin. Licensed under the Mozilla Public License 2.0.
//
// Luma Flow background — written for Luma.
// The layer layout, rotation periods, colour treatment and "warp after blur"
// order follow publicly described behaviour of the Music player (see
// docs/BACKGROUND_ENGINE.md and IMPLEMENTATION-PROVENANCE.md §2, which credit
// Lyricify Backgrounds, Apache-2.0, as the reference). The shader code and the
// warp field are Luma's own; no third-party code or mesh data is included.
//
// Pipeline:
//   1. flowCompose  — four rotating copies of the artwork at a small size.
//   2. MPSImageGaussianBlur (Apple framework).
//   3. flowWarp*    — a grid that slowly deforms the blurred image, then the
//                     colour treatment and dithering.

#include <metal_stdlib>
using namespace metal;

struct FlowVertexOut {
    float4 position [[position]];
    float2 uv;
    float height;        // 0 = top of the view, 1 = bottom
};

// One oversized triangle covers the viewport; no vertex buffer is needed.
vertex FlowVertexOut flowVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    FlowVertexOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    out.height = out.uv.y;
    return out;
}

// Must match `FlowUniforms` in LumaFlowRenderer.swift.
struct FlowUniforms {
    float time;          // motion clock, seconds
    float aspect;        // target width / height
    float pulse;         // 0…1, smoothed bass response
    float crossfade;     // 0 = previous artwork, 1 = current artwork
    float scrim;         // share of black mixed in last
    float satBoost;      // saturation before the clamp
    float satCut;        // saturation after the clamp
    float warp;          // strength of the grid deformation
    float overscan;      // composed size / view size
};

constant float kTau = 6.28318530718;

static float2 rotate(float2 p, float a) {
    float s = sin(a), c = cos(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// MARK: - Compose

// Coordinates are measured in the view's long side, origin at the centre, y
// down, so the layout is the same in portrait and landscape.
static float3 sampleLayers(texture2d<float> art, sampler s, float2 p, float t) {
    float base = kTau * t / 120.0;

    // Four copies at 125 / 80 / 50 / 25 % of the long side (the publicly
    // described fluid-gradient layout). The 125 % copy is the dominant layer
    // and always covers the view while it turns: its half side (0.625) is
    // larger than the view's half diagonal (≤ 0.56 in long-side units).
    // Mirrored, so the margin outside the view continues the artwork instead of
    // repeating its border pixels.
    constexpr sampler mirrored(address::mirrored_repeat, filter::linear);
    float3 colour = art.sample(mirrored, rotate(p, base) / 1.25 + 0.5).rgb;

    // Three smaller copies. The 80 % copy turns about its own centre, the 50 %
    // copy also circles the view with the dominant layer, and the 25 % copy
    // drifts the other way so a small accent patch keeps moving through.
    float2 centres[3] = { float2(-0.125, -0.075),
                          rotate(float2(0.35, -0.35), -base),
                          rotate(float2(-0.22, 0.28), base * 1.5) };
    float angles[3] = { kTau * t / 70.0, kTau * t / 90.0 + base, -kTau * t / 50.0 };
    float sizes[3] = { 0.80, 0.50, 0.25 };
    for (int i = 0; i < 3; i++) {
        float2 local = rotate(p - centres[i], angles[i]) / sizes[i] + 0.5;
        float2 edge = smoothstep(float2(0.0), float2(0.03), local)
                    * (1.0 - smoothstep(float2(0.97), float2(1.0), local));
        colour = mix(colour, art.sample(s, local).rgb, edge.x * edge.y);
    }
    return colour;
}

fragment float4 flowCompose(FlowVertexOut in [[stage_in]],
                            constant FlowUniforms &u [[buffer(0)]],
                            texture2d<float> current [[texture(0)]],
                            texture2d<float> previous [[texture(1)]]) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    // The blur repeats the target's last pixels outward, which left their colour
    // along the screen edges. The target is larger than the view for that reason.
    float2 p = (in.uv - 0.5) * float2(u.aspect, 1.0) / max(u.aspect, 1.0) * u.overscan;
    float3 colour = sampleLayers(current, s, p, u.time);
    if (u.crossfade < 1.0) {
        colour = mix(sampleLayers(previous, s, p, u.time), colour, u.crossfade);
    }
    return float4(colour, 1.0);
}

// MARK: - Warp and grade

// Grid resolution of the deformation; the vertex count is 6 · cells².
constant uint kCells = 28;

// A "pinch" gathers or spreads the picture around a point and twists it a
// little. Two sets of points are blended back and forth, which makes the
// colour fields stretch and fold like cloth.
struct Pinch { float2 centre; float radius; float pull; float twist; };

constant Pinch kShapeA[4] = {
    { float2(-0.18, -0.30), 0.34,  0.42,  0.9 },
    { float2( 0.20, -0.08), 0.30, -0.35, -0.7 },
    { float2(-0.10,  0.18), 0.36,  0.30, -1.0 },
    { float2( 0.16,  0.36), 0.28, -0.28,  0.8 },
};

constant Pinch kShapeB[4] = {
    { float2( 0.14, -0.34), 0.32, -0.30, -0.8 },
    { float2(-0.17, -0.02), 0.36,  0.40,  1.0 },
    { float2( 0.19,  0.14), 0.30, -0.34,  0.7 },
    { float2(-0.12,  0.34), 0.34,  0.36, -0.9 },
};

static float2 pinched(float2 p, constant Pinch *shape) {
    float2 offset = float2(0.0);
    for (int i = 0; i < 4; i++) {
        float2 d = p - shape[i].centre;
        float fall = exp(-dot(d, d) / (shape[i].radius * shape[i].radius));
        offset += fall * (d * shape[i].pull + (rotate(d, shape[i].twist) - d) * 0.6);
    }
    return offset;
}

vertex FlowVertexOut flowWarpVertex(uint vid [[vertex_id]],
                                    constant FlowUniforms &u [[buffer(0)]]) {
    const float2 corners[6] = { float2(0, 0), float2(1, 0), float2(0, 1),
                                float2(1, 0), float2(1, 1), float2(0, 1) };
    uint cell = vid / 6;
    float2 grid = (float2(cell % kCells, cell / kCells) + corners[vid % 6]) / float(kCells);

    FlowVertexOut out;
    out.position = float4(grid.x * 2.0 - 1.0, 1.0 - grid.y * 2.0, 0.0, 1.0);
    out.height = grid.y;

    float2 scale = float2(u.aspect, 1.0) / max(u.aspect, 1.0);
    float2 p = (grid - 0.5) * scale;
    // Back and forth every 10 seconds, easing at both ends.
    float x = acos(sin(u.time * kTau / 10.0)) / (kTau * 0.5);
    float blend = x * x * (3.0 - 2.0 * x);
    float2 offset = mix(pinched(p, kShapeA), pinched(p, kShapeB), blend)
                  * u.warp * (1.0 + 0.45 * u.pulse);
    // Bass: the whole picture swells from the centre. pulse^1.5 keeps quiet
    // passages calm while a medium kick is already clearly visible.
    float2 warped = (p + offset) / (1.0 + 0.36 * u.pulse * sqrt(max(u.pulse, 0.0)));
    out.uv = warped / scale / u.overscan + 0.5;
    return out;
}

static float3 saturated(float3 c, float amount) {
    float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
    return mix(float3(luma), c, amount);
}

constant float kTopShade = 1.3;
constant float kBottomShade = 0.82;
// White and pale covers. Highlights above the knee are compressed, and the
// lower half is shaded further, so the controls sit on a mid-dark field and
// their added white does not burn out.
constant float kHighlightKnee = 0.40;
constant float kHighlightSlope = 0.30;
constant float kPaleBottomShade = 0.28;
constant float3 kLuma = float3(0.2126, 0.7152, 0.0722);

// Interleaved-gradient noise: a cheap ordered dither that hides 8-bit banding
// in the very smooth gradients after upscaling.
static float ign(float2 pixel) {
    return fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
}

fragment float4 flowWarpFragment(FlowVertexOut in [[stage_in]],
                                 constant FlowUniforms &u [[buffer(0)]],
                                 texture2d<float> blurred [[texture(0)]]) {
    constexpr sampler s(address::mirrored_repeat, filter::linear);
    float3 c = blurred.sample(s, in.uv).rgb;
    c = saturated(c, u.satBoost);
    c = clamp(c, -0.75, 1.25);
    c = saturated(c, u.satCut);
    c = mix(c, float3(0.0), u.scrim);
    float pale = smoothstep(0.38, 0.55, dot(c, kLuma));
    // Brighter at the top, calmer behind the controls.
    c *= mix(kTopShade, kBottomShade, smoothstep(0.2, 0.75, in.height));
    float brightness = dot(c, kLuma);
    if (brightness > kHighlightKnee) {
        c *= (kHighlightKnee + (brightness - kHighlightKnee) * kHighlightSlope) / brightness;
    }
    c *= 1.0 - kPaleBottomShade * pale * smoothstep(0.5, 1.0, in.height);
    c = clamp(c, 0.07, 0.57);
    c += (ign(in.position.xy) - 0.5) / 255.0;
    return float4(c, 1.0);
}
