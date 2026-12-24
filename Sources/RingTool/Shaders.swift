/// The ring's glass, ported from the design prototype. The shape is a signed distance field, so the
/// ring, the swell under the pointer and the resting handle melt into each other.
///
/// The app never sees what is behind it: `lensFragment` only draws a map of where the window server
/// should bend and blur the background, and `faceFragment` draws the light on the glass.
let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms { float4 focus; float4 near; float4 ripple; float4 glass; float2 size; float2 light; float open; float dark; float maxOffset; float rot; float4 look; };
struct V { float4 pos [[position]]; float2 uv; };

vertex V fullscreen(uint i [[vertex_id]]) {
    float2 p = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1);
    return { float4(p, 0, 1), float2(p.x * .5 + .5, .5 - p.y * .5) };
}

static float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.f) / k; return min(a, b) - h * h * k * .25; }
static float roundBox(float2 p, float2 b, float r) { float2 q = abs(p) - b + r; return length(max(q, 0.f)) + min(max(q.x, q.y), 0.f) - r; }

static float body(float2 p, constant Uniforms &u) {
    float2 c = float2(u.size.x, u.size.y * .5);
    float o = saturate(u.open);
    float d = roundBox(p - float2(c.x + 2 + 60 * o, c.y), float2(8, u.near.z), 8);
    d = smin(d, length(p - float2(c.x + 8 + 60 * o, u.near.x)) - u.near.y, 8); // a small bump where the pointer nears
    float l = length(p - c);
    if (u.focus.w < .5) { // the outer ring and its swell, unless the pins float on their own
        d = min(d, abs(l - 176 * u.open) - mix(-24.f, 57.f, u.open));
        d = smin(d, length(p - u.focus.xy) - u.focus.z, 30);
    }
    return min(d, abs(l - 71 * u.open) - mix(-24.f, 27.f, u.open)); // the inner wheel for tools
}
static float shape(float2 p, constant Uniforms &u) {
    float hole = smoothstep(170.f, 110.f, abs(p.y - u.size.y * .5));
    return smin(body(p, u), u.size.x + 8 + 16 * hole - p.x, 40 * saturate(u.open) + .01);
}
static float2 normalAt(float2 p, constant Uniforms &u) {
    float2 e = float2(.8, 0);
    float2 g = float2(shape(p + e.xy, u) - shape(p - e.xy, u), shape(p + e.yx, u) - shape(p - e.yx, u));
    return g / (length(g) + 1e-5);
}
// The ring is worked out on the right edge and mirrored for the left one.
static float2 pointAt(float2 uv, constant Uniforms &u) { float2 p = uv * u.size; if (u.near.w > .5) p.x = u.size.x - p.x; return p; }

struct LensOut { float4 map [[color(0)]]; float4 frost [[color(1)]]; };
fragment LensOut lensFragment(V in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 p = pointAt(in.uv, u);
    float s = max(-shape(p, u), 0.f), t = saturate(1 - s / u.glass.x);
    float2 off = -normalAt(p, u) * (1 - sqrt(max(1 - t * t, 0.f))) * u.glass.y;
    float2 rv = p - u.ripple.xy; float rl = length(rv), w = (rl - u.ripple.z) / 20;
    off += rv / (rl + 1e-3) * exp(-w * w) * u.ripple.w * 26;
    off = clamp(off / u.maxOffset, -1.f, 1.f);
    if (u.near.w > .5) off.x = -off.x;
    float f = mix(u.glass.z, 1.f, smoothstep(u.glass.w * .15f, u.glass.w, s)); // how soft the rim stays
    // Layers have y pointing up, hence the flipped sign.
    return { float4(.5 + .5 * off.x, .5 - .5 * off.y, 1, 1), float4(f) };
}

struct FaceOut { float4 face [[color(0)]]; float4 mask [[color(1)]]; };
fragment FaceOut faceFragment(V in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 p = pointAt(in.uv, u), c = float2(u.size.x, u.size.y * .5);
    float d = shape(p, u), a = smoothstep(.55, -.55, d), o = saturate(u.open);
    float sd = body(p - float2(-3, 14), u);
    float shadow = exp(-max(sd, 0.f) / 19) * mix(.05f, .26f, o) * smoothstep(0.f, 40.f, p.x) * smoothstep(0.f, 50.f, min(p.y, u.size.y - p.y));
    if (a <= 0) return { float4(0, 0, 0, shadow), float4(0) };
    float2 g = normalAt(p, u), L = normalize(u.light);
    // look: how far the light falls off from the rim, the rim line, the sheen and the shading, per glass style.
    float s = max(-d, 0.f), t = saturate(1 - s / u.look.x), up = max(dot(g, L), 0.f), dn = max(dot(g, -L), 0.f);
    float shade = (.34 * t * t * dn + .07 * t * t) * u.look.w;
    float light = t * t * t * .2 * pow(up, 1.6f);
    float2 q = p - c; float l = length(q), an = atan2(q.y, q.x) - u.rot * .5;
    float band = smoothstep(118.f, 150.f, l) * smoothstep(252.f, 214.f, l);
    light += .6 * (pow(max(0.f, .5 + .5 * cos(2 * (an - 3.75))), 14.f) * .15 + pow(max(0.f, .5 + .5 * cos(2 * (an - 2.75))), 40.f) * .1) * band * o;
    float2 fd = p - u.focus.xy; light += exp(-dot(fd, fd) / 3600) * .12 * saturate(u.focus.z / 62) * (1 - u.focus.w);
    float2 rv = p - u.ripple.xy; float w = (length(rv) - u.ripple.z) / 20; light += exp(-w * w) * u.ripple.w * .16;
    light *= u.look.z;
    light += smoothstep(2.4f, .3f, abs(s - .9f)) * (.17 + .6 * up * up + .34 * dn * dn * dn) * u.look.y;
    // White tool icons need something to stand on when a white window is behind them.
    shade += .24 * u.dark * o * smoothstep(101.f, 97.f, l) * u.look.w;
    light = saturate(light); shade = saturate(shade);
    float alpha = light + shade * (1 - light);
    return { float4(float3(light * a), alpha * a + (1 - a) * shadow), float4(a) };
}
"""
