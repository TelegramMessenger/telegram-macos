import Foundation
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

public enum WidgetRenderXPCInterface {
    public static let bundleName = "WidgetService.xpc"
    public static let openTimeout: TimeInterval = 15
    public static let initialSlots = WidgetRenderLimits.initialSlots
    public static let maxMessageBytes = WidgetRenderLimits.maxMessageBytes
    public static let maxStateBytes = 2 << 20
    public static let maxSelectedText = WidgetRenderLimits.maxSelectedText
    public static let maxRegions = WidgetRenderLimits.maxRegions
    public static let maxSurfaces = WidgetRenderLimits.maxSurfaces
    public static let maxHeight = WidgetRenderLimits.maxHeight
    public static var windowThreshold: Double = WidgetRenderLimits.windowThreshold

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
