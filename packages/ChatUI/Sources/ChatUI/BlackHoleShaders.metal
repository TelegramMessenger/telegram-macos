#include "../../../Loom/Sources/LoomUI/Shaders/LoomShaderHeader.metal"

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
