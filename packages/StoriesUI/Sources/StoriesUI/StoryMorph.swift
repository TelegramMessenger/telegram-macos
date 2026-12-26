import PlatformServices
import Foundation
import LoomCore
import InputDataUI

let storyViewerMotion = LoomMotionPlan("stories.viewer.motion", bundle: .module)

struct StoryMorphShape: Equatable {
    var rect: CGRect
    var cornerRadius: CGFloat

    var isValid: Bool {
        let values = [self.rect.minX, self.rect.minY, self.rect.width, self.rect.height, self.cornerRadius]
        return values.allSatisfy { $0.isFinite } && self.rect.width >= 1 && self.rect.height >= 1
    }

    func state(openness: CGFloat) -> MorphState { MorphState(rect: rect, cornerRadius: cornerRadius, openness: openness) }
}

struct StoryMorphGeometry: Equatable {
    let bubble: CGRect
    let cornerRadius: CGFloat
    let contentScale: CGFloat
    let contentFrame: CGRect
    let snapshotFrame: CGRect

    init(_ frame: LoomRecord) {
        func rect(_ name: String) -> CGRect {
            guard let a = frame[name]?.asList, a.count == 4 else { return .zero }
            return CGRect(x: a[0].asDouble ?? 0, y: a[1].asDouble ?? 0, width: a[2].asDouble ?? 0, height: a[3].asDouble ?? 0)
        }
        bubble = rect("bubble")
        cornerRadius = frame["radius"]?.asDouble ?? 0
        contentScale = frame["scale"]?.asDouble ?? 1
        contentFrame = rect("content")
        snapshotFrame = rect("snapshot")
    }
}

struct StoryMorphFades {
    let config: Value

    struct Values: Equatable {
        var snapshot: CGFloat
        var chrome: CGFloat
        var bubble: CGFloat
        var source: CGFloat

        var motionValue: Value {
            [.double(snapshot), .double(chrome), .double(bubble), .double(source)]
        }

        static func decode(_ value: Value?) -> Values {
            guard let a = value?.asList, a.count == 4 else { return Values(snapshot: 0, chrome: 1, bubble: 1, source: 0) }
            return Values(snapshot: a[0].asDouble ?? 0, chrome: a[1].asDouble ?? 0, bubble: a[2].asDouble ?? 0, source: a[3].asDouble ?? 0)
        }
    }

    func values(openness: CGFloat) -> Values {
        Values.decode(storyViewerMotion("fades", config, .double(openness))["values"])
    }

    static func opening(hasSnapshot: Bool, source: CGSize = CGSize(width: 1, height: 1), startOpenness: CGFloat = 0, start: Values? = nil) -> StoryMorphFades {
        StoryMorphFades(config: ["opening": true, "snapshot": .bool(hasSnapshot), "source": [.double(source.width), .double(source.height)], "start": .double(startOpenness), "initial": start?.motionValue ?? .null])
    }

    static func closing(hasSnapshot: Bool, hasDestination: Bool, source: CGSize = CGSize(width: 1, height: 1), startOpenness: CGFloat, start: Values) -> StoryMorphFades {
        StoryMorphFades(config: ["opening": false, "snapshot": .bool(hasSnapshot), "destination": .bool(hasDestination), "source": [.double(source.width), .double(source.height)], "start": .double(startOpenness), "initial": start.motionValue])
    }
}

struct StoryMorphSample: Equatable {
    let time: Double
    let geometry: StoryMorphGeometry
    let fades: StoryMorphFades.Values
}

struct StoryMorphTimeline {
    let plan: MorphPlan
    let samples: [StoryMorphSample]
    let frames: Value

    init(plan: MorphPlan, contentSize: CGSize, fades: StoryMorphFades) {
        self.plan = plan
        let times = plan.times
        let states: [Value] = times.map { .list(plan.state(at: $0).values.map(Value.double)) }
        let result = storyViewerMotion("timeline", .list(states), [.double(contentSize.width), .double(contentSize.height)], fades.config)
        frames = result["frames"] ?? .null
        samples = zip(times, frames.asList ?? []).compactMap { time, value in
            guard case let .record(frame) = value else { return nil }
            return StoryMorphSample(time: time, geometry: StoryMorphGeometry(frame), fades: .decode(frame["fades"]))
        }
    }

    var keyTimes: [NSNumber] {
        let duration = self.plan.duration
        if duration <= 0 {
            return [0]
        }
        return self.samples.map { NSNumber(value: $0.time / duration) }
    }
}

enum StoryMorphImageShape {
    static func cornerRadius(of image: PlatformImage, displaySize: CGSize) -> CGFloat? {
        let side = 128
        guard displaySize.width > 0, displaySize.height > 0, let sampled = image.pixels(width: side, height: side) else {
            return nil
        }
        let pixels = [UInt8](sampled.premultipliedRGBA)
        func alpha(_ x: Int, _ y: Int) -> UInt8 {
            return pixels[(y * side + x) * 4 + 3]
        }
        let center = side / 2
        if alpha(center, center) < 128 {
            return nil
        }
        var corners: [Int] = []
        for (dx, dy, x0, y0) in [(1, 1, 0, 0), (-1, 1, side - 1, 0), (1, -1, 0, side - 1), (-1, -1, side - 1, side - 1)] {
            var step = 0
            while step < center, alpha(x0 + dx * step, y0 + dy * step) < 128 {
                step += 1
            }
            corners.append(step)
        }
        let inset = CGFloat(corners.max() ?? 0) / CGFloat(side)
        let diagonal: CGFloat = 1.0 - 1.0 / 2.0.squareRoot()
        let half = min(displaySize.width, displaySize.height) / 2.0
        let radius = inset * min(displaySize.width, displaySize.height) / diagonal
        return min(half, max(0, radius))
    }
}
