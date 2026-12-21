import Foundation
import LoomCore
import QuartzCore

enum ChatDictationBubble {
    static func artwork(_ points: Value?, size: NSSize) -> Value? {
        guard let samples = points?.asList, samples.count == 40 else { return nil }
        let outline = samples.compactMap { sample -> CGPoint? in
            guard let pair = sample.asList, pair.count == 2, let x = pair[0].asDouble, let y = pair[1].asDouble,
                  x.isFinite, y.isFinite else { return nil }
            return CGPoint(x: x, y: y)
        }
        guard outline.count == samples.count else { return nil }
        let path = smoothPath(outline)
        let gloss = path.boundingBoxOfPath
        return ["on": true, "d": .string(ChatDictationSVG.string(path, box: size)),
                "gx": loomD(gloss.minX), "gy": loomD(gloss.minY), "gw": loomD(gloss.width), "gh": loomD(gloss.height)]
    }

    static func smoothPath(_ points: [NSPoint]) -> CGPath {
        let path = CGMutablePath()
        let count = points.count
        guard count > 2 else { return path }
        path.move(to: points[0])
        for index in 0 ..< count {
            let p0 = points[(index - 1 + count) % count]
            let p1 = points[index]
            let p2 = points[(index + 1) % count]
            let p3 = points[(index + 2) % count]
            let control1 = NSMakePoint(p1.x + (p2.x - p0.x) / 6, p1.y + (p2.y - p0.y) / 6)
            let control2 = NSMakePoint(p2.x - (p3.x - p1.x) / 6, p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: control1, control2: control2)
        }
        path.closeSubpath()
        return path
    }
}
