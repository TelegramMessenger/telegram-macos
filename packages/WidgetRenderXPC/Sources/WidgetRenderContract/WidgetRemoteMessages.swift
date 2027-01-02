import Foundation
import PlatformServices
import TelegramRust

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
        var seen = [UInt8](repeating: 0, count: 64)
        var result: [WidgetRemoteSurface] = []
        for surface in surfaces where result.count < WidgetRenderLimits.maxSurfaces {
            let token = surface.token.utf8.count <= 12 ? Array(surface.token.utf8) : []
            let args = [Double(size.width).bitPattern, Double(size.height).bitPattern, surface.x.bitPattern, surface.y.bitPattern, surface.width.bitPattern, surface.height.bitPattern]
            if WidgetRustRule.decide(.boundSurface, &seen, args, tail: token) == true {
                result.append(surface)
            }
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

    var bounded: WidgetRemoteResizeDiff {
        let flags: UInt8 = (pointerFrom != nil ? 1 : 0) | (pointerTo != nil ? 2 : 0)
        let args = [oldHeight, newHeight, unchangedTop, unchangedBottom, pointerFrom ?? .zero, pointerTo ?? .zero].map(\.bitPattern)
        guard let v = WidgetRustRule.f64s(.boundResizeDiff, WidgetRustRule.words(args) + [flags], count: 6) else {
            return WidgetRemoteResizeDiff(oldHeight: 0, newHeight: 0, unchangedTop: 0, unchangedBottom: 0, pointerFrom: nil, pointerTo: nil, keepsBottom: keepsBottom)
        }
        return WidgetRemoteResizeDiff(oldHeight: v[0], newHeight: v[1], unchangedTop: v[2], unchangedBottom: v[3], pointerFrom: pointerFrom != nil ? v[4] : nil, pointerTo: pointerTo != nil ? v[5] : nil, keepsBottom: keepsBottom)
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
            var origin = try rect.nestedUnkeyedContainer()
            var size = try rect.nestedUnkeyedContainer()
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
        copy.resizeDiff = copy.resizeDiff.map(\.bounded)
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
    private static let maxTitleBytes = maxTitle * 3
    private static let maxWireBytes = 256 << 10

    public static func cleanTitle(_ title: String) -> String {
        let source = title.utf8.count > maxWireBytes ? WidgetRenderLimits.boundedText(title, bytes: maxWireBytes) : title
        let cap = min(source.utf8.count, maxTitleBytes)
        guard let out = WidgetRustRule.call(.menuCleanTitle, Array(source.utf8), 4 + cap) else { return "" }
        var r = TelegramRustReader(out)
        guard let cleaned = r.paddedString(cap), r.offset == out.count else { return "" }
        return cleaned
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
        boundPresentation(within: size, flipped: true)?.menu
    }

    func boundPresentation(within size: CGSize, flipped: Bool) -> (menu: WidgetRemoteMenu, anchor: CGRect)? {
        guard !items.isEmpty, items.count <= Self.maxItems, items.reduce(0, { $0 + $1.title.utf8.count }) <= Self.maxWireBytes else {
            return nil
        }
        let args = [Double(size.width), Double(size.height), x, top, width, height].map(\.bitPattern)
        let input = WidgetRustRule.words(args + [WidgetRustRule.u(items.count)]) + [flipped ? 1 : 0]
        guard let v = WidgetRustRule.f64s(.menuBound, input, count: 5) else { return nil }
        let cleaned = items.map { Item(kind: $0.kind, title: Self.cleanTitle($0.title), enabled: $0.enabled, selected: $0.selected) }
        return (WidgetRemoteMenu(items: cleaned, x: v[0], top: v[1], width: v[2], height: v[3]), NSMakeRect(v[0], v[4], v[2], v[3]))
    }

    public func accepts(_ choice: Int) -> Bool {
        guard items.count <= Self.maxItems else { return false }
        let flags = items.map { ($0.kind == .option ? UInt8(0) : $0.kind == .header ? 2 : 4) | ($0.enabled ? 1 : 0) }
        return WidgetRustRule.check(.menuAccepts, WidgetRustRule.words([WidgetRustRule.u(choice)]) + flags)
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
