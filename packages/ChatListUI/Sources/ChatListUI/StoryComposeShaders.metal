#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

float storyComposeSmoothMin(float a, float b, float k) {
    float h = pow(clamp(0.5 + 0.5 * (a - b) / k, 0.0, 1.0), 0.6);
    return mix(a, b, h) - k * h * (1.0 - h);
}

LOOM_FILL(storyComposeBlob) {
    float offset = u.args[0].x;
    float emptyAvatar = u.args[1].x;
    float3 accent = float3(u.args[2].rgb);
    float3 top = float3(u.args[3].rgb);
    float3 bottom = float3(u.args[4].rgb);
    float2 resolution = u.size * u.scale;
    float2 coord = float2(position.x * u.scale, resolution.y - position.y * u.scale);
    float aspect = resolution.x / resolution.y;
    float2 point = coord / resolution * 2.0 - 1.0;
    point.x *= aspect;
    float2 primary = float2(85.0 / 30.0, 0.0);
    float2 secondary = float2((85.0 - offset) / 30.0, 0.0);
    float primarySize = mix(60.0, 52.0 * (0.96 + clamp((offset - 20.0) / 10.0, 0.0, 1.0) * 0.04), emptyAvatar);
    float secondaryBase = mix(0.68, 0.62, emptyAvatar);
    float secondaryScale = offset < 20.0
        ? secondaryBase + offset / 20.0 * 0.2
        : clamp(max(secondaryBase + 0.2, offset / 75.0), 0.0, 1.0);
    float binding = 0.45 * (1.0 + 1.1 * smoothstep(0.0, 2.0, length(primary - secondary)));
    float primaryDistance = length(point - primary);
    float secondaryDistance = length(point - secondary);
    float shape = storyComposeSmoothMin(storyComposeSmoothMin(1.0, primaryDistance - primarySize / 60.0, binding),
                                        secondaryDistance - 55.0 * secondaryScale / 60.0, binding);
    float aa = 2.0 / resolution.y;
    float alpha = 1.0 - smoothstep(-aa, aa, shape);
    float influence = 1.0 - smoothstep(-aa, aa, primaryDistance - primarySize / 60.0 * 1.2);
    if (emptyAvatar > 0.5) {
        float cutRadius = (60.0 + clamp((offset - 48.0) / 20.0, 0.0, 1.0) * 14.0) / 60.0;
        float featheredDistance = length(point - float2(primary.x * 1.131, 0.0));
        float feather = smoothstep(cutRadius - 0.21, cutRadius + 0.21, featheredDistance);
        float rightFade = 1.0 - smoothstep(0.0, 0.22, point.x - 0.94 * aspect);
        alpha *= mix(1.0, feather, influence) * rightFade * clamp(offset / 10.0, 0.0, 1.0);
    } else {
        float hole = smoothstep(-aa, aa, primaryDistance - 58.0 / 60.0);
        alpha *= mix(1.0, hole, influence);
    }
    float2 fraction = coord / resolution;
    float accentFraction = 1.0 - clamp((fraction.x - 0.5) / 0.34, 0.0, 1.0);
    float3 color = mix(mix(bottom, top, fraction.y), accent, accentFraction);
    return half4(half3(color * alpha), half(alpha));
}
