#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

static float walletHash(float2 location) {
    uint2 wrapped = uint2(location) % 289u;
    uint2 hundredths = (wrapped * uint2(12334u, 45621u)) % 100u;
    uint offset = hundredths.x * (hundredths.x + 4532u) + hundredths.y * (hundredths.y + 4532u);
    uint2 numerator = hundredths * 100u + offset;
    uint xHigh = numerator.x / 10000u;
    uint yHigh = numerator.y / 10000u;
    uint xLow = numerator.x % 10000u;
    uint yLow = numerator.y % 10000u;
    uint fraction = ((xHigh * yLow + yHigh * xLow) % 10000u) * 10000u + xLow * yLow;
    return float(fraction % 100000000u) / 100000000.0f;
}

static float walletValueNoise(float2 location) {
    float2 cell = floor(location);
    float2 phase = fract(location);
    float2 smoothed = phase * phase * (3.0f - 2.0f * phase);
    float lower = mix(walletHash(cell), walletHash(cell + float2(1.0f, 0.0f)), smoothed.x);
    float upper = mix(walletHash(cell + float2(0.0f, 1.0f)), walletHash(cell + 1.0f), smoothed.x);
    return mix(lower, upper, smoothed.y);
}

static float3 walletSrgbToLinear(float3 value) {
    float3 c = clamp(value, 0.0f, 1.0f);
    return select(pow((c + 0.055f) / 1.055f, 2.4f), c / 12.92f, c <= 0.04045f);
}

static float3 walletLinearToSrgb(float3 value) {
    float3 y = clamp(value, 0.0f, 1.0f);
    return select(1.055f * pow(y, 1.0f / 2.4f) - 0.055f, 12.92f * y, y <= 0.0031308f);
}

static float3 walletOklab(float3 rgb) {
    float3 linear = walletSrgbToLinear(rgb);
    float3 lms = float3(
        0.4122214708f * linear.r + 0.5363325363f * linear.g + 0.0514459929f * linear.b,
        0.2119034982f * linear.r + 0.6806995451f * linear.g + 0.1073969566f * linear.b,
        0.0883024619f * linear.r + 0.2817188376f * linear.g + 0.6299787005f * linear.b);
    float3 root = sign(lms) * pow(abs(lms), 1.0f / 3.0f);
    float lightness = 0.2104542553f * root.x + 0.7936177850f * root.y - 0.0040720468f * root.z;
    float a = 1.9779984951f * root.x - 2.4285922050f * root.y + 0.4505937099f * root.z;
    float b = 0.0259040371f * root.x + 0.7827717662f * root.y - 0.8086757660f * root.z;
    return float3(lightness, sqrt(a * a + b * b), atan2(b, a));
}

static float3 walletOklchLinear(float lightness, float chroma, float hue) {
    float a = chroma * cos(hue);
    float b = chroma * sin(hue);
    float l = lightness + 0.3963377774f * a + 0.2158037573f * b;
    float m = lightness - 0.1055613458f * a - 0.0638541728f * b;
    float s = lightness - 0.0894841775f * a - 1.2914855480f * b;
    float3 cube = float3(l * l * l, m * m * m, s * s * s);
    return float3(
        4.0767416621f * cube.x - 3.3077115913f * cube.y + 0.2309699292f * cube.z,
        -1.2684380046f * cube.x + 2.6097574011f * cube.y - 0.3413193965f * cube.z,
        -0.0041960863f * cube.x - 0.7034186147f * cube.y + 1.7076147010f * cube.z);
}

static float3 walletGiftSurface(float3 rgb, float4 tint, float4 levels, float4 reference) {
    float3 input = clamp(rgb * float3(1.05933f, 0.912212f, 0.968627f), 0.0f, 1.0f);
    float3 source = walletOklab(input);
    float position = clamp((source.x - reference.y) / (reference.z - reference.y), -2.0f, 3.0f);
    float own = levels.x - 0.02f + position * (levels.y - levels.x);
    float lightness = clamp(source.x + (own - source.x) * tint.w + levels.w, 0.05f, 0.97f);
    float chroma = min(source.y * tint.y, tint.z * source.y / 0.173f) * (1.0f - tint.w) + levels.z * tint.w;
    float3 linear = walletOklchLinear(lightness, chroma, tint.x);
    for (int attempt = 0; attempt < 12 && any(linear < -0.001f || linear > 1.001f); attempt++) {
        chroma *= 0.85f;
        linear = walletOklchLinear(lightness, chroma, tint.x);
    }
    return walletLinearToSrgb(linear);
}

LOOM_FILL(walletCardTexture) {
    float pixelHeight = ceil(u.size.y * u.scale);
    float2 pixel = floor(position * u.scale);
    pixel.y = pixelHeight - 1.0f - pixel.y;
    float2 location = pixel / pixelHeight * float2(244.5f, 129.0f);
    float mottle = 0.5f * walletValueNoise(location) + 0.25f * walletValueNoise(2.0f * location) +
        0.125f * walletValueNoise(4.0f * location) + 0.0625f * walletValueNoise(8.0f * location);
    float grain = walletValueNoise(pixel * 1.7f);
    float value = round(clamp(0.5f + (mottle - 0.5f) * 0.06f + (grain - 0.5f) * 0.03f, 0.0f, 1.0f) * 1024.0f) / 1024.0f;
    float3 base = u.args[0].rgb;
    float3 overlay = clamp(select(1.0f - 2.0f * (1.0f - base) * (1.0f - value), 2.0f * base * value, base < 0.5f), 0.0f, 1.0f);
    if (u.args[3].x > 0.5f) {
        overlay = clamp(walletGiftSurface(overlay, u.args[1], u.args[2], u.args[3]), 0.0f, 1.0f);
    }
    return half4(half3(floor(overlay * 255.0f) / 255.0f), 1.0h);
}

static float2 walletPointerSurface(float4 pointer) {
    return clamp(float2(pointer.x + pointer.w / 0.30f, -pointer.y), -1.0f, 1.0f);
}

static float walletChipDistance(float2 local, float2 halfSize, float radius) {
    float2 q = abs(local) - (halfSize - radius);
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - radius;
}

static float2 walletChipNormal(float2 local, float2 halfSize, float radius) {
    float2 q = abs(local) - (halfSize - radius);
    float2 n = min(q.x, q.y) > 0 ? normalize(q) : (q.x > q.y ? float2(1, 0) : float2(0, 1));
    return select(n, -n, local < 0);
}

LOOM_FILL(walletChip) {
    float2 chipScale = u.args[0].xy / float2(50, 38);
    float2 cp = (position - u.args[0].z) / chipScale + float2(266.5f, 80);
    float2 local = cp - float2(293.5f, 101);
    float2 halfSize = float2(25, 19);
    float d = walletChipDistance(local, halfSize, 9);
    if (d >= 2) return half4(0);
    float2 normal = walletChipNormal(local, halfSize, 9);
    float aa = max(0.001f, 0.6f * dot(abs(normal), 1.0f / (chipScale * u.scale)));
    float socket = d < 0 ? 0 : (1 - smoothstep(0.0f, 1.2f, d)) * 0.10f;
    float2 q = local / halfSize;
    float brush = inputs.sample0(cp * float2(0.012f, 1.4f)).r;
    float fine = inputs.sample0(cp * float2(0.03f, 3.1f)).r;
    float grain = dot(float2(brush, fine) - 0.5f, float2(0.020f, 0.014f));
    float inner = walletChipDistance(local, halfSize - 1, 8);
    float2 uv = (cp - float2(282.5f, 90)) / 22.0f;
    float ink = inputs.sample1(uv).r;
    float lip = inputs.sample1(uv - float2(0, 1.0f / 22.0f)).r * (1 - ink);
    float upper = inputs.sample1(uv + float2(0, 0.55f / 22.0f)).r;
    float2 surface = walletPointerSurface(u.args[1]);
    float horizon = 0.10f + 0.55f * surface.y - 0.18f * surface.x;
    float sky = 1 - smoothstep(horizon - 0.55f, horizon + 0.85f, q.y + 0.18f * q.x);
    float3 color = (float3(0.66f, 0.78f, 0.93f) + float3(0.295f, 0.195f, 0.07f) * sky) * (1 + grain);
    float slide = 0.1f + 0.95f * surface.x - 0.55f * surface.y + 0.12f * sin(u.args[4].x * 0.45f);
    float t = (q.x - 0.45f * q.y) / length(float2(1, 0.45f)) - slide;
    float sheen = exp(-t * t / 0.3025f) * 0.22f + exp(-t * t / 0.01f) * (0.30f + grain * 6);
    color = mix(color, float3(1), sheen);
    color = mix(color, float3(0.98f, 0.99f, 1), smoothstep(-5.0f, 0.0f, inner) * 0.18f);
    float2 light = normalize(float2(-0.55f, -0.85f) + float2(-0.7f, 0.6f) * surface);
    float lightDot = dot(normal, light);
    color -= smoothstep(-1.3f, -0.1f, inner) * 0.12f * lightDot;
    float3 weight = float3(0.2126f, 0.7152f, 0.0722f);
    float3 tint = u.args[3].rgb - dot(weight, u.args[3].rgb);
    float tintLength = length(tint);
    if (tintLength > 1e-4f && u.args[3].w > 0) {
        float luma = dot(weight, color);
        color = mix(color, saturate(luma + tint * (length(color - luma) / tintLength)), u.args[3].w);
    }
    color = mix(color, float3(0.90f, 0.93f, 0.96f), lip);
    color = mix(color, float3(0.459f, 0.486f, 0.514f) * (0.80f + 0.20f * upper), ink);
    color = mix(saturate(color), u.args[2].rgb * (0.92f + 0.16f * lightDot), smoothstep(-1 - aa, -1 + aa, d));
    float cover = 1 - smoothstep(-aa, aa, d);
    return half4(round(saturate(float4(color * cover, cover + socket * (1 - cover))) * 255) / 255);
}

LOOM_FILL(walletCardClear) {
    return half4(0);
}

static float3 walletMaterial(float3 linear) {
    float3 v = max(linear, 0.0f);
    float3 encoded = select(1.055f * pow(v, 1.0f / 2.4f) - 0.055f, v * 12.92f, v <= 0.0031308f);
    float luminance = dot(encoded, float3(0.2126f, 0.7152f, 0.0722f));
    return clamp(luminance + (encoded - luminance) * 1.6f, 0.0f, 1.0f);
}

static float3 walletBevelLevel(float step, float3 base, float4 tint, float4 levels, float4 reference) {
    float weight = 0.03f + 0.26f * max(step / 256.0f, 0.0f);
    float3 lit = walletMaterial(base + float3(0.10f, 0.36f, 0.85f) * weight);
    float3 material = walletMaterial(base);
    if (reference.x > 0.5f) {
        lit = walletGiftSurface(lit, tint, levels, reference);
        material = walletGiftSurface(material, tint, levels, reference);
    }
    return clamp(round((lit - material) * 0.725f * 255.0f), 0.0f, 255.0f);
}

static float2 walletBevelNormal(float2 point, float2 halfSize, float radius) {
    float2 q = abs(point) - (halfSize - radius);
    float2 normal = (q.x > 0.0f && q.y > 0.0f) ? q / length(q) : (q.x > q.y ? float2(1, 0) : float2(0, 1));
    return select(normal, -normal, point < 0.0f);
}

LOOM_FILL(walletCardBevel) {
    float2 size = u.size;
    float2 point = (position * u.scale) / u.targetSize * size - size * 0.5f;
    float2 halfSize = size * 0.5f;
    float radius = min(20.0f * size.x / 336.0f, min(halfSize.x, halfSize.y));
    float2 surface = walletPointerSurface(u.args[0]);
    float2 light = normalize(float2(-0.45f - 0.9f * surface.x, -0.9f + 0.7f * surface.y));
    float lightDot = clamp(dot(walletBevelNormal(point, halfSize, radius), light), 0.0f, 1.0f);
    float step = round(lightDot * 256.0f);
    float3 base = u.args[1].rgb;
    float mixAmount = u.args[1].w;
    float3 level;
    if (mixAmount <= 0.0005f) {
        level = walletBevelLevel(step, base, u.args[2], u.args[3], u.args[4]);
    } else if (mixAmount >= 0.9995f) {
        level = walletBevelLevel(step, base, u.args[5], u.args[6], u.args[7]);
    } else {
        float3 from = walletBevelLevel(step, base, u.args[2], u.args[3], u.args[4]);
        float3 to = walletBevelLevel(step, base, u.args[5], u.args[6], u.args[7]);
        level = clamp(round(from + (to - from) * mixAmount), 0.0f, 255.0f);
    }
    return half4(half3(level / 255.0f), 1.0h);
}

LOOM_FILL(walletCardSpokes) {
    float2 delta = position * u.scale - u.targetSize * 0.5f;
    float distance = abs(abs(atan2(delta.y, delta.x)) / (2.0f * M_PI_F) - 0.25f);
    float level = floor(clamp(255.5f - 255.0f * distance / u.args[0].x, 0.0f, 255.5f));
    return half4(half(level / 255.0f));
}

static float walletNormalCdf(float x) {
    float t = 1.0f / (1.0f + 0.2316419f * abs(x));
    float poly = t * (0.319381530f + t * (-0.356563782f + t * (1.781477937f + t * (-1.821255978f + t * 1.330274429f))));
    float tail = 0.3989422804f * exp(-0.5f * x * x) * poly;
    return x >= 0.0f ? 1.0f - tail : tail;
}

static float walletRoundRectDistance(float2 point, float2 size, float radius) {
    float2 q = abs(point - size * 0.5f) - (size * 0.5f - radius);
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - radius;
}

LOOM_FILL(walletCardRim) {
    float pad = u.args[0].x * u.scale;
    float2 size = u.size * u.scale - 2.0f * pad;
    float unit = size.x / 336.0f;
    float2 point = position * u.scale - pad;
    float radius = 20.0f * unit;
    float2 offset = float2(0.5299192642f, 0.8480480962f) * unit;
    return half4(0.0h, 0.0h, 0.0h, half(0.16f * walletNormalCdf(walletRoundRectDistance(point - offset, size, radius) / unit)));
}
