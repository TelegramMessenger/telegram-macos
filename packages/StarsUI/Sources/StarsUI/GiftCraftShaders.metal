#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

float sd_hash(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031);
    q += dot(q, float3(q.y, q.z, q.x) + 33.33);
    return fract((q.x + q.y) * q.z);
}
float sd_noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    return mix(mix(sd_hash(i), sd_hash(i + float2(1.0, 0.0)), w.x), mix(sd_hash(i + float2(0.0, 1.0)), sd_hash(i + float2(1.0, 1.0)), w.x), w.y);
}
float sd_delay(float2 c, float cx) {
    return c.y / 1100.0 + abs(c.x - cx) / 2600.0 + sd_noise(c * 0.045 + 9.0) * 0.03;
}
LOOM_LAYER_EFFECT(giftCraftSecDust) {
    float age = u.args[0].x;
    float viewportHeight = u.args[3].x;
    if (position.y >= viewportHeight) { return half4(0.0h); }
    float2 sourceOrigin = float2(0.0, viewportHeight);
    float cx = u.args[1].x;
    float3 tone = float3(u.args[2].rgb);
    float cell = 3.0;
    float grav = 980.0;
    float pop = 120.0;
    float kx = 0.55;
    float swirlAmp = 46.0;
    float2 P = position;
    float2 src = P;
    for (int i = 0; i < 6; i++) {
        float lt = max(age - sd_delay(src, cx), 0.0);
        float2 nz = float2(sd_noise(src * 0.03 + 5.1), sd_noise(src * 0.03 + 17.3)) - 0.5;
        src.x = (P.x + cx * kx * lt - nz.x * swirlAmp * lt) / (1.0 + kx * lt);
        src.y = P.y + pop * lt - 0.5 * grav * lt * lt - nz.y * swirlAmp * lt;
    }
    float2 baseCell = floor(src / cell);
    float best = 2.0;
    float3 rgb = float3(0.0);
    float alpha = 0.0;
    for (int dy = -3; dy <= 3; dy++) {
        for (int dx = -3; dx <= 3; dx++) {
            float2 id = baseCell + float2(float(dx), float(dy));
            float2 c0 = (id + 0.5) * cell;
            float2 samplePosition = c0 + sourceOrigin;
            half4 sa = layer.sample(samplePosition);
            half4 sb = layer.sample(samplePosition + float2(0.8, 0.8));
            half4 sc = sa.a >= sb.a ? sa : sb;
            if (sc.a < 0.03h) { continue; }
            float lt = max(age - sd_delay(c0, cx), 0.0);
            if (lt <= 0.0) {
                if (abs(P.x - c0.x) <= cell * 0.5 && abs(P.y - c0.y) <= cell * 0.5) {
                    half4 cc = layer.sample(P + sourceOrigin);
                    float ca = float(cc.a);
                    if (ca > 0.001) {
                        rgb = float3(cc.rgb) / ca;
                        alpha = ca;
                    } else {
                        alpha = 0.0;
                    }
                    best = -1.0;
                }
                continue;
            }
            float h1 = sd_hash(id + 3.7);
            float h2 = sd_hash(id + 11.3);
            float h3 = sd_hash(id + 23.9);
            float2 nz = float2(sd_noise(c0 * 0.03 + 5.1), sd_noise(c0 * 0.03 + 17.3)) - 0.5;
            float2 hv = (float2(h1, h2) - 0.5) * 18.0;
            float2 pos;
            pos.x = c0.x + (c0.x - cx) * kx * lt + nz.x * swirlAmp * lt + hv.x * lt;
            pos.y = c0.y - pop * lt + 0.5 * grav * lt * lt + nz.y * swirlAmp * lt + hv.y * lt;
            float radius = cell * mix(0.72, 0.38 + 0.16 * h3, smoothstep(0.0, 0.18, lt));
            float score = length(P - pos) / radius;
            if (score < 1.0 && score < best) {
                best = score;
                float life = 0.5 + h3 * 0.45;
                float fade = 1.0 - smoothstep(life * 0.45, life, lt);
                float a = float(sc.a);
                float3 baseColor = float3(sc.rgb) / a;
                float heat = smoothstep(0.0, 0.05, lt) * exp(-lt * 5.0);
                float3 hot = mix(tone / max(max(tone.r, tone.g), max(tone.b, 0.001)), float3(1.0), 0.45);
                rgb = mix(baseColor, hot, heat * 0.7);
                alpha = min(1.0, a * 1.35) * fade * (1.0 - smoothstep(0.7, 1.0, score));
            }
        }
    }
    alpha *= 1.0 - smoothstep(viewportHeight - 40.0, viewportHeight - 6.0, P.y);
    return half4(half3(rgb * alpha), half(alpha));
}

float gd_hash(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031);
    q += dot(q, float3(q.y, q.z, q.x) + 33.33);
    return fract((q.x + q.y) * q.z);
}
float gd_noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    return mix(mix(gd_hash(i), gd_hash(i + float2(1.0, 0.0)), w.x), mix(gd_hash(i + float2(0.0, 1.0)), gd_hash(i + float2(1.0, 1.0)), w.x), w.y);
}
float gd_box(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
LOOM_LAYER_EFFECT(giftCraftGiftDust) {
    float2 sz = float2(u.size);
    float2 center = sz * 0.5;
    float age = u.args[0].x;
    float3 tone = float3(u.args[1].rgb);
    float3 glow = mix(mix(tone / max(max(tone.r, tone.g), max(tone.b, 0.001)), tone, 0.3), float3(0.62, 0.66, 0.74) * (0.45 + 0.4 * max(max(tone.r, tone.g), tone.b)), 1.0 - smoothstep(0.08, 0.32, (max(max(tone.r, tone.g), tone.b) - min(min(tone.r, tone.g), tone.b)) / max(max(max(tone.r, tone.g), tone.b), 0.001)));
    float side = u.args[2].x;
    float2 pull = float2(u.args[3].x, u.args[3].y);
    bool gather = u.args[4].x > 0.5;
    if (layer.sample(center).a < 0.5h) { return half4(0.0h); }
    float t = gather ? max(0.0, 0.92 - age) : max(0.0, age - 0.12);
    float plasma = gather ? smoothstep(0.0, 0.32, age) * (1.0 - smoothstep(0.72, 1.12, age)) : smoothstep(0.0, 0.2, age) * (1.0 - smoothstep(0.6, 1.45, age));
    float cloud = gather ? mix(0.4, 1.0, smoothstep(0.0, 0.45, age)) : 1.0 + 0.4 * smoothstep(0.25, 1.45, age);
    float cell = 3.0;
    float2 src = position;
    for (int i = 0; i < 4; i++) {
        float2 rel = (src - center) / 34.0;
        float sweep = (gather ? clamp(0.5 + 0.5 * dot(rel, normalize(pull)), 0.0, 1.0) : clamp(0.5 - 0.5 * rel.x * side, 0.0, 1.0)) * 0.75 + gd_noise((src) * 0.11) * 0.35;
        float lt0 = max(t - sweep * 0.3, 0.0);
        float2 swirl = float2(gd_noise(src * 0.065 + float2(age * 0.9, 3.1)), gd_noise(src * 0.065 + float2(7.7, -age * 0.9))) - 0.5;
        float2 outward = normalize(rel + float2(0.0001));
        float2 drift = gather ? outward * 30.0 + pull * 0.16 : float2(side * 22.0, -40.0) + outward * 14.0;
        src = position - (drift + swirl * 60.0) * lt0 * lt0 - (gather ? outward * 8.0 : float2(side * 8.0, -10.0)) * lt0;
    }
    float2 baseCell = floor(src / cell);
    float bestScore = 2.0;
    float3 rgb = float3(0.0);
    float cardAlpha = 0.0;
    float2 relSrc = (src - center) / 34.0;
    float sweepSrc = (gather ? clamp(0.5 + 0.5 * dot(relSrc, normalize(pull)), 0.0, 1.0) : clamp(0.5 - 0.5 * relSrc.x * side, 0.0, 1.0)) * 0.75 + gd_noise(src * 0.11) * 0.35;
    bool untouched = t - sweepSrc * 0.3 - 0.09 <= 0.0;
    bool farAway = any(abs(src - center) > float2(33.0 + 16.0));
    if (untouched || t <= 0.0) {
        half4 cc = layer.sample(position);
        float ca = float(cc.a);
        if (ca > 0.001) {
            rgb = float3(cc.rgb) / ca;
            cardAlpha = ca;
        }
    }
    int reach = (untouched || farAway || t <= 0.0) ? -1 : 4;
    for (int dy = -reach; dy <= reach; dy++) {
        for (int dx = -reach; dx <= reach; dx++) {
            float2 id = baseCell + float2(float(dx), float(dy));
            float2 c0 = (id + 0.5) * cell;
            half4 sc = layer.sample(c0);
            if (sc.a < 0.02) { continue; }
            float2 rel = (c0 - center) / 34.0;
            float sweep = (gather ? clamp(0.5 + 0.5 * dot(rel, normalize(pull)), 0.0, 1.0) : clamp(0.5 - 0.5 * rel.x * side, 0.0, 1.0)) * 0.75 + gd_noise((c0) * 0.11) * 0.35;
            float h1 = gd_hash(id + 3.7);
            float h2 = gd_hash(id + 11.3);
            float h3 = gd_hash(id + 23.9);
            float lt = max(t - sweep * 0.3 - h1 * 0.08, 0.0);
            float2 swirl = float2(gd_noise(c0 * 0.065 + float2(age * 0.9, 3.1)), gd_noise(c0 * 0.065 + float2(7.7, -age * 0.9))) - 0.5;
            float2 outward = normalize(rel + float2(0.0001));
            float2 drift = gather ? outward * 30.0 + pull * 0.16 : float2(side * 22.0, -40.0) + outward * 14.0;
            float ang = h2 * 6.2831;
            float2 scatter = float2(cos(ang), sin(ang)) * (3.0 + h3 * 6.0);
            float2 pos = c0 + (drift + swirl * 60.0 + scatter * 2.2) * lt * lt + ((gather ? outward * 8.0 : float2(side * 8.0, -10.0)) + scatter) * lt;
            float radius = cell * mix(0.72, 0.36 + h3 * 0.12, smoothstep(0.0, 0.25, lt));
            float dist = length(position - pos);
            if (lt <= 0.0) {
                if (abs(position.x - c0.x) <= cell * 0.5 && abs(position.y - c0.y) <= cell * 0.5) {
                    half4 cc = layer.sample(position);
                    float ca = float(cc.a);
                    if (ca > 0.001) {
                        rgb = float3(cc.rgb) / ca;
                        cardAlpha = ca;
                        bestScore = -1.0;
                    }
                }
                continue;
            }
            float score = dist / radius;
            if (score < 1.0 && score < bestScore) {
                bestScore = score;
                float life = gather ? 2.0 : 0.6 + h1 * 0.6;
                float fade = 1.0 - smoothstep(life * 0.45, life, lt);
                float heat = smoothstep(0.0, 0.3, lt);
                float a = float(sc.a);
                float3 base = float3(sc.rgb) / a;
                float3 hot = mix(glow * 1.25, float3(1.0), 0.3 * exp(-lt * 4.0));
                float warm = max(heat, plasma * 0.5);
                rgb = min(mix(base, hot, min(warm * 1.05, 0.95)), float3(1.0));
                float edge = 1.0 - smoothstep(0.7, 1.0, score);
                cardAlpha = a * fade * edge;
            }
        }
    }
    float2 local = position - center;
    float d = gd_box(local, float2(33.0) * cloud, 16.5 * cloud);
    float flow = gd_noise(local * 0.09 + float2(age * 2.2, -age * 1.6)) * 0.6 + gd_noise(local * 0.2 - float2(age * 3.1, 0.0)) * 0.4;
    float fill = d < 0.0 ? (0.5 + 0.5 * flow) * (0.65 + 0.35 * smoothstep(-14.0, 0.0, d)) : 0.0;
    float rim = exp(-max(d, 0.0) / 7.0) * (0.55 + 0.45 * flow);
    float plasmaAlpha = plasma * clamp(fill * 0.32 + rim * 0.62, 0.0, 1.0);
    float3 plasmaColor = mix(glow, float3(1.0), 0.35 * fill * plasma);
    if (!gather) {
        float auraK = 1.0 - smoothstep(0.05, 0.85, age);
        float2 toCube = normalize(pull);
        float reach = length(pull);
        float edge = max(gd_box(local, float2(33.0), 16.5), 0.0);
        float2 dirOut = normalize(local + float2(0.0001));
        float facing = 0.5 + 0.5 * dot(dirOut, toCube);
        float swirl = gd_noise(dirOut * 2.6 + float2(age * 0.6, -age * 0.8) + edge * 0.05);
        float aura = exp(-edge / (4.0 + 8.0 * facing)) * (0.3 + smoothstep(0.32, 0.78, swirl)) * (0.5 + 0.9 * facing) * 1.1;
        float along = dot(local, toCube);
        float2 sideAxis = float2(-toCube.y, toCube.x);
        float sAlong = along / reach;
        float perp = dot(local, sideAxis) + sin(along * 0.07 - age * 6.0) * 5.0 * (1.0 - sAlong) * sAlong * 4.0;
        float width = mix(22.0, 5.0, smoothstep(0.25, 1.0, sAlong));
        float strands = gd_noise(float2(along * 0.045 - age * 3.0, perp * 0.11));
        float drain = smoothstep(0.0, 0.75, age);
        float beam = exp(-(perp * perp) / (width * width)) * smoothstep(0.22, 0.4, sAlong) * (1.0 - smoothstep(0.86, 1.0, sAlong)) * smoothstep(drain * 0.85 + 0.2, drain * 0.85 + 0.32, sAlong) * (0.3 + 0.9 * smoothstep(0.35, 0.75, strands)) * (0.55 + 0.9 * sAlong);
        float auraAlpha = clamp((aura * 0.8 + beam * 0.85) * auraK, 0.0, 1.0);
        plasmaColor = (plasmaColor * plasmaAlpha + glow * auraAlpha) / max(plasmaAlpha + auraAlpha, 0.0001);
        plasmaAlpha = clamp(plasmaAlpha + auraAlpha * (1.0 - plasmaAlpha), 0.0, 1.0);
    }
    float3 outRGB = rgb * cardAlpha + plasmaColor * plasmaAlpha * (1.0 - cardAlpha);
    float outA = cardAlpha + plasmaAlpha * (1.0 - cardAlpha);
    return half4(half3(outRGB), half(outA));
}
