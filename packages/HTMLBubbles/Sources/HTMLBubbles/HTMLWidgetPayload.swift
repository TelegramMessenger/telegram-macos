import Foundation
import PlatformServices
import WidgetRenderXPC

public enum HTMLWidgetPayload {
    public static let maximumHTMLSize = 4 * 1024 * 1024

    static func compressedSize(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else {
            return 0
        }
        var deflate = PlatformDeflate()
        deflate.write(bytes)
        deflate.finish()
        return deflate.takeOutput().count
    }

    public static func decode(_ payload: Data, completion: @escaping (String?) -> Void) {
        WidgetPayloadDecoder.shared.decode(payload, completion: completion)
    }
}
