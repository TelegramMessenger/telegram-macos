#include <metal_stdlib>

using namespace metal;

struct ThemeDissolveUniforms {
    float viewWidth;
    float viewHeight;
    float columns;
    float rows;
    float block;
    float time;
    float sweep;
    float jitter;
    float ragged;
    float drag;
    float kick;
    float lifeMin;
    float lifeMax;
    float seed;
    float windX;
    float windY;
    float speckFraction;
    float vanish;
    float mirror;
    float radial;
    float originX;
    float originY;
};

struct ThemeDissolveOut {
    float4 position [[position]];
    float2 uv;
    float alpha;
    float glow;
};

constant static float2 themeDissolveCorners[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

static float themeDissolveHash(uint n) {
    n = (n << 13U) ^ n;
    n = n * (n * n * 15731U + 789221U) + 1376312589U;
    return float(n & 0x7fffffffU) / float(0x7fffffff);
}

static float themeDissolveNoise(float x, uint salt) {
    float cell = floor(x);
    float f = x - cell;
    uint i = uint(int(cell) + 4096);
    float a = themeDissolveHash(i * 7U + salt);
    float b = themeDissolveHash((i + 1U) * 7U + salt);
    float u = f * f * (3.0 - 2.0 * f);
    return mix(a, b, u);
}

vertex ThemeDissolveOut themeDissolveVertex(
    constant ThemeDissolveUniforms &u [[ buffer(0) ]],
    uint vid [[ vertex_id ]],
    uint iid [[ instance_id ]]
) {
    ThemeDissolveOut out;
    uint columns = uint(u.columns);
    uint column = iid % columns;
    uint row = iid / columns;
    float2 size = float2(u.viewWidth, u.viewHeight);
    float2 cell = float2(float(column), float(row));
    float2 corner = themeDissolveCorners[vid];
    float2 origin = cell * u.block;
    float2 normalized = (cell + 0.5) / float2(u.columns, u.rows);
    float side = u.mirror > 0.5 ? -1.0 : 1.0;
    float across = u.mirror > 0.5 ? 1.0 - normalized.x : normalized.x;
    float2 windForce = float2(u.windX * side, u.windY);
    float2 bias = float2(-0.3 * side, 0.45);

    uint salt = uint(u.seed);
    uint key = iid * 8U + salt;
    float r0 = themeDissolveHash(key);
    float r1 = themeDissolveHash(key + 1U);
    float r2 = themeDissolveHash(key + 2U);
    float r3 = themeDissolveHash(key + 3U);
    float r4 = themeDissolveHash(key + 4U);
    float r5 = themeDissolveHash(key + 5U);

    float wave = themeDissolveNoise((normalized.y + across * 0.35) * 5.0, salt + 11U) * 0.65 + themeDissolveNoise(normalized.y * 19.0 - across * 3.0, salt + 29U) * 0.35 - 0.5;
    float front = 0.64 * (1.0 - across) + u.ragged * wave + u.jitter * r0;
    if (u.radial > 0.5) {
        float2 origin2 = float2(u.originX, u.originY);
        float2 rel = (cell + 0.5) * u.block - origin2;
        float far = max(max(length(origin2), length(origin2 - float2(size.x, 0.0))), max(length(origin2 - float2(0.0, size.y)), length(origin2 - size)));
        float distance01 = length(rel) / max(far, 1.0);
        float2 outward = length(rel) > 0.001 ? rel / length(rel) : float2(0.0, 1.0);
        float turn = atan2(rel.y, rel.x) / 6.2831853 + 0.5;
        float ring = themeDissolveNoise(turn * 11.0, salt + 41U) * 0.6 + themeDissolveNoise(turn * 37.0 + distance01 * 4.0, salt + 53U) * 0.4 - 0.5;
        front = 0.64 * distance01 + u.ragged * ring + u.jitter * r0;
        windForce = outward * 520.0;
        bias = outward * 0.55;
    }
    float span = 0.64 + u.ragged + u.jitter;
    float moment = clamp((front + u.ragged * 0.5) / span, 0.0, 1.0);
    float departure = u.sweep * moment;
    float age = u.time - departure;

    float2 center = origin + 0.5 * u.block;
    float scale = 1.0;
    float alpha = 1.0;
    float glow = 0.0;

    bool speck = themeDissolveHash(key + 6U) < u.speckFraction;
    if (age > 0.0 && !speck) {
        float vanish = u.vanish * (0.7 + 0.6 * r1);
        float progress = age / vanish;
        if (progress >= 1.0) {
            out.position = float4(-2.0, -2.0, 0.0, 1.0);
            out.uv = float2(0.0);
            out.alpha = 0.0;
            out.glow = 0.0;
            return out;
        }
        center += normalize(windForce) * (4.0 * progress * progress);
        scale = 1.0 - progress * progress;
        alpha = 1.0 - progress;
        glow = (1.0 - progress) * 0.12;
    } else if (age > 0.0) {
        float life = mix(u.lifeMin, u.lifeMax, r1);
        float progress = age / life;
        if (progress >= 1.0) {
            out.position = float4(-2.0, -2.0, 0.0, 1.0);
            out.uv = float2(0.0);
            out.alpha = 0.0;
            out.glow = 0.0;
            return out;
        }
        float angle = r2 * 6.2831853;
        float2 kick = float2(cos(angle), sin(angle)) * u.kick * (0.35 + 0.65 * r3) + bias * u.kick;
        float2 wind = windForce * (0.6 + 0.8 * r4);
        float k = u.drag;
        float2 terminal = wind / k;
        float settle = (1.0 - exp(-k * age)) / k;
        float2 drift = terminal * age + (kick - terminal) * settle;
        float sway = 9.0 * progress * progress;
        drift += float2(sin(age * 5.3 + r5 * 6.2831853), cos(age * 4.1 + r1 * 6.2831853)) * sway;
        center += drift;
        scale = mix(1.5, 0.25, smoothstep(0.0, 1.0, progress));
        alpha = 1.0 - smoothstep(0.3, 1.0, progress);
        glow = (1.0 - smoothstep(0.0, 0.35, progress)) * 0.22;
    }

    float2 position = center + (corner - 0.5) * u.block * scale;
    out.position = float4(position / size * 2.0 - 1.0, 0.0, 1.0);
    float2 local = (origin + corner * u.block) / size;
    out.uv = float2(local.x, 1.0 - local.y);
    out.alpha = alpha;
    out.glow = glow;
    return out;
}

fragment half4 themeDissolveFragment(
    ThemeDissolveOut in [[ stage_in ]],
    texture2d<half, access::sample> snapshot [[ texture(0) ]]
) {
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    half4 color = snapshot.sample(linearSampler, in.uv);
    color.rgb = min(color.rgb + half3(half(in.glow)) * color.a, color.a);
    return color * half(in.alpha);
}
