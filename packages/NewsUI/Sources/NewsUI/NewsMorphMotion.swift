import Cocoa
import LoomCore

enum NewsDisplayMode: Int, CaseIterable {
    case compact
    case expanded

    static var saved: NewsDisplayMode {
        return NewsDisplayMode(rawValue: UserDefaults.standard.integer(forKey: "NewsDisplayMode")) ?? .compact
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: "NewsDisplayMode")
    }
}

enum NewsMorphMotion {
    static let duration: Double = 0.5
    static let modeDuration: Double = 0.25
    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static let record: Value = .record([
        "mass": .double(1),
        "stiffness": .double(555.027),
        "damping": .double(47.118),
        "springDuration": .double(duration),
        "duration": .double(duration),
    ])

    static let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: duration), duration: duration, delay: 0)

    static let idle: Value = .record(["duration": .double(0)])

    static let panelDuration: Double = 0.35

    static let panelCurve = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: panelDuration), duration: panelDuration, delay: 0)
}

enum NewsPictureGeometry {
    static func drawingSize(dimensions: CGSize, square: CGSize) -> CGSize? {
        guard dimensions.width > 0, dimensions.height > 0, square.width > 0, square.height > 0 else { return nil }
        let ratio = max(CGFloat(120) / 270, dimensions.width / dimensions.height)
        guard ratio <= 4 else { return nil }
        if ratio >= square.width / square.height {
            return CGSize(width: square.width + 2 * ceil(max(0, square.height * ratio - square.width) / 2), height: square.height)
        }
        return CGSize(width: square.width, height: square.height + 2 * ceil(max(0, square.width / ratio - square.height) / 2))
    }
}


enum NewsGalleryGeometry {
    static func layout(dimensions: [CGSize], columnWidth: CGFloat) -> (frames: [CGRect], size: CGSize) {
        let column = max(1, columnWidth)
        guard !dimensions.isEmpty else { return ([], .zero) }
        func aspect(_ size: CGSize) -> CGFloat { size.width > 0 && size.height > 0 ? size.width / size.height : 1 }
        if dimensions.count == 1 {
            let ratio = aspect(dimensions[0])
            let width = max(min(column, floor(270 * ratio)), min(column, 120))
            let rect = CGRect(x: 0, y: 0, width: width, height: min(270, floor(width / ratio)))
            return ([rect], rect.size)
        }
        var frames: [CGRect] = []
        var x: CGFloat = 0
        for dimensions in dimensions {
            let width = min(column, max(120, floor(270 * aspect(dimensions))))
            frames.append(CGRect(x: x, y: 0, width: width, height: 270))
            x += width + 4
        }
        return (frames, CGSize(width: x - 4, height: 270))
    }

    static let gridGap: CGFloat = 2

    static func grid(dimensions: [CGSize], columnWidth: CGFloat) -> (frames: [CGRect], size: CGSize)? {
        let column = floor(max(1, columnWidth))
        let gap = gridGap
        let cap = floor(min(column * 0.75, 420))
        func aspect(_ size: CGSize) -> CGFloat { size.width > 0 && size.height > 0 ? size.width / size.height : 1 }
        let gridHeight = floor(min(column * 0.5625, cap))
        switch dimensions.count {
        case 1:
            let ratio = aspect(dimensions[0])
            if ratio > 1 {
                let height = floor(min(column / ratio, cap))
                return ([CGRect(x: 0, y: 0, width: column, height: height)], CGSize(width: column, height: height))
            }
            let height = floor(min(column / ratio, cap))
            let width = floor(min(column, height * ratio))
            return ([CGRect(x: 0, y: 0, width: width, height: height)], CGSize(width: width, height: height))
        case 2:
            let height = gridHeight
            let half = floor((column - gap) / 2)
            return ([CGRect(x: 0, y: 0, width: half, height: height), CGRect(x: half + gap, y: 0, width: column - half - gap, height: height)], CGSize(width: column, height: height))
        case 3:
            let height = gridHeight
            let half = floor((column - gap) / 2)
            let top = floor((height - gap) / 2)
            return ([
                CGRect(x: 0, y: 0, width: half, height: height),
                CGRect(x: half + gap, y: 0, width: column - half - gap, height: top),
                CGRect(x: half + gap, y: top + gap, width: column - half - gap, height: height - top - gap),
            ], CGSize(width: column, height: height))
        case 4:
            let height = gridHeight
            let half = floor((column - gap) / 2)
            let top = floor((height - gap) / 2)
            return ([
                CGRect(x: 0, y: 0, width: half, height: top),
                CGRect(x: half + gap, y: 0, width: column - half - gap, height: top),
                CGRect(x: 0, y: top + gap, width: half, height: height - top - gap),
                CGRect(x: half + gap, y: top + gap, width: column - half - gap, height: height - top - gap),
            ], CGSize(width: column, height: height))
        default:
            return nil
        }
    }
}
