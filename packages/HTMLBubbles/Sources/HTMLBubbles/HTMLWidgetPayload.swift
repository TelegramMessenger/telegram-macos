import Foundation
import zlib
import WidgetRenderXPC

enum HTMLWidgetTestMode {
    static let usesPreviousBehavior = false
}

public enum HTMLWidgetPayload {
    public static let maximumHTMLSize = 4 * 1024 * 1024

    static func compressedSize(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else {
            return 0
        }
        var capacity = compressBound(uLong(bytes.count))
        var output = [UInt8](repeating: 0, count: Int(capacity))
        let status = compress2(&output, &capacity, bytes, uLong(bytes.count), Z_BEST_COMPRESSION)
        return status == Z_OK ? Int(capacity) : bytes.count
    }

    public static func decode(_ payload: Data, completion: @escaping (String?) -> Void) {
        WidgetPayloadDecoder.shared.decode(payload, gzipOnly: HTMLWidgetTestMode.usesPreviousBehavior, completion: completion)
    }
}
