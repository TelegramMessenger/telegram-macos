#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

static float2 walletStickerArc(float t, float angle, float curl) {
    float r = curl / max(angle, 0.001f);
    if (t <= curl) {
        float a = t / r;
        return float2(r * sin(a), r * (1.0f - cos(a)));
    }
    return float2(r * sin(angle), r * (1.0f - cos(angle))) + (t - curl) * float2(cos(angle), sin(angle));
}

static float4 walletStickerSample(LoomShaderInputs inputs, float4 frame, float border, float lod, float2 position) {
    float2 uv = (position - frame.xy) / frame.z;
    float4 a = float4(inputs.sample1(uv, lod));
    float4 b = float4(inputs.sample0(uv, lod)) * border;
    return a + b * (1.0f - a.a);
}

LOOM_FILL(walletStickerWave) {
    position = position * u.scale / u.targetSize * u.size;
    float4 frame = u.args[0];
    float front = u.args[1].x;
    float angle = u.args[1].y;
    float shadow = u.args[1].z;
    float border = u.args[1].w;
    float lod = max(0.0f, log2(u.args[2].x / max(frame.z * u.scale, 1.0f)));
    float side = frame.z;
    float hinge = frame.y + front * side;
    if (position.y <= hinge || angle <= 0.0005f) {
        return half4(walletStickerSample(inputs, frame, border, lod, position));
    }

    float2 center = frame.xy + 0.5f * side;
    float camera = 2.8f * side;
    float curl = 0.3f * side;
    float reach = max(frame.w - hinge, 0.0f);
    float2 tip = walletStickerArc(reach, angle, curl);

    float4 color = float4(0.0f);
    float tipY = center.y + (hinge + tip.x - center.y) * camera / (camera - tip.y);
    if (position.y <= tipY) {
        float lo = 0.0f, hi = reach;
        for (int i = 0; i < 18; i++) {
            float mid = 0.5f * (lo + hi);
            float2 a = walletStickerArc(mid, angle, curl);
            float y = center.y + (hinge + a.x - center.y) * camera / (camera - a.y);
            if (y < position.y) { lo = mid; } else { hi = mid; }
        }
        float t = 0.5f * (lo + hi);
        float2 a = walletStickerArc(t, angle, curl);
        float m = camera / (camera - a.y);
        color = walletStickerSample(inputs, frame, border, lod, float2(center.x + (position.x - center.x) / m, hinge + t));
        float theta = angle * min(t / curl, 1.0f);
        float lambert = (0.45f * sin(theta) + 0.89f * cos(theta)) / 0.89f;
        float glint = (theta - 0.26f) / 0.09f;
        float gloss = exp(-glint * glint) * smoothstep(0.2f, 0.4f, angle) * 0.5f;
        color.rgb = min(color.rgb * lambert + gloss * color.a, float3(color.a));
    }

    if (shadow > 0.001f) {
        const float k = 0.5f;
        if (position.y < hinge + tip.x + k * tip.y) {
            float lo = 0.0f, hi = reach;
            for (int i = 0; i < 18; i++) {
                float mid = 0.5f * (lo + hi);
                float2 a = walletStickerArc(mid, angle, curl);
                if (hinge + a.x + k * a.y < position.y) { lo = mid; } else { hi = mid; }
            }
            float t = 0.5f * (lo + hi);
            float z = walletStickerArc(t, angle, curl).y;
            float blur = 0.5f + 0.16f * z;
            float spin = 6.2831853f * fract(52.9829189f * fract(dot(position * 3.0f, float2(0.06711056f, 0.00583715f))));
            float alpha = 0.0f;
            for (int i = 0; i < 16; i++) {
                float r = sqrt((float(i) + 0.5f) / 16.0f) * blur;
                float a = float(i) * 2.3999632f + spin;
                alpha += walletStickerSample(inputs, frame, border, lod, float2(position.x, hinge + t) + r * float2(cos(a), sin(a))).a;
            }
            alpha *= shadow * 0.5f / 16.0f * smoothstep(0.0f, 4.0f, z);
            color += (1.0f - color.a) * float4(0.0f, 0.0f, 0.0f, alpha);
        }
    }
    return half4(color);
}
