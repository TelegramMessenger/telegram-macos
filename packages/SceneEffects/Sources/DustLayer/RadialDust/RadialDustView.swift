import Foundation
import LoomGeometry
import SceneSimulation

public struct RadialDustProgram {
    public static let vertex = "panelVertex"
    public static let fragment = "panelFragment"
    public static let defaultCellSize: CGFloat = 1.25

    public let instances: Int
    private let reach: Float
    private let rect: SIMD4<Float>
    private let center: SIMD4<Float>

    public init?(panel: CGRect, origin: CGPoint, cellSize: CGFloat) {
        guard let grid = DustGrid(size: panel.size, block: cellSize, limit: 1_048_576) else { return nil }
        let dx = max(abs(panel.minX - origin.x), abs(panel.maxX - origin.x))
        let dy = max(abs(panel.minY - origin.y), abs(panel.maxY - origin.y))
        reach = Float(hypot(dx, dy))
        guard reach.isFinite, Float(panel.minX).isFinite, Float(panel.minY).isFinite,
              Float(origin.x).isFinite, Float(origin.y).isFinite else { return nil }
        instances = grid.count + 1
        rect = SIMD4(Float(panel.minX), Float(panel.minY), Float(panel.width), Float(panel.height))
        center = SIMD4(Float(origin.x), Float(origin.y), Float(grid.columns), Float(grid.rows))
    }

    public func uniforms(size: CGSize, elapsed: Double) -> [SIMD4<Float>]? {
        guard size.width > 0, size.height > 0, size.width <= 65536, size.height <= 65536,
              elapsed >= 0, Float(elapsed).isFinite else { return nil }
        return [SIMD4(Float(size.width), Float(size.height), Float(elapsed), reach), rect, center]
    }
    public static func opacity(elapsed: Double, animated: Bool) -> Double {
        DustClock.fade(elapsed: elapsed, particles: animated)
    }

    public static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Pixel { float4 position [[position]]; float2 uv; float alpha; float solid [[flat]]; };
    uint pcg(uint value) {
        uint state = value * 747796405u + 2891336453u;
        uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
        return (word >> 22u) ^ word;
    }
    uint cellSeed(uint2 cell) { return pcg(cell.x ^ pcg(cell.y ^ 0x9e3779b9u)); }
    float random(uint seed, uint stream) { return float(pcg(seed ^ pcg(stream))) * (1.0 / 4294967296.0); }
    float noise(float2 p) {
        int2 cell = int2(floor(p));
        float2 f = fract(p);
        f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        return mix(mix(random(cellSeed(uint2(cell)), 31u), random(cellSeed(uint2(cell + int2(1, 0))), 31u), f.x), mix(random(cellSeed(uint2(cell + int2(0, 1))), 31u), random(cellSeed(uint2(cell + int2(1, 1))), 31u), f.x), f.y);
    }
    float2 curl(float2 p) {
        float e = 0.08;
        return float2(noise(p + float2(0, e)) - noise(p - float2(0, e)), noise(p - float2(e, 0)) - noise(p + float2(e, 0))) / (2.0 * e);
    }
    float2 cellBase(float2 cell, float2 grid, constant float4 *u) {
        uint seed = cellSeed(uint2(cell));
        return u[1].xy + (cell + float2(0.1 + random(seed, 2u) * 0.8, 0.1 + random(seed, 3u) * 0.8)) / grid * u[1].zw;
    }
    float releaseTime(float2 base, uint seed, constant float4 *u) {
        float fraction = clamp(length(base - u[2].xy) / max(1.0, u[0].w), 0.0, 1.0);
        return -log(1.0 - fraction * (1.0 - exp(-1.8))) / 1.8 * 0.4 + 0.01 + random(seed, 7u) * 0.06;
    }
    vertex Pixel panelVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant float4 *u [[buffer(0)]]) {
        float2 grid = u[2].zw;
        uint index = iid == 0 ? 0 : iid - 1;
        float2 cell = float2(index % uint(grid.x), index / uint(grid.x));
        uint seed = cellSeed(uint2(cell));
        float2 corner = float2(vid & 1, (vid >> 1) & 1);
        float2 base = cellBase(cell, grid, u);
        float2 offset = base - u[2].xy;
        float distance = length(offset);
        float arrival = releaseTime(base, seed, u);
        float age = max(0.0, u[0].z - arrival) * 2.0;
        float angle = (random(seed, 4u) * 2.0 - 1.0) * 0.523598776;
        float2 radial = distance > 0.001 ? offset / distance : float2(1, 0);
        float2 direction = float2(radial.x * cos(angle) - radial.y * sin(angle), radial.x * sin(angle) + radial.y * cos(angle));
        float speed = 190.0 * mix(0.4, 1.6, random(seed, 5u));
        float drag = mix(1.4, 6.0, random(seed, 8u));
        float travel = (1.0 - exp(-age * drag)) / drag;
        float2 motion = direction * speed * travel;
        float2 phase = float2(random(seed, 11u), random(seed, 12u)) * 128.0;
        float2 turbulence = float2(0);
        float stepTime = age / 6.0;
        for (uint i = 0; i < 6; i++) {
            float t = (float(i) + 0.5) * stepTime;
            float2 position = base + direction * speed * (1.0 - exp(-t * drag)) / drag + turbulence;
            float2 field = curl(position * 0.035 + phase + float2(t * 0.7, -t * 0.4));
            field += curl(position * 0.09 + phase * 1.7 + t * 0.8) * 0.35;
            turbulence += field * 85.0 * smoothstep(0.0, 0.18, t) * stepTime;
        }
        motion += turbulence;
        motion.y -= mix(12.0, 30.0, random(seed, 13u)) * age * age;
        float life = mix(0.32, 0.60, random(seed, 9u));
        float fade = 1.0 - smoothstep(life * 0.15, life, age);
        float shrink = sqrt(fade);
        float2 point = base + motion + (corner - 0.5) * u[1].zw / grid * shrink * mix(0.5, 1.6, random(seed, 6u));
        if (iid == 0) point = u[1].xy + corner * u[1].zw;
        Pixel out;
        out.position = float4(point.x / u[0].x * 2.0 - 1.0, 1.0 - point.y / u[0].y * 2.0, 0, 1);
        out.uv = iid == 0 ? corner : (base - u[1].xy) / u[1].zw;
        out.solid = iid == 0 ? 1.0 : 0.0;
        out.alpha = iid == 0 ? 1.0 : fade * step(arrival, u[0].z);
        return out;
    }
    fragment float4 panelFragment(Pixel in [[stage_in]], texture2d<float> image [[texture(0)]], constant float4 *u [[buffer(0)]]) {
        constexpr sampler sampling(filter::nearest, address::clamp_to_edge);
        float alpha = in.alpha;
        if (in.solid > 0.5) {
            float2 grid = u[2].zw;
            float2 cell = min(floor(in.uv * grid), grid - 1.0);
            uint seed = cellSeed(uint2(cell));
            float2 base = cellBase(cell, grid, u);
            float arrival = releaseTime(base, seed, u);
            alpha *= 1.0 - step(arrival, u[0].z);
        }
        return image.sample(sampling, in.uv) * alpha;
    }
    """
}
