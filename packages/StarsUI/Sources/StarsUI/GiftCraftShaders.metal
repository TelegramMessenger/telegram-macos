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

float as_hash(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031);
    q += dot(q, float3(q.y, q.z, q.x) + 33.33);
    return fract((q.x + q.y) * q.z);
}
float as_noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    return mix(mix(as_hash(i), as_hash(i + float2(1.0, 0.0)), w.x), mix(as_hash(i + float2(0.0, 1.0)), as_hash(i + float2(1.0, 1.0)), w.x), w.y);
}
float as_round(float3 p) {
    float3 d = abs(p) - 0.225;
    return length(max(d, 0.0)) + min(max(d.x, max(d.y, d.z)), 0.0) - 0.225;
}
float3 as_qrot(float4 q, float3 v) {
    float3 a = q.xyz;
    return v + 2.0 * cross(a, cross(a, v) + q.w * v);
}
float3 as_unpack(float packed) {
    float r = floor(packed / 65536.0);
    float g = floor((packed - r * 65536.0) / 256.0);
    float b = packed - r * 65536.0 - g * 256.0;
    return float3(r, g, b) / 255.0;
}
float3 as_tint(float3 base) {
    float mx = max(max(base.r, base.g), max(base.b, 0.001));
    float mn = min(min(base.r, base.g), base.b);
    float grey = 1.0 - smoothstep(0.08, 0.32, (mx - mn) / mx);
    return mix(mix(base / mx, base, 0.35), float3(0.62, 0.66, 0.74) * (0.45 + 0.4 * mx), grey);
}
float as_box(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
LOOM_FILL(giftCraftAnvilSkin) {
    float2 sz = float2(u.size);
    float2 q = (position - sz * 0.5) * 2.0;
    float4 cq = u.args[6];
    float3 cpos = u.args[7].xyz;
    if (length(q - float2(cpos.x, -cpos.y) * 100.0) > 95.0) { return half4(0.0); }
    float t = u.args[7].w;
    float k = u.args[3].x;
    float4 on = u.args[0];
    float4 ages = u.args[1];
    float2 ndc = q / sz;
    float3 rd = normalize(float3(ndc.x * 0.6 * sz.x / sz.y, -ndc.y * 0.6, -1.0));
    float3 ro = float3(0.0, 0.0, 4.0);
    float4 inv = float4(-cq.xyz, cq.w);
    float march = 2.8;
    float3 hit = float3(0.0);
    bool found = false;
    for (int s = 0; s < 32; s++) {
        float3 pl = as_qrot(inv, ro + rd * march - cpos);
        float d = as_round(pl);
        if (d < 0.0008) { hit = pl; found = true; break; }
        march += d;
        if (march > 5.4) { break; }
    }
    if (!found) { return half4(0.0); }
    float3 a = abs(hit);
    float big = max(a.x, max(a.y, a.z));
    float mid = a.x + a.y + a.z - big - min(a.x, min(a.y, a.z));
    float toEdge = max(0.45 - mid, 0.0);
    float3 n = normalize(hit - clamp(hit, -0.225, 0.225));
    float3 viewLocal = as_qrot(inv, -rd);
    float fres = pow(1.0 - clamp(abs(dot(n, viewLocal)), 0.0, 1.0), 2.2);
    float2 swirlUV = float2(hit.x * 7.0 + hit.z * 4.0, hit.y * 7.0 - hit.z * 3.0);
    float churn = as_noise(swirlUV + float2(t * 1.3, -t * 0.9));
    float waves = 0.5 + 0.5 * sin(toEdge * 70.0 - t * 7.5 + churn * 3.0);
    float glow = exp(-toEdge / 0.075) * (0.45 + 0.55 * waves) * (0.55 + 0.7 * churn) + fres * 0.55;
    float2 sdir = normalize(q - float2(cpos.x, -cpos.y) * 100.0 + float2(0.0001));
    float3 col = float3(0.0);
    float weight = 0.0;
    float3 wetColor = float3(0.0);
    float wet = 0.0;
    for (int i = 0; i < 4; i++) {
        float state = on[i];
        if (state > -1.5 && state < -0.5) { continue; }
        float2 c = float2(i % 2 == 0 ? -106.0 : 106.0, i < 2 ? -44.0 : 44.0);
        float3 base = as_unpack(u.args[2][i]);
        float3 tint = as_tint(base);
        float w = 0.1 + pow(max(dot(sdir, normalize(c)), 0.0), 1.5);
        col += tint * w;
        weight += w;
        float ag = ages[i];
        if (state > -0.5 && ag < 2.6) {
            int f = int(state + 0.5);
            float axisValue = f < 2 ? hit.z : (f < 4 ? hit.x : hit.y);
            float along = axisValue * ((f % 2 == 0) ? 1.0 : -1.0);
            float2 uv = f < 2 ? hit.xy : (f < 4 ? hit.yz : hit.xz);
            if (along >= max(abs(uv.x), abs(uv.y))) {
                float rho = length(uv);
                float reach = 0.68 * (1.0 - exp(-ag * 5.0));
                float jag = (as_noise(uv * 9.0 + float2(ag * 2.0, float(f) * 3.0)) - 0.5) * 0.07;
                float cover = 1.0 - smoothstep(reach - 0.035, reach + 0.004, rho + jag);
                float front = exp(-pow((rho + jag - reach) / 0.024, 2.0)) * exp(-ag * 2.0);
                float sheen = 0.7 + 0.3 * as_noise(uv * 13.0 - float2(ag * 3.0, 0.0));
                float spread = cover * exp(-ag * 1.25) * 0.8 * sheen + front * 0.95;
                wetColor += mix(tint, float3(1.0), front * 0.55) * spread;
                wet += spread;
            }
        }
    }
    col = weight > 0.0 ? col / weight : float3(1.0);
    col = mix(col, float3(1.0), 0.35 * exp(-toEdge / 0.03));
    float3 fly = u.args[3].yzw;
    float hide = fly.z > 0.5 ? smoothstep(-2.0, 4.0, as_box(q - fly.xy, float2(fly.z), fly.z * 0.485)) : 1.0;
    float alpha = clamp(glow * 0.7 * k + wet * 0.85, 0.0, 0.92) * hide;
    return half4(half3(min(col * glow * k + wetColor, float3(1.0)) * hide), half(alpha));
}

float ap_hash(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031);
    q += dot(q, float3(q.y, q.z, q.x) + 33.33);
    return fract((q.x + q.y) * q.z);
}
float ap_noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    return mix(mix(ap_hash(i), ap_hash(i + float2(1.0, 0.0)), w.x), mix(ap_hash(i + float2(0.0, 1.0)), ap_hash(i + float2(1.0, 1.0)), w.x), w.y);
}
float ap_fbm(float2 p) {
    float s = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        s += a * ap_noise(p);
        p = p * 2.07 + float2(3.1, 7.7);
        a *= 0.5;
    }
    return s;
}
float ap_round(float3 p) {
    float3 d = abs(p) - 0.225;
    return length(max(d, 0.0)) + min(max(d.x, max(d.y, d.z)), 0.0) - 0.225;
}
float3 ap_qrot(float4 q, float3 v) {
    float3 a = q.xyz;
    return v + 2.0 * cross(a, cross(a, v) + q.w * v);
}
float3 ap_unpack(float packed) {
    float r = floor(packed / 65536.0);
    float g = floor((packed - r * 65536.0) / 256.0);
    float b = packed - r * 65536.0 - g * 256.0;
    return float3(r, g, b) / 255.0;
}
float3 ap_tint(float3 base) {
    float mx = max(max(base.r, base.g), max(base.b, 0.001));
    float mn = min(min(base.r, base.g), base.b);
    float grey = 1.0 - smoothstep(0.08, 0.32, (mx - mn) / mx);
    return mix(mix(base / mx, base, 0.35), float3(0.62, 0.66, 0.74) * (0.45 + 0.4 * mx), grey);
}
float ap_box(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}
LOOM_FILL(giftCraftAnvilPull) {
    float2 sz = float2(u.size);
    float2 q = (position - sz * 0.5) * 2.0;
    float t = u.args[7].w;
    float k = u.args[3].x;
    float4 on = u.args[0];
    float4 ages = u.args[1];
    float4 cq = u.args[6];
    float3 cpos = u.args[7].xyz;
    float3 fly = u.args[3].yzw;
    float3 total = float3(0.0);
    float alpha = 0.0;
    float rim = 0.0;
    float3 rimColor = float3(0.0);
    for (int i = 0; i < 4; i++) {
        float state = on[i];
        if (state > -1.5) { continue; }
        float prog = state < -2.5 ? ages[i] : 0.0;
        float born = state < -2.5 ? 99.0 : ages[i];
        float grow = smoothstep(0.05, 0.95, born);
        float reachIn = 1.0 - grow * 0.78;
        bool rides = state < -2.5 && fly.z > 0.5;
        float2 off = i == 0 ? u.args[4].xy : (i == 1 ? u.args[4].zw : (i == 2 ? u.args[5].xy : u.args[5].zw));
        float tension = (state < -2.0005 && state > -2.5) ? clamp((-2.0 - state) / 0.4, 0.0, 1.0) : 0.0;
        float2 c = rides ? fly.xy : float2(i % 2 == 0 ? -106.0 : 106.0, i < 2 ? -44.0 : 44.0) + off;
        float halfSide = rides ? fly.z : 33.0;
        float3 base = ap_unpack(u.args[2][i]);
        float3 col = ap_tint(base);
        float3 hot = mix(col, float3(1.0), 0.6);
        float2 rel = q - c;
        float2 toCube = normalize(-c + float2(0.0001, 0.0));
        float len = max(length(c), 1.0);
        float2 homeC = float2(i % 2 == 0 ? -106.0 : 106.0, i < 2 ? -44.0 : 44.0);
        float2 homeDir = normalize(-homeC);
        float away = rides ? 0.0 : clamp(dot(off, -homeDir) / 40.0, 0.0, 1.0);
        float near = rides ? 0.0 : clamp(dot(off, homeDir) / 22.0, 0.0, 1.0);
        float alongRel = dot(rel, toCube);
        float2 relS = rel - toCube * (alongRel > 0.0 ? alongRel * (1.0 - 1.0 / (1.0 + 1.8 * away)) : 0.0);
        float edge = max(ap_box(relS, float2(halfSide), halfSide * 0.485), 0.0);
        float2 dir = normalize(rel + float2(0.0001));
        float facing = 0.5 + 0.5 * dot(dir, toCube);
        float swirl = ap_fbm(dir * 2.6 + float2(t * 0.35 + float(i) * 3.1, -t * 0.5) + edge * 0.05);
        float aura = exp(-edge / ((4.0 + 8.0 * facing) * (1.0 + 1.1 * near) * (1.0 - 0.5 * away))) * (0.3 + 1.0 * smoothstep(0.32, 0.78, swirl)) * (0.5 + 0.9 * facing) * 1.25 * (1.0 + 1.4 * near + 0.45 * away);
        float along = dot(rel, toCube);
        float2 side = float2(-toCube.y, toCube.x);
        float s = along / len;
        float bend = sin(along * 0.07 - t * 2.4 + float(i)) * 5.0 * (1.0 - s) * s * 4.0;
        float perp = dot(rel, side) + bend;
        float width = mix(22.0, 5.0, smoothstep(0.25, 1.0, s)) * (1.0 - 0.55 * away);
        float strands = ap_fbm(float2(along * 0.045 - t * 2.1, perp * 0.11 + float(i) * 5.3));
        float strands2 = ap_fbm(float2(along * 0.09 - t * 3.3, perp * 0.2 - float(i) * 2.1));
        float beam = exp(-(perp * perp) / (width * width)) * smoothstep(0.22, 0.4, s) * (1.0 - smoothstep(0.86, 1.0, s));
        beam *= (0.3 + 0.9 * smoothstep(0.35, 0.75, strands)) * (0.7 + 0.6 * strands2) * (0.55 + 0.9 * s);
        float core = exp(-(perp * perp) / (width * width * 0.08)) * beam;
        aura *= (1.0 - smoothstep(0.6, 0.97, prog)) * smoothstep(0.55, 1.1, born) * (1.0 + 1.2 * exp(-max(born - 1.0, 0.0) * 3.0));
        beam *= smoothstep(reachIn - 0.03, reachIn + 0.06, s) * (1.0 + 0.6 * (1.0 - grow) * grow * 4.0);
        core *= smoothstep(reachIn - 0.03, reachIn + 0.06, s);
        beam *= 1.0 - smoothstep(0.5, 0.95, prog);
        core *= 1.0 - smoothstep(0.5, 0.95, prog);
        beam *= 1.0 + 1.3 * tension;
        core *= 1.0 + 1.5 * tension;
        float glow = aura + beam * 0.85;
        total += col * glow + hot * core * 0.8;
        alpha += glow * 0.8 + core * 0.4;
        float2 cubeDir = normalize(q + float2(0.0001));
        rim += max(dot(cubeDir, -toCube), 0.0);
        rimColor += col * max(dot(cubeDir, -toCube), 0.0);
    }
    float2 ndc = q / sz;
    float3 rd = normalize(float3(ndc.x * 0.6 * sz.x / sz.y, -ndc.y * 0.6, -1.0));
    float3 ro = float3(0.0, 0.0, 4.0);
    float4 inv = float4(-cq.xyz, cq.w);
    float march = 2.6;
    float dmin = 10.0;
    float3 best = float3(0.0, 0.0, 1.0);
    bool nearCube = length(q - float2(cpos.x, -cpos.y) * 100.0) < 150.0;
    for (int s = 0; s < (nearCube ? 24 : 0); s++) {
        float3 pl = ap_qrot(inv, ro + rd * march - cpos);
        float d = ap_round(pl);
        if (d < dmin) { dmin = d; best = pl; }
        march += max(d * 0.9, 0.015);
        if (d < 0.001 || march > 5.6) { break; }
    }
    float3 nd = normalize(best);
    float flow = ap_fbm(nd.xy * 2.2 + float2(nd.z * 1.9 + t * 0.35, -t * 0.55));
    float flow2 = ap_fbm(nd.yz * 3.1 + float2(-t * 0.8, nd.x * 1.3));
    float shell = max(dmin, 0.0);
    float waves = 0.5 + 0.5 * sin(shell * 46.0 - t * 7.0 + flow * 6.0);
    float aura = exp(-shell / 0.1) * (0.35 + 0.85 * smoothstep(0.3, 0.78, flow)) * (0.7 + 0.3 * waves) + exp(-shell / 0.028) * (0.55 + 0.45 * flow2);
    float2 sdir = normalize(q + float2(0.0001));
    float3 auraColor = float3(0.0);
    float weight = 0.0;
    for (int i = 0; i < 4; i++) {
        float state = on[i];
        if (state > -1.5 && state < -0.5) { continue; }
        float2 c = float2(i % 2 == 0 ? -106.0 : 106.0, i < 2 ? -44.0 : 44.0);
        float3 base = ap_unpack(u.args[2][i]);
        float3 col = ap_tint(base);
        float w = 0.15 + pow(max(dot(sdir, normalize(c)), 0.0), 1.5);
        auraColor += col * w;
        weight += w;
    }
    auraColor = weight > 0.0 ? auraColor / weight : float3(1.0);
    float3 auraHot = mix(auraColor, float3(1.0), 0.5 * exp(-shell / 0.03));
    total += auraHot * aura * 0.9;
    alpha += aura * 0.75;
    float2 border = min(position, sz - position) / (sz.y * 0.12);
    float fade = smoothstep(0.0, 1.0, min(border.x, border.y));
    alpha = clamp(alpha * k * fade, 0.0, 1.0);
    float3 rgb = min(total * k * fade, float3(1.0));
    return half4(half3(rgb), half(alpha));
}

float hg_hash(float2 p) {
    float3 q = fract(float3(p.x, p.y, p.x) * 0.1031);
    q += dot(q, float3(q.y, q.z, q.x) + 33.33);
    return fract((q.x + q.y) * q.z);
}
float hg_noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = hg_hash(i);
    float b = hg_hash(i + float2(1.0, 0.0));
    float c = hg_hash(i + float2(0.0, 1.0));
    float d = hg_hash(i + float2(1.0, 1.0));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}
float hg_fbm(float2 p) {
    float s = 0.0;
    float a = 0.5;
    for (int i = 0; i < 4; i++) {
        s += a * hg_noise(p);
        p = p * 2.03 + float2(1.7, 9.2);
        a *= 0.5;
    }
    return s;
}
LOOM_FILL(giftCraftHeroGlow) {
    float2 sz = float2(u.size);
    float collapse = u.args[0].y;
    float2 p = (float2(position) - sz * 0.5) / sz.y * (1.0 + 5.0 * collapse * collapse);
    float r = length(p);
    float ang = atan2(p.y, p.x);
    float t = u.args[4].x;
    float boost = u.args[5].x;
    float charge = u.args[0].x * (1.0 - collapse) * (1.0 - collapse) * (1.0 + 0.6 * collapse);
    float since = u.args[1].x;
    float after = u.args[2].x;
    float cubeR = u.args[3].x;
    float edge = max(r - cubeR, 0.0);
    float burst = since >= 0.0 ? exp(-since * 1.2) : 0.0;
    float grow = since >= 0.0 ? 1.0 - exp(-since * 4.0) : 0.0;
    float2 dir = float2(cos(ang), sin(ang));
    float rays = hg_fbm(dir * 3.2 + float2(t * 0.12, t * 0.25 + 3.0));
    rays = rays * rays * rays * 4.0;
    float rayFall = exp(-edge / (0.06 + 0.5 * grow));
    float godRays = rays * rayFall * (burst * 1.8 + after * (0.18 + 0.3 * boost));
    float cycle = t / 1.6;
    float f1 = fract(cycle);
    float f2 = fract(cycle + 0.5);
    float2 wob = float2(0.3 * sin(t * 0.7), 0.0);
    float2 q1 = dir * (2.2 + r * 9.0 - f1 * 2.6) + wob + float2(floor(cycle) * 3.7, 0.0);
    float2 q2 = dir * (2.2 + r * 9.0 - f2 * 2.6) + wob + float2(floor(cycle + 0.5) * 3.7 + 5.2, 1.3);
    float flame1 = hg_fbm(q1 + 1.3 * hg_noise(q1 * 1.6 + float2(t * 0.4, 0.0)));
    float flame2 = hg_fbm(q2 + 1.3 * hg_noise(q2 * 1.6 + float2(t * 0.4, 0.0)));
    float flame = mix(flame1, flame2, abs(1.0 - 2.0 * f1));
    float corona = smoothstep(0.42, 0.82, flame) * exp(-edge * (10.0 - 4.0 * boost)) * (charge * 0.9 + burst * 1.3 + after * (0.45 + 0.5 * boost));
    float core = exp(-edge * 16.0) * (charge * 0.45 + burst * 2.2 + after * (0.2 + 0.25 * boost));
    float wd = (r - cubeR - since * 0.85) * 45.0;
    float wave = since >= 0.0 ? exp(-wd * wd) * exp(-since * 2.4) * 1.6 : 0.0;
    float flies = 0.0;
    for (int i = 0; i < 12; i++) {
        float fi = float(i);
        float a0 = hg_hash(float2(fi, 1.3)) * 6.2831;
        float speed = 0.18 + hg_hash(float2(fi, 2.7)) * 0.25;
        float cyc = fract(t * speed + hg_hash(float2(fi, 4.1)));
        float rad = cubeR * 1.1 + cyc * (0.3 + hg_hash(float2(fi, 6.3)) * 0.25);
        float2 fp = float2(cos(a0 + cyc * 0.5), sin(a0 + cyc * 0.5)) * rad;
        float2 dv = p - fp;
        float dd = dot(dv, dv);
        float tw = 0.55 + 0.45 * sin(t * (3.0 + hg_hash(float2(fi, 5.5)) * 4.0) + fi * 2.1);
        float life = sin(cyc * 3.14159);
        flies += (exp(-dd * 60000.0) + 0.3 * exp(-dd * 4000.0)) * life * tw;
    }
    flies *= after;
    float2 border = min(float2(position), sz - float2(position)) / (sz.y * 0.22);
    float vignette = smoothstep(0.0, 1.0, min(border.x, border.y));
    float glow = (godRays * 0.85 + corona + core + wave + flies) * vignette;
    float3 light = float3(u.args[6].rgb);
    float3 deep = float3(u.args[7].rgb);
    float3 hue = deep / max(max(deep.r, deep.g), max(deep.b, 0.001));
    float3 warm = mix(hue, light, 0.3);
    float3 hot = mix(light, float3(1.0), 0.55);
    float hotShare = clamp((core + wave + flies) / max(godRays * 0.85 + corona + core + wave + flies, 0.0001), 0.0, 1.0);
    float3 col = mix(warm, hot, hotShare) * min(glow, 1.6);
    float alpha = clamp(glow * 0.45, 0.0, 1.0);
    return half4(half3(min(col, float3(1.0))), half(alpha));
}
