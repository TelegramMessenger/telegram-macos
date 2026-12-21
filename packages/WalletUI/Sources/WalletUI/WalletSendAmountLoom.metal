#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

static float3 walletAmountColor(float packed) {
    float value = round(packed);
    float r = floor(value / 65536.0);
    float g = floor((value - r * 65536.0) / 256.0);
    float b = value - r * 65536.0 - g * 256.0;
    return float3(r, g, b) / 255.0;
}

LOOM_INSTANCE(walletAmountGlyph) {
    float capHalf = u.args[0].x;
    float s = instance.args.z;
    float2 pos = float2(32.0, 32.0) + instance.args.xy;
    float4 box = instance.cellBox;
    float2 origin = float2(pos.x + box.x * s, pos.y - capHalf + (box.y + capHalf) * s);
    float2 size = box.zw * s;
    if (size.x <= 0 || size.y <= 0) { return half4(0); }
    float2 local = (position - origin) / size;
    if (local.x < 0 || local.y < 0 || local.x > 1 || local.y > 1) { return half4(0); }
    float alpha = float(inputs.sample0(instance.cellRect.xy + local * instance.cellRect.zw).a);
    float2 reveal = u.args[1].xy;
    if (reveal.y > reveal.x) {
        alpha *= saturate((position.x - reveal.x) / (reveal.y - reveal.x));
    }
    alpha *= instance.opacity;
    return half4(half3(walletAmountColor(instance.args.w) * alpha), half(alpha));
}

static float walletChatSheenProfile(float s) {
    if (s <= 0.0 || s >= 1.0) { return 0.0; }
    if (s < 0.22) { return 0.18 * s / 0.22; }
    if (s < 0.4) { return 0.18 + 0.42 * (s - 0.22) / 0.18; }
    if (s < 0.5) { return 0.6 + 0.4 * (s - 0.4) / 0.1; }
    if (s < 0.6) { return 1.0 - 0.4 * (s - 0.5) / 0.1; }
    if (s < 0.78) { return 0.6 - 0.42 * (s - 0.6) / 0.18; }
    return 0.18 - 0.18 * (s - 0.78) / 0.22;
}

LOOM_INSTANCE(walletChatGlyph) {
    float s = instance.args.z;
    float2 pos = float2(32.0, 32.0) + instance.args.xy;
    float4 box = instance.cellBox;
    float2 origin = pos + box.xy * s;
    float2 size = box.zw * s;
    if (size.x <= 0 || size.y <= 0) { return half4(0); }
    float2 local = (position - origin) / size;
    if (local.x < 0 || local.y < 0 || local.x > 1 || local.y > 1) { return half4(0); }
    float alpha = float(inputs.sample0(instance.cellRect.xy + local * instance.cellRect.zw).a) * instance.opacity;
    float3 color = walletAmountColor(abs(instance.args.w));
    float mode = instance.args.w < 0 ? 0.0 : u.args[0].y;
    if (mode < 0.5) { return half4(half3(color * alpha), half(alpha)); }
    float2 card = position - float2(32.0, 32.0);
    float sweep = ((card.x - (u.args[0].x - 116.0)) * 224.0 + (card.y + 4.0) * 78.4) / (224.0 * 224.0 + 78.4 * 78.4);
    float light = u.args[0].z * walletChatSheenProfile(sweep);
    if (mode < 1.5) {
        float tint = light * alpha;
        float cover = alpha + tint * (1.0 - alpha);
        return half4(half3(float3(0.3608, 0.8588, 1.0) * tint + color * alpha * (1.0 - tint)), half(cover));
    }
    return half4(half3(color * alpha + light * alpha), half(alpha));
}

static float walletAmountMeltUnpack(half4 packed) {
    return float(packed.r) + float(packed.g) / 255.0;
}

static half4 walletAmountMeltPack(float value) {
    float level = clamp(value, 0.0, 1.0) * 255.0;
    float high = floor(level);
    return half4(half(high / 255.0), half(level - high), 0, 0);
}

LOOM_INSTANCE(walletAmountMeltMask) {
    float4 box = instance.cellBox;
    float2 scale = abs(instance.args.zw);
    float2 origin = instance.args.xy + box.xy * scale;
    float2 size = box.zw * scale;
    if (size.x <= 0 || size.y <= 0) { return half4(0); }
    float2 local = (position - origin) / size;
    if (local.x < 0 || local.y < 0 || local.x > 1 || local.y > 1) { return half4(0); }
    float alpha = float(inputs.sample0(instance.cellRect.xy + local * instance.cellRect.zw).a) * instance.opacity;
    return instance.index < 0.5 ? half4(half(alpha), 0, 0, 0) : half4(0, half(alpha), 0, 0);
}

LOOM_LAYER_EFFECT(walletAmountMeltBlur) {
    float sigma = max(u.args[0].x * u.scale, 0.01);
    int radius = int(ceil(sigma * 3.0));
    float2 direction = u.args[0].yz;
    float total = 0;
    for (int offset = -radius; offset <= radius; offset++) {
        total += exp(-float(offset * offset) / (2.0 * sigma * sigma));
    }
    float2 limit = ceil(u.args[1].xy * u.scale) / u.scale;
    if (position.x >= limit.x || position.y >= limit.y) { return half4(0); }
    float value = 0;
    for (int offset = -radius; offset <= radius; offset++) {
        float2 at = position + direction * float(offset) / u.scale;
        if (at.x >= 0 && at.y >= 0 && at.x < limit.x && at.y < limit.y) {
            half4 texel = layer.sample(at);
            float mask = u.args[0].w > 0 ? walletAmountMeltUnpack(texel) : float(texel.g) + float(texel.r) * (1.0 - float(texel.g));
            value += mask * exp(-float(offset * offset) / (2.0 * sigma * sigma)) / total;
        }
    }
    return walletAmountMeltPack(value);
}

LOOM_LAYER_EFFECT(walletAmountMeltShade) {
    float2 shift = u.args[0].xy;
    float2 at = position - shift;
    float2 limit = ceil(u.args[1].xy * u.scale) / u.scale;
    bool inside = at.x >= -0.5 / u.scale && at.y >= -0.5 / u.scale && at.x <= limit.x + 0.5 / u.scale && at.y <= limit.y + 0.5 / u.scale;
    float value = walletAmountMeltUnpack(layer.sample(at));
    float edge = max(fwidth(value) * 0.5, 1.0 / 1024.0);
    float alpha = inside ? smoothstep(0.42 - edge, 0.42 + edge, value) * u.args[2].w : 0.0;
    float2 reveal = u.args[3].xy;
    if (reveal.y > reveal.x) {
        alpha *= saturate((position.x + u.args[3].z - reveal.x) / (reveal.y - reveal.x));
    }
    return half4(half3(u.args[2].xyz * alpha), half(alpha));
}
