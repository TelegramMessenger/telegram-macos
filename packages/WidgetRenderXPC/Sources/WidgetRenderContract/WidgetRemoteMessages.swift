import Foundation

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
        self.token = token
        self.x = Double(rect.minX)
        self.y = Double(rect.minY)
        self.width = Double(rect.width)
        self.height = Double(rect.height)
        self.active = active
    }

    public var rect: CGRect {
        return CGRect(x: x, y: y, width: width, height: height)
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
            let clipped = surface.rect.intersection(CGRect(origin: .zero, size: size))
            guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1, surface.width <= Double(size.width) + 1, surface.height <= Double(size.height) + 1 else {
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

public struct WidgetRenderState: Codable, Equatable {
    public var hasSelection: Bool
    public var selectedText: String?
    public var resizeDiff: WidgetRemoteResizeDiff?
    public var horizontalScrollRegions: [CGRect]
    public var verticalScrollRegions: [CGRect]

    public init(hasSelection: Bool = false, selectedText: String? = nil, resizeDiff: WidgetRemoteResizeDiff? = nil, horizontalScrollRegions: [CGRect] = [], verticalScrollRegions: [CGRect] = []) {
        self.hasSelection = hasSelection
        self.selectedText = selectedText
        self.resizeDiff = resizeDiff
        self.horizontalScrollRegions = horizontalScrollRegions
        self.verticalScrollRegions = verticalScrollRegions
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
        var scalars = String.UnicodeScalarView()
        var units = 0
        for scalar in title.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
                continue
            default:
                break
            }
            let width = scalar.utf16.count
            guard units + width <= maxTitle else {
                break
            }
            units += width
            scalars.append(scalar)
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
        let left = min(max(x, 0), Double(size.width))
        let upper = min(max(top, 0), Double(size.height))
        let wide = min(max(width, 0), Double(size.width) - left)
        let tall = min(max(height, 0), Double(size.height) - upper)
        let titled = items.map { Item(kind: $0.kind, title: WidgetRemoteMenu.cleanTitle($0.title), enabled: $0.enabled, selected: $0.selected) }
        return WidgetRemoteMenu(items: titled, x: left, top: upper, width: wide, height: tall)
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
