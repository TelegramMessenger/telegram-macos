import Foundation
import PlatformServices
import WidgetRenderXPC

public enum HTMLWidgetPayload {
    public static let maximumHTMLSize = 4 * 1024 * 1024

    static func compressedSize(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else {
            return 0
        }
        return PlatformDeflate.compress(bytes)?.count ?? bytes.count
    }

    public static func decode(_ payload: Data, completion: @escaping (String?) -> Void) {
        WidgetPayloadDecoder.shared.decode(payload, completion: completion)
    }
}
