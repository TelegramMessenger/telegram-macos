#include <metal_stdlib>
using namespace metal;
struct LockdownUniforms { float4 color; float4 view; float4 caption; float4 track; };
struct LockdownSprite { float4 position [[position]]; float2 local; float alpha; float shade; };
static float hash(float n) { return fract(sin(n * 127.1) * 43758.5453); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i.x + i.y * 57.0), hash(i.x + 1.0 + i.y * 57.0), f.x), mix(hash(i.x + (i.y + 1.0) * 57.0), hash(i.x + 1.0 + (i.y + 1.0) * 57.0), f.x), f.y);
}
vertex LockdownSprite lockdownFillVertex(uint vid [[vertex_id]], constant LockdownUniforms &u [[buffer(0)]]) {
    float2 uv = float2(vid & 1, (vid >> 1) & 1);
    LockdownSprite out;
    out.position = float4(uv * 2.0 - 1.0, 0, 1);
    out.local = uv * u.view.xy;
    out.alpha = 1;
    out.shade = 1;
    return out;
}
fragment float4 lockdownFillFragment(LockdownSprite in [[stage_in]], constant LockdownUniforms &u [[buffer(0)]], constant float4 *births [[buffer(1)]], texture2d<float> caption [[texture(0)]]) {
    float2 p = in.local - float2(0, 24);
    float h = u.view.y - 48.0;
    float2 q = abs(p - float2(u.view.x, h) * 0.5) - float2((u.view.x - h) * 0.5, 0);
    float distance = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - h * 0.5;
    float4 state = births[0];
    float ragged = (noise(float2(p.y * 0.32, state.y * 9.0)) - 0.5) * 9.0 + (noise(p * 1.8 + state.y * 15.0) - 0.5) * 3.0;
    float edge = state.x + ragged * (1.0 - state.w) * smoothstep(0.0, 0.03, state.z);
    float mask = state.z == 0 ? 1.0 : smoothstep(-0.7, 0.7, p.x - edge);
    uint column = uint(clamp(p.x / u.view.x * 120.0, 0.0, 119.0));
    float4 restoration = births[122 + column];
    float arrival = state.y - restoration.x - hash(floor(p.y * 0.5) + float(column)) * 0.045;
    if (restoration.y > 0.0 && state.w == 0.0) mask *= smoothstep(0.20, 0.32, arrival);
    float alpha = (1.0 - smoothstep(-0.5, 0.5, distance)) * mask;
    float4 result = float4(u.color.rgb * alpha, alpha);
    float2 uv = (p - u.caption.xy) / max(u.caption.zw, float2(1));
    if (all(uv >= 0.0) && all(uv <= 1.0)) {
        constexpr sampler sampling(filter::linear);
        float phase = fract(u.view.w / 1.6);
        float low = 0.0, high = 1.0;
        for (uint i = 0; i < 10; i++) {
            float t = (low + high) * 0.5;
            float x = 3.0 * (1.0 - t) * t * t * 0.58 + 3.0 * (1.0 - t) * (1.0 - t) * t * 0.42 + t * t * t;
            if (x < phase) low = t; else high = t;
        }
        float t = (low + high) * 0.5;
        float eased = t * t * (3.0 - 2.0 * t);
        float center = mix(-0.3, 1.3, eased);
        float shimmer = state.w > 0.0 ? 1.0 : mix(0.35, 1.0, max(0.0, 1.0 - abs(uv.x - center) / 0.3));
        float4 text = caption.sample(sampling, float2(uv.x, 1.0 - uv.y)) * mask * shimmer;
        result = text + result * (1.0 - text.a);
    }
    return result;
}
struct LockdownSpriteValue { float4 placement; float4 appearance; };
vertex LockdownSprite lockdownSpriteVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant LockdownUniforms &u [[buffer(0)]], device const LockdownSpriteValue *sprites [[buffer(2)]]) {
    LockdownSpriteValue sprite = sprites[iid];
    float2 corner = float2(vid & 1, (vid >> 1) & 1) * 2.0 - 1.0;
    float2 point = u.track.xy + sprite.placement.xy + corner * sprite.placement.z;
    LockdownSprite out;
    out.position = float4(point / u.view.xy * 2.0 - 1.0, 0, 1);
    out.local = corner;
    float boundaryFade = smoothstep(4.0, 20.0, point.x) * smoothstep(4.0, 20.0, u.view.x - point.x) * smoothstep(4.0, 28.0, point.y) * smoothstep(8.0, 40.0, u.view.y - point.y);
    out.alpha = sprite.placement.w * boundaryFade;
    out.shade = sprite.appearance.x;
    return out;
}
fragment float4 lockdownSpriteFragment(LockdownSprite in [[stage_in]], constant LockdownUniforms &u [[buffer(0)]]) {
    float alpha = in.alpha * (1.0 - smoothstep(0.4, 1.0, length(in.local)));
    float gray = mix(u.color.r, u.color.r > 0.5 ? 0.52 : 0.8, in.shade);
    return float4(float3(gray) * alpha, alpha);
}
