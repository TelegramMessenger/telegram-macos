import Foundation
import IOSurface
import LoomAssetWire
@_exported import WidgetRenderContract

@objc public protocol WidgetRenderServiceXPC {
    func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void)
    func prewarm(width: Double, scale: Double)
    func load()
    func send(_ json: String)
    func setTheme(_ theme: String)
    func setVisible(_ visible: Bool)
    func setSize(width: Double, height: Double, scale: Double)
    func setViewport(top: Double, height: Double)
    func update(settings: Data)
    func input(_ event: Data)
    func ask(_ request: Data, reply: @escaping (Data) -> Void)
    func shown(frame: Int)
    func destroy()
}

@objc public protocol WidgetRenderClientXPC {
    func preparedMessage(_ payload: Data, sourceBytes: Int)
    func diag(_ kind: String, detail: String)
    func reset()
    func surface(_ slot: Int, surface: IOSurface)
    func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int)
    func state(_ data: Data)
    func surfaces(_ data: Data)
    func menu(_ data: Data, reply: @escaping (Int) -> Void)
}

public enum WidgetRenderXPCInterface {
    public static let bundleName = "WidgetService.xpc"
    public static let openTimeout: TimeInterval = 15
    public static let slots = WidgetRenderLimits.slots
    public static let initialSlots = WidgetRenderLimits.initialSlots
    public static let maxMessageBytes = 4 << 20
    public static let maxStateBytes = 2 << 20
    public static let maxSelectedText = 1 << 20
    public static let maxPixels = WidgetRenderLimits.maxPixels
    public static let maxRegions = 256
    public static let maxSurfaces = 8
    public static let maxHeight = WidgetRenderLimits.maxHeight
    public static var windowThreshold: Double = 1536

    public static func service() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetRenderServiceXPC.self)
    }

    public static func client() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetRenderClientXPC.self)
    }

    public static func encode<T: Encodable>(_ value: T) -> Data {
        return (try? JSONEncoder().encode(value)) ?? Data()
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard data.count <= maxMessageBytes else {
            return nil
        }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func decodeReply<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard let value = try? LoomAssetValuePayload.decode(data, limits: .widgetRenderMessage) else { return nil }
        return try? LoomAssetMetadataDecoder.decode(type, from: value)
    }

    public static func embeddedServiceName(in bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true).appendingPathComponent(bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }
}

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
            guard result.count < WidgetRenderXPCInterface.maxSurfaces, !surface.token.isEmpty, surface.token.utf8.count <= 12, surface.token.allSatisfy({ $0.isASCII && $0.isNumber }), !seen.contains(surface.token) else {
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
        if let text = copy.selectedText, text.utf8.count > WidgetRenderXPCInterface.maxSelectedText {
            copy.selectedText = String(decoding: text.utf8.prefix(WidgetRenderXPCInterface.maxSelectedText), as: UTF8.self)
        }
        copy.horizontalScrollRegions = Array(copy.horizontalScrollRegions.prefix(WidgetRenderXPCInterface.maxRegions))
        copy.verticalScrollRegions = Array(copy.verticalScrollRegions.prefix(WidgetRenderXPCInterface.maxRegions))
        return copy
    }
}

public struct WidgetRemoteInput: Codable, Equatable {
    public enum Kind: String, Codable {
        case down
        case drag
        case up
        case move
        case exit
        case scroll
    }

    public var kind: Kind
    public var x: Double
    public var y: Double
    public var clickCount: Int
    public var modifiers: UInt
    public var deltaX: Double
    public var deltaY: Double
    public var precise: Bool
    public var phase: UInt
    public var momentumPhase: UInt

    public init(kind: Kind, x: Double, y: Double, clickCount: Int = 1, modifiers: UInt = 0, deltaX: Double = 0, deltaY: Double = 0, precise: Bool = false, phase: UInt = 0, momentumPhase: UInt = 0) {
        self.kind = kind
        self.x = x
        self.y = y
        self.clickCount = clickCount
        self.modifiers = modifiers
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.precise = precise
        self.phase = phase
        self.momentumPhase = momentumPhase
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
