import Foundation; import LoomCore
import PlatformServices

enum NewsDisplayMode: Int {
    case compact
    case expanded

    var other: NewsDisplayMode { self == .compact ? .expanded : .compact }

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
    static var reducesMotion: Bool { Platform.current.accessibility.reduceMotion }

    static let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: duration), duration: duration, delay: 0)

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
