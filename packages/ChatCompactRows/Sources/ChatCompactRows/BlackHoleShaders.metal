#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

static float holeHash(float3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

static float holeHash2(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

static float holeNoise(float3 x) {
    float3 i = floor(x);
    float3 f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(holeHash(i), holeHash(i + float3(1, 0, 0)), f.x), mix(holeHash(i + float3(0, 1, 0)), holeHash(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(holeHash(i + float3(0, 0, 1)), holeHash(i + float3(1, 0, 1)), f.x), mix(holeHash(i + float3(0, 1, 1)), holeHash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

constant float holeHorizon = 2.6;

static float holeSparkles(float r, float theta, float time, float spin) {
    float lane = log(r) * 9.0 + time * 0.9;
    float cell = floor(lane);
    float local = fract(lane);
    float total = 0.0;
    for (int k = -1; k <= 1; k++) {
        float c = cell + float(k);
        float slot = holeHash2(float2(c, 3.1));
        float rr = exp((c + 0.5 - time * 0.9) / 9.0);
        float omega = spin * 1.5 * pow(holeHorizon / max(rr, holeHorizon), 1.5);
        float a = theta - omega * time;
        float sector = floor((a / 6.2831853 + 0.5) * 9.0 + slot * 7.0);
        float pick = holeHash2(float2(c, sector));
        if (pick > 0.55) {
            float center = (sector - slot * 7.0 + 0.5) / 9.0 - 0.5;
            float da = (a / 6.2831853 - center) * 6.2831853 * rr;
            float dr = (local - 0.5 - float(k)) / 9.0 * rr;
            float size = 0.07 + 0.06 * holeHash2(float2(sector, c));
            total += exp(-(da * da + dr * dr) / (size * size)) * (0.5 + 0.5 * pick);
        }
    }
    return total;
}

LOOM_FILL(blackHoleDisk) {
    float4 ink = float4(loom_color(u.args[0]));
    float4 accent = float4(loom_color(u.args[1]));
    ink.rgb /= max(ink.a, 0.001);
    accent.rgb /= max(accent.a, 0.001);
    float unit = u.args[2].x;
    float time = u.args[2].y;
    float feed = u.args[2].z;
    float spin = u.args[2].w;
    float2 center = u.size * 0.5 + u.args[3].xy;
    const float2 offsets[4] = { float2(-0.125, -0.375), float2(0.375, -0.125), float2(-0.375, 0.125), float2(0.125, 0.375) };
    float4 result = float4(0.0);
    for (int s = 0; s < 4; s++) {
        float2 d = (position + offsets[s] / u.scale - center) / unit;
        float r = length(d);
        float theta = atan2(d.y, d.x);
        float edge = smoothstep(holeHorizon - 0.06, holeHorizon + 0.06, r);
        float x = max(0.0, r - holeHorizon);
        float omega = spin * 1.5 * pow(holeHorizon / max(r, holeHorizon), 1.5);
        float a = theta - omega * time + log(max(r, 1.0)) * 0.9 * spin;
        float strokes = holeNoise(float3(cos(a) * 2.5, sin(a) * 2.5, r * 34.0));
        float fine = holeNoise(float3(cos(a) * 6.0, sin(a) * 6.0, r * 70.0 + 11.0));
        float clouds = holeNoise(float3(cos(a) * 1.6 + 4.0, sin(a) * 1.6, r * 1.3));
        float ring = exp(-pow(x / 0.22, 2.0)) * (1.4 + 0.9 * feed);
        float glow = exp(-x / 1.05) * (1.25 + 0.4 * feed);
        float halo = exp(-x / 2.6) * (0.45 + 0.75 * clouds);
        float texture = 0.55 + 0.9 * strokes * strokes + 0.4 * fine;
        float light = ring + glow * mix(0.85, texture, 0.45) + halo * texture * 0.8;
        light += holeSparkles(max(r, holeHorizon), theta, time, spin) * smoothstep(0.0, 0.8, x) * exp(-x / 3.5) * 0.9;
        light *= edge * (1.0 - smoothstep(10.0, 23.5, r));
        float level = 1.0 - exp(-light * 1.4);
        float3 hue = mix(accent.rgb, ink.rgb, saturate(exp(-x / 1.4) * 1.15));
        float hole = 1.0 - edge;
        result += float4(0.0, 0.0, 0.0, hole) + float4(hue * level, level) * (1.0 - hole);
    }
    return half4(result * 0.25 * ink.a);
}

LOOM_INSTANCE(blackHoleDust) {
    float mode = instance.args.x;
    float4 tint = float4(instance.args.y > 0.5 ? loom_color(u.args[1]) : loom_color(u.args[0]));
    float age = u.args[2].x;
    float reveal = u.args[2].y;
    float alpha = instance.opacity;
    if (mode < 1.5) {
        float tail = instance.args.z;
        float along = instance.uv.x;
        if (mode > 0.5) {
            float life = max(instance.args.z, 0.01);
            float decay = exp(-2.4 * age);
            float speed = 2.4 * instance.args.w * decay / (2.4 + 0.011 * instance.args.w * (1.0 - decay));
            float share = clamp((2.0 + speed * 0.02) / 16.0, 0.1, 1.0);
            along = (instance.uv.x - (1.0 - share)) / share;
            tail = 0.3;
            alpha *= max(0.0, 1.0 - (age / life) * (age / life));
        }
        if (along < 0.0) { return half4(0); }
        float across = abs(instance.uv.y - 0.5) * 2.0;
        alpha *= (along < 0.55 ? tail : 1.0) * (1.0 - smoothstep(0.55, 1.0, across));
        return half4(tint * alpha);
    }
    float inside = 1.0 - smoothstep(0.7, 1.0, length((instance.uv - 0.5) * 2.0));
    float ink = float(inputs.sample0(position / u.size).a);
    alpha *= inside * mix(1.0, ink, smoothstep(0.4, 0.8, age)) * (1.0 - reveal);
    return half4(tint * alpha);
}
