import Foundation
import LoomWireBytes

public enum WidgetEngineXPCInterface {
    public static func encode(doubles: [Double]) -> Data {
        var bytes = Data(capacity: doubles.count * 8)
        for value in doubles { LoomWireBytes.append(value.bitPattern, to: &bytes) }
        return bytes
    }

    public static func decode(doubles data: Data, max: Int) -> [Double]? {
        guard data.count % 8 == 0, data.count / 8 <= max else { return nil }
        var result: [Double] = []
        result.reserveCapacity(data.count / 8)
        for offset in stride(from: data.startIndex, to: data.endIndex, by: 8) {
            let value = Double(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt64.self))
            guard value.isFinite else { return nil }
            result.append(value)
        }
        return result
    }

    public static func encode(features: Set<String>) -> String {
        return Array(features).sorted().joined(separator: ",")
    }

    public static func decode(features: String) -> Set<String> {
        return Set(features.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }
}

package enum WidgetEngineMessage {
    case prewarm
    case start(html: String, config: WidgetEngineConfiguration)
    case event(String)
    case activationEvent(String, gesture: Int)
    case frame(Double)
    case viewport(width: Double, height: Double, dpr: Double)
    case resize(String)
    case theme(String, params: [String: String])
    case contentSafeArea([Double])
    case data(chat: String?, public: String?)
    case visible(Bool)
    case press(began: Bool)
    case stop(String)
    case answer(request: Int, answered: Bool, result: String?, failure: String?)
    case collectGarbage
}

package enum WidgetEngineCall {
    case morph(String)
    case evaluate(String)
}
