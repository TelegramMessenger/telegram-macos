import Foundation; import TelegramRust
import PlatformServices

public typealias WidgetRemoteInput = PlatformRemoteWidgetInput

public struct WidgetRenderSettings: Codable, Equatable {
    public var selectsTextByDefault: Bool
    public var preparesOffscreen: Bool
    public var keepsTilesWhileHidden: Bool
    public var resizeAnchor: String?
    public var prefersBottomResize: Bool
    public var selectionColor: [Double]?
    public var frameRate: Int
    public var hostsSurfaces: Bool
    public var colorMatrix: [Double]?

    public init(selectsTextByDefault: Bool = false, preparesOffscreen: Bool = false, keepsTilesWhileHidden: Bool = false, resizeAnchor: String? = nil, prefersBottomResize: Bool = false, selectionColor: [Double]? = nil, frameRate: Int = 60, hostsSurfaces: Bool = false, colorMatrix: [Double]? = nil) {
        self.selectsTextByDefault = selectsTextByDefault
        self.preparesOffscreen = preparesOffscreen
        self.keepsTilesWhileHidden = keepsTilesWhileHidden
        self.resizeAnchor = resizeAnchor
        self.prefersBottomResize = prefersBottomResize
        self.selectionColor = selectionColor
        self.frameRate = frameRate
        self.hostsSurfaces = hostsSurfaces
        self.colorMatrix = colorMatrix
    }
}

public struct WidgetRemoteSurface: Codable, Equatable {
    public var token: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var active: Bool

    public init(token: String, rect: CGRect, active: Bool) {
        let bounds = rect.normalized
        self.token = token
        self.x = Double(bounds.origin.x)
        self.y = Double(bounds.origin.y)
        self.width = Double(bounds.size.width)
        self.height = Double(bounds.size.height)
        self.active = active
    }

    public var rect: CGRect {
        NSMakeRect(x, y, width, height)
    }

    public static func bounded(_ surfaces: [WidgetRemoteSurface], within size: CGSize) -> [WidgetRemoteSurface] {
        var seen = Set<String>()
        var result: [WidgetRemoteSurface] = []
        for surface in surfaces {
            guard result.count < WidgetRenderLimits.maxSurfaces, !surface.token.isEmpty, surface.token.utf8.count <= 12, surface.token.allSatisfy({ $0.isASCII && $0.isNumber }), !seen.contains(surface.token) else {
                continue
            }
            let values = [surface.x, surface.y, surface.width, surface.height]
            guard values.allSatisfy({ $0.isFinite }), surface.width >= 1, surface.height >= 1 else {
                continue
            }
            let clipped = NSIntersectionRect(surface.rect, CGRect(origin: CGPoint(), size: size))
            guard clipped.size.width >= 1, clipped.size.height >= 1, surface.width <= Double(size.width) + 1, surface.height <= Double(size.height) + 1 else {
                continue
            }
            seen.insert(surface.token)
            result.append(surface)
        }
        return result
    }
}

public struct WidgetRemoteResizeDiff: Codable, Equatable {
    public var oldHeight: Double
    public var newHeight: Double
    public var unchangedTop: Double
    public var unchangedBottom: Double
    public var pointerFrom: Double?
    public var pointerTo: Double?
    public var keepsBottom: Bool

    public init(oldHeight: Double, newHeight: Double, unchangedTop: Double, unchangedBottom: Double, pointerFrom: Double?, pointerTo: Double?, keepsBottom: Bool) {
        self.oldHeight = oldHeight
        self.newHeight = newHeight
        self.unchangedTop = unchangedTop
        self.unchangedBottom = unchangedBottom
        self.pointerFrom = pointerFrom
        self.pointerTo = pointerTo
        self.keepsBottom = keepsBottom
    }
}

private struct WidgetScrollRegions: Codable, Equatable {
    var frames: [CGRect]

    init(_ frames: [CGRect]) { self.frames = frames }

    init(from decoder: Decoder) throws {
        var regions = try decoder.unkeyedContainer()
        frames = []
        while !regions.isAtEnd {
            var rect = try regions.nestedUnkeyedContainer()
            var origin = try rect.nestedUnkeyedContainer(), size = try rect.nestedUnkeyedContainer()
            frames.append(try NSMakeRect(origin.decode(Double.self), origin.decode(Double.self), size.decode(Double.self), size.decode(Double.self)))
        }
    }

    func encode(to encoder: Encoder) throws {
        var regions = encoder.unkeyedContainer()
        for frame in frames {
            var rect = regions.nestedUnkeyedContainer()
            try rect.encode(SIMD2(Double(frame.origin.x), Double(frame.origin.y)))
            try rect.encode(SIMD2(Double(frame.size.width), Double(frame.size.height)))
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.frames.elementsEqual(rhs.frames) { NSEqualRects($0.normalized, $1.normalized) }
    }
}

public struct WidgetRenderState: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case hasSelection, selectedText, resizeDiff, horizontal = "horizontalScrollRegions", vertical = "verticalScrollRegions"
    }

    public var hasSelection: Bool
    public var selectedText: String?
    public var resizeDiff: WidgetRemoteResizeDiff?
    private var horizontal: WidgetScrollRegions
    private var vertical: WidgetScrollRegions
    public var horizontalScrollRegions: [CGRect] {
        get { horizontal.frames }
        set { horizontal.frames = newValue }
    }
    public var verticalScrollRegions: [CGRect] {
        get { vertical.frames }
        set { vertical.frames = newValue }
    }

    public init(hasSelection: Bool = false, selectedText: String? = nil, resizeDiff: WidgetRemoteResizeDiff? = nil, horizontalScrollRegions: [CGRect] = [], verticalScrollRegions: [CGRect] = []) {
        self.hasSelection = hasSelection
        self.selectedText = selectedText
        self.resizeDiff = resizeDiff
        horizontal = WidgetScrollRegions(horizontalScrollRegions)
        vertical = WidgetScrollRegions(verticalScrollRegions)
    }

    public var bounded: WidgetRenderState {
        var copy = self
        if var diff = copy.resizeDiff {
            func clamp(_ value: Double, _ limit: Double) -> Double {
                return value.isFinite ? min(max(0, value), limit) : 0
            }
            let limit = 16384.0
            diff.oldHeight = clamp(diff.oldHeight, limit)
            diff.newHeight = clamp(diff.newHeight, limit)
            diff.unchangedTop = clamp(diff.unchangedTop, max(diff.oldHeight, diff.newHeight))
            diff.unchangedBottom = clamp(diff.unchangedBottom, max(diff.oldHeight, diff.newHeight))
            diff.pointerFrom = diff.pointerFrom.map { clamp($0, limit) }
            diff.pointerTo = diff.pointerTo.map { clamp($0, limit) }
            copy.resizeDiff = diff
        }
        copy.selectedText = selectedText.map { WidgetRenderLimits.boundedText($0, bytes: WidgetRenderLimits.maxSelectedText) }
        copy.horizontalScrollRegions = Array(copy.horizontalScrollRegions.prefix(WidgetRenderLimits.maxRegions))
        copy.verticalScrollRegions = Array(copy.verticalScrollRegions.prefix(WidgetRenderLimits.maxRegions))
        return copy
    }
}

public struct WidgetRemoteMenu: Codable, Equatable {
    public enum Kind: String, Codable {
        case option
        case header
        case separator
    }

    public struct Item: Codable, Equatable {
        public var kind: Kind
        public var title: String
        public var enabled: Bool
        public var selected: Bool

        public init(kind: Kind, title: String, enabled: Bool, selected: Bool) {
            self.kind = kind
            self.title = title
            self.enabled = enabled
            self.selected = selected
        }
    }

    public static let maxItems = 256
    public static let maxTitle = 256

    public static func cleanTitle(_ title: String) -> String {
        var scalars = String.UnicodeScalarView(), units = 0
        for scalar in title.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: continue; default: break
            }
            let width = scalar.utf16.count
            guard units + width <= maxTitle else { break }
            units += width; scalars.append(scalar)
        }
        return String(scalars)
    }

    public var items: [Item]
    public var x: Double
    public var top: Double
    public var width: Double
    public var height: Double

    public init(items: [Item], x: Double, top: Double, width: Double, height: Double) {
        self.items = items
        self.x = x
        self.top = top
        self.width = width
        self.height = height
    }

    public func bounded(within size: CGSize) -> WidgetRemoteMenu? {
        guard !items.isEmpty, items.count <= WidgetRemoteMenu.maxItems, [x, top, width, height].allSatisfy({ $0.isFinite }), size.width > 0, size.height > 0 else {
            return nil
        }
        let (left, upper) = (min(max(x, 0), Double(size.width)), min(max(top, 0), Double(size.height)))
        let (wide, tall) = (min(max(width, 0), Double(size.width) - left), min(max(height, 0), Double(size.height) - upper))
        if (items.count > 1 || items[0].title.utf8.count > 4), items.allSatisfy({ $0.title.utf8.count <= 4096 && $0.title.utf8.allSatisfy { $0 < 128 } }) {
            var input: [UInt8] = [], output = [UInt8](repeating: 0, count: items.count * 258); input.reserveCapacity(items.count * 64)
            for item in items { let n = item.title.utf8.count; input.append(UInt8(truncatingIfNeeded: n)); input.append(UInt8(n >> 8)); input.append(contentsOf: item.title.utf8) }
            if telegram_widget_menu_ascii_titles(UInt64(items.count), input, input.count, &output, output.count) == TELEGRAM_RUST_DONE {
                return WidgetRemoteMenu(items: items.enumerated().map { index, item in
                    let start = 258 * index, n = min(256, Int(output[258 * index]) + Int(output[258 * index + 1]) * 256)
                    return Item(kind: item.kind, title: String(decoding: output[start + 2..<start + 2 + n], as: UTF8.self), enabled: item.enabled, selected: item.selected)
                }, x: left, top: upper, width: wide, height: tall)
            }
        }
        return WidgetRemoteMenu(items: items.map { Item(kind: $0.kind, title: Self.cleanTitle($0.title), enabled: $0.enabled, selected: $0.selected) }, x: left, top: upper, width: wide, height: tall)
    }

    public func accepts(_ choice: Int) -> Bool {
        return choice >= 0 && choice < items.count && items[choice].kind == .option && items[choice].enabled
    }
}

public struct WidgetRemoteAsk: Codable, Equatable {
    public enum Call: String, Codable {
        case agentState
        case agentClick
        case agentPress
        case clearSelection
        case stats
        case menuClick
    }

    public var call: Call
    public var element: Int?
    public var x: Double?
    public var y: Double?
    public var keys: [String]?

    public init(call: Call, element: Int? = nil, x: Double? = nil, y: Double? = nil, keys: [String]? = nil) {
        self.call = call
        self.element = element
        self.x = x
        self.y = y
        self.keys = keys
    }
}

public struct WidgetRemoteAnswer: Codable, Equatable {
    public var ok: Bool
    public var x: Double?
    public var y: Double?
    public var count: Int?
    public var json: String?
    public var agentStatePayload: Data?

    public init(ok: Bool, x: Double? = nil, y: Double? = nil, count: Int? = nil, json: String? = nil, agentStatePayload: Data? = nil) {
        self.ok = ok
        self.x = x
        self.y = y
        self.count = count
        self.json = json
        self.agentStatePayload = agentStatePayload
    }
}
