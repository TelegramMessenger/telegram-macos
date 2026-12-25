import Foundation

struct SvgEffect {
    typealias Light = SIMD4<Float>

    enum Source {
        case graphic, alpha, step(Int)
    }

    enum Joint: String {
        case over, `in`, out, atop, xor, lighter
    }

    enum Kind {
        case merge, tile(SvgBox), move(SvgPoint), blur(Double, isHigh: Bool), spread(SvgPoint, isWider: Bool), flood(SvgTint), tint(SvgTint)
        case join(Joint), sum(Light), blend(SvgBlend), colors([Light]), levels(() -> [[Float]])
    }

    let kind: Kind, sources: [Source], box: SvgBox, isLinear: Bool

    var reach: SvgPoint? {
        switch kind {
        case .tile: return nil
        case let .move(offset): return svgSize(offset) + 1
        case let .blur(size, isHigh): return isHigh ? SvgPoint(0, size * 3 + 2) : SvgPoint(size * 3 + 2, 0)
        case let .spread(size, _): return size + 1
        default: return .zero
        }
    }

    var fillsItsBox: Bool {
        switch kind {
        case .tile, .flood: return true
        case let .sum(k): return k.w > 0
        case let .colors(parts): return parts[4].w > 0
        case .levels: return true
        default: return false
        }
    }

    static func develop(_ steps: [SvgEffect], _ graphic: SvgFilm, _ store: SvgStore) -> SvgFilm? {
        var films: [SvgFilm?] = [graphic, nil], uses = [Int](repeating: 0, count: steps.count + 2)
        func index(_ source: Source) -> Int {
            switch source {
            case .graphic: return 0
            case .alpha: return 1
            case let .step(step): return step + 2
            }
        }
        for (step, effect) in steps.enumerated() { for source in effect.sources { uses[index(source)] = step } }
        if steps.contains(where: { $0.sources.contains { index($0) == 1 } }) { films[1] = graphic.mapped { Light(0, 0, 0, $0.w) } }
        for (step, effect) in steps.enumerated() {
            guard store.allows(16 + effect.sources.count * 16) else { return nil }
            var inputs: [SvgFilm] = []
            for source in effect.sources.map(index) {
                guard let film = films[source]?.converted(isLinear: effect.isLinear) else { return nil }
                films[source] = film
                inputs.append(film)
            }
            for source in effect.sources.map(index) where uses[source] == step { films[source] = nil }
            guard let film = effect.film(inputs, store) else { return nil }
            films.append(film)
        }
        return films[films.count - 1]?.converted(isLinear: false)
    }

    private func film(_ inputs: [SvgFilm], _ store: SvgStore) -> SvgFilm? {
        switch kind {
        case .merge: return inputs.dropFirst().reduce(inputs.first?.mapped(in: box) { $0 } ?? SvgFilm(SvgBox(0 ..< 0, 0 ..< 0), isLinear: isLinear, store) { _ in }) { below, film in
                below.flatMap { film.joined($0, in: $0.box.union(film.box.clamped(to: box))) { $0 + $1 * (1 - $0.w) } }
            }
        case let .tile(tile): return inputs[0].tiled(tile, in: box)
        case let .move(offset): return inputs[0].moved(offset, in: box)
        case let .blur(size, isHigh): return inputs[0].blurredAndTurned(size, into: isHigh ? box.rows : box.columns)
        case let .spread(size, isWider): return inputs[0].spread(size, isWider: isWider, in: box)
        case let .tint(tint):
            let color = light(tint)
            return inputs[0].mapped(in: box) { color * $0.w }
        case let .flood(tint):
            let level = SvgFilm.level(light(tint))
            return SvgFilm(tint.w > 0 ? box : SvgBox(0 ..< 0, 0 ..< 0), isLinear: isLinear, store, cost: 1) { pixels in for index in pixels.indices { pixels[index] = level } }
        case let .join(joint): return joined(inputs, joint)
        case let .sum(k): return inputs[0].joined(inputs[1], in: k.w > 0 ? box : inputs[0].box.union(inputs[1].box).clamped(to: box)) { first, second in
                let part = first * second * k.x + first * k.y
                return part + second * k.z + k.w
            }
        case let .blend(blend): return inputs[0].joined(inputs[1], in: inputs[0].box.union(inputs[1].box).clamped(to: box), blend.mixed)
        case let .colors(parts):
            return inputs[0].changed(in: box, fillsBox: fillsItsBox) { light in
                let color = light.w > 0 ? light / light.w : .zero, first = parts[0] * color.x + parts[1] * color.y, second = parts[2] * color.z + parts[3] * light.w
                return Self.solid(first + second + parts[4])
            }
        case let .levels(tables):
            guard store.allows(256) else { return nil }
            let tables = tables()
            return inputs[0].changed(in: box, fillsBox: tables[3][0] > 0) { light in
                func level(_ channel: Int, _ value: Float) -> Float { tables[channel][Int(max(0, min(255, value * 255 + 0.5)))] }
                let color = light.w > 0 ? light / light.w : .zero
                return Self.solid(Light(level(0, color.x), level(1, color.y), level(2, color.z), level(3, light.w)))
            }
        }
    }

    private func light(_ tint: SvgTint) -> Light {
        let color = Light(tint.x, tint.y, tint.z, 1)
        return (isLinear ? SvgTone.toLinear.color(color) : color) * tint.w
    }

    private static func solid(_ color: Light) -> Light {
        let color = color.replacing(with: 1, where: color .> 1)
        var result = color * color.w
        result.w = color.w
        return result
    }

    private func joined(_ inputs: [SvgFilm], _ joint: Joint) -> SvgFilm? {
        let (first, second) = (inputs[0], inputs[1]), both = first.box.union(second.box).clamped(to: box)
        switch joint {
        case .over: return first.joined(second, in: both) { $0 + $1 * (1 - $0.w) }
        case .in: return first.joined(second, in: first.box.clamped(to: second.box).clamped(to: box)) { $0 * $1.w }
        case .out: return first.joined(second, in: first.box.clamped(to: box)) { $0 * (1 - $1.w) }
        case .atop: return first.joined(second, in: second.box.clamped(to: box)) { $0 * $1.w + $1 * (1 - $0.w) }
        case .xor: return first.joined(second, in: both) { $0 * (1 - $1.w) + $1 * (1 - $0.w) }
        case .lighter: return first.joined(second, in: both) { $0 + $1 }
        }
    }
}

private extension SvgFilm {
    func changed(in box: SvgBox, fillsBox: Bool, _ change: (Light) -> Light) -> SvgFilm? {
        fillsBox ? joined(self, in: box) { light, _ in change(light) } : mapped(in: box, cost: 3, change)
    }

    func converted(isLinear: Bool) -> SvgFilm? {
        guard isLinear != self.isLinear else { return self }
        let tone = isLinear ? SvgTone.toLinear : SvgTone.toScreen
        return mapped(isLinear: isLinear, cost: 3) { light in
            guard light.w > 0, light.x > 0 || light.y > 0 || light.z > 0 else { return light }
            return tone.color(light / light.w) * light.w
        }
    }
}

struct SvgTone {
    private static let parts = 4096
    static let toLinear = SvgTone { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
    static let toScreen = SvgTone { $0 <= 0.0031308 ? $0 * 12.92 : 1.055 * pow($0, 1 / 2.4) - 0.055 }

    private let levels: [Float]

    private init(_ curve: (Double) -> Double) { levels = (0 ... Self.parts + 1).map { Float(curve(min(1, Double($0) / Double(Self.parts)))) } }

    func color(_ color: SIMD4<Float>) -> SIMD4<Float> { SIMD4(level(color.x), level(color.y), level(color.z), 1) }

    private func level(_ value: Float) -> Float {
        let place = max(0, min(1, value)) * Float(Self.parts), index = Int(place)
        return levels[index] + (levels[index + 1] - levels[index]) * (place - Float(index))
    }
}
