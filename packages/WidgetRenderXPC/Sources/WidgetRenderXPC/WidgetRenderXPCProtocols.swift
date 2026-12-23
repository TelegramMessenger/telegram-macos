import Foundation
import LoomAssetWire
@_exported import WidgetRenderContract

public enum WidgetRenderXPCInterface {
    public static let openTimeout: TimeInterval = 15
    public static let initialSlots = WidgetRenderLimits.initialSlots
    public static let maxMessageBytes = WidgetRenderLimits.maxMessageBytes
    public static let maxStateBytes = 2 << 20
    public static let maxSelectedText = WidgetRenderLimits.maxSelectedText
    public static let maxRegions = WidgetRenderLimits.maxRegions
    public static let maxSurfaces = WidgetRenderLimits.maxSurfaces
    public static let maxHeight = WidgetRenderLimits.maxHeight
    public static var windowThreshold: Double = WidgetRenderLimits.windowThreshold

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
}
