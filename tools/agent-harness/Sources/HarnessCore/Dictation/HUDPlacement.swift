import CoreGraphics
import Foundation

public struct HUDScreen: Equatable {
    public var frame: CGRect
    public var visible: CGRect
    public var safeTop: Double
    public var auxLeft: Double
    public var auxRight: Double
    public var bar: Double
    public var backingScale: Double

    public init(frame: CGRect, visible: CGRect, safeTop: Double = 0, auxLeft: Double = 0, auxRight: Double = 0, bar: Double = 24, backingScale: Double = 2) {
        self.frame = frame
        self.visible = visible
        self.safeTop = safeTop
        self.auxLeft = auxLeft
        self.auxRight = auxRight
        self.bar = bar
        self.backingScale = backingScale
    }

    public init(frame: CGRect, visible: CGRect, safeAreaTop: Double, auxiliaryTopLeft: CGRect?, auxiliaryTopRight: CGRect?, statusBarThickness: Double, backingScale: Double) {
        self.init(
            frame: frame,
            visible: visible,
            safeTop: safeAreaTop,
            auxLeft: Double(auxiliaryTopLeft?.width ?? 0),
            auxRight: Double(auxiliaryTopRight?.width ?? 0),
            bar: statusBarThickness,
            backingScale: backingScale
        )
    }

    var top: Double { Double(frame.origin.y + frame.size.height) }
    var visibleTop: Double { Double(visible.origin.y + visible.size.height) }
    var midX: Double { Double(frame.origin.x + frame.size.width / 2) }

    public var notch: HUDNotch? {
        let width = Double(frame.size.width) - auxLeft - auxRight
        guard safeTop > 0, auxLeft > 0, auxRight > 0, width > 0 else { return nil }
        return HUDNotch(x: Double(frame.origin.x) + auxLeft + width / 2, width: width, height: safeTop)
    }

    public var pretendingNotch: HUDScreen {
        if notch != nil {
            return self
        }
        let side = (Double(frame.size.width) - HUDPlacement.pretendNotchWidth) / 2
        var copy = self
        copy.safeTop = barHeight
        copy.auxLeft = side
        copy.auxRight = side
        return copy
    }

    public var barHeight: Double {
        let shown = top - visibleTop
        let bar = self.bar > 0 ? self.bar : 24
        return max(max(safeTop, bar), min(shown, bar + 16))
    }

    public func drawableSize(window: CGSize) -> CGSize {
        CGSize(width: (Double(window.width) * backingScale).rounded(), height: (Double(window.height) * backingScale).rounded())
    }
}

public struct HUDNotch: Equatable {
    public var x: Double
    public var width: Double
    public var height: Double
}

public struct HUDIsland: Equatable {
    public var notch: SIMD2<Float>
    public var width: Float
    public var top: Float

    public init(notch: SIMD2<Float>, width: Float, top: Float) {
        self.notch = notch
        self.width = width
        self.top = top
    }

    public var plateWidth: Float {
        width - 2 * Float(HUDPlacement.islandInset)
    }
}

public struct HUDLayout: Equatable {
    public var center = SIMD2<Float>(0, 0)
    public var anchorLeft = false
    public var fit: Float = 1
    public var island: HUDIsland?

    public init(center: SIMD2<Float> = SIMD2<Float>(0, 0), anchorLeft: Bool = false, fit: Float = 1, island: HUDIsland? = nil) {
        self.center = center
        self.anchorLeft = anchorLeft
        self.fit = fit
        self.island = island
    }
}

public struct HUDPlaced: Equatable {
    public var topLeft: CGPoint
    public var layout: HUDLayout
    public var overMenuBar: Bool

    public var windowLevel: Int {
        overMenuBar ? 26 : 25
    }
}

public struct HUDContent: Equatable {
    public var window: CGSize
    public var plate: CGSize
    public var islandSpread: Double

    public init(window: CGSize, plate: CGSize, islandSpread: Double) {
        self.window = window
        self.plate = plate
        self.islandSpread = islandSpread
    }

    public static let window = CGSize(width: 320, height: 128)
}

public enum HUDPlacement {
    public static let topOffset: Double = 6
    static let bottomOffset: Double = 24
    public static let barInset: Double = 3
    static let notchGap: Double = 10
    public static let islandPad: Double = 7
    public static let islandInset: Double = islandPad
    static let pretendNotchWidth: Double = 185

    public static func place(_ placement: DotScopePlacement, screen: HUDScreen, content: HUDContent, bottom: Bool) -> HUDPlaced {
        let windowWidth = Double(content.window.width)
        let windowHeight = Double(content.window.height)
        let plateHeight = Double(content.plate.height)
        let screenTop = screen.top
        let notch = screen.notch
        let placement = placement == .notch && notch == nil ? .menuBar : placement
        func centred(_ x: Double, _ y: Double) -> HUDPlaced {
            HUDPlaced(topLeft: CGPoint(x: x - windowWidth / 2, y: y + windowHeight / 2), layout: HUDLayout(), overMenuBar: false)
        }
        func hanging(_ x: Double, _ depth: Double, _ layout: HUDLayout) -> HUDPlaced {
            var layout = layout
            layout.center = SIMD2<Float>(layout.center.x, Float(depth - windowHeight / 2))
            return HUDPlaced(topLeft: CGPoint(x: x - windowWidth / 2, y: screenTop), layout: layout, overMenuBar: true)
        }
        switch placement {
        case .below where bottom:
            return centred(screen.midX, Double(screen.visible.origin.y) + bottomOffset + plateHeight / 2)
        case .below:
            let plateTop = min(screen.visibleTop, screenTop - screen.safeTop) - topOffset
            return centred(screen.midX, plateTop - plateHeight / 2)
        case .menuBar:
            let bar = screen.barHeight
            let fit = min((bar - 2 * barInset) / plateHeight, 1)
            let layout = HUDLayout(fit: Float(fit))
            if let notch {
                let left = notch.x + notch.width / 2 + notchGap
                let margin = min(20, windowWidth / 2)
                var beside = layout
                beside.center = SIMD2<Float>(Float(margin - windowWidth / 2), 0)
                beside.anchorLeft = true
                return hanging(left - margin + windowWidth / 2, bar / 2, beside)
            }
            return hanging(screen.midX, bar / 2, layout)
        case .notch:
            guard let notch else {
                return hanging(screen.midX, screen.barHeight / 2, HUDLayout())
            }
            let island = HUDIsland(
                notch: SIMD2<Float>(Float(notch.width), Float(notch.height)),
                width: Float(min(notch.width + 2 * max(content.islandSpread, 0), windowWidth - 2)),
                top: Float(-(windowHeight / 2))
            )
            return hanging(notch.x, notch.height + islandPad + plateHeight / 2, HUDLayout(island: island))
        }
    }

    public static func screenIndex(containing point: CGPoint, in frames: [CGRect], main: Int?) -> Int? {
        if let index = frames.firstIndex(where: { $0.contains(point) }) {
            return index
        }
        if let index = frames.firstIndex(where: { point.x >= $0.minX && point.x <= $0.maxX && point.y >= $0.minY && point.y <= $0.maxY }) {
            return index
        }
        return main
    }

    public static func content(islandSpread: Double) -> HUDContent {
        let window = HUDContent.window
        return HUDContent(window: window, plate: CGSize(width: window.width - 24, height: CGFloat(DotScopeTuning.plateHeight)), islandSpread: islandSpread)
    }

    public static func plateSpan(_ placed: HUDPlaced, content: HUDContent) -> (top: Double, bottom: Double) {
        let windowHeight = Double(content.window.height)
        let plateHeight = Double(content.plate.height)
        let middle = Double(placed.topLeft.y) - windowHeight / 2 - Double(placed.layout.center.y)
        let half = plateHeight * Double(placed.layout.fit) / 2
        let below = placed.layout.island == nil ? 0 : islandPad
        return (middle + half, middle - half - below)
    }

    public static func besidePlate(_ placed: HUDPlaced, screen: HUDScreen, content: HUDContent, gap: Double) -> (bottom: Bool, margin: Double) {
        let span = plateSpan(placed, content: content)
        let middle = Double(screen.frame.origin.y + screen.frame.size.height / 2)
        if (span.top + span.bottom) / 2 < middle {
            return (true, span.top - Double(screen.frame.origin.y) + gap)
        }
        return (false, screen.top - span.bottom + gap)
    }
}
