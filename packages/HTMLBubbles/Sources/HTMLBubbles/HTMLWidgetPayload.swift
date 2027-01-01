import Foundation
import WidgetRenderXPC

public enum HTMLWidgetPayload {
    public static let maximumHTMLSize = 4 * 1024 * 1024

    public static func decode(_ payload: Data, completion: @escaping (String?) -> Void) {
        WidgetPayloadDecoder.shared.decode(payload, completion: completion)
    }
}
