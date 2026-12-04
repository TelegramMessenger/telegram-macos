import Foundation
import LoomAssetServer
import LoomAssetWire

public enum WidgetRenderReplyEncoder {
    public static func encode<T: Encodable>(_ value: T) -> Data {
        guard let data = try? JSONEncoder().encode(value) else { return Data() }
        return prepareJSON(data) ?? Data()
    }

    static func prepareJSON(_ data: Data) -> Data? {
        let limits = LoomAssetValuePayload.Limits.widgetRenderMessage
        guard let value = try? LoomAssetJSONParser.parse(data, limits: limits, requiresRecord: false) else { return nil }
        return try? LoomAssetValuePayload.encode(value, limits: limits)
    }
}
