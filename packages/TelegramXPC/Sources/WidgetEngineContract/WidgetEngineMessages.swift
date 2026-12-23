import Foundation
import LoomWireBytes

public enum WidgetEngineXPCInterface {
    package static let maxParams = 4096

    package static func admits(params: [String: String]) -> Bool {
        return params.count <= maxParams && params.allSatisfy { $0.key.utf8.count <= WidgetEngineLimits.field && $0.value.utf8.count <= WidgetEngineLimits.message }
    }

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

package enum WidgetEngineMessage<Config> {
    case prewarm
    case start(html: String, config: Config)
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

    package var isAdmitted: Bool {
        typealias Limits = WidgetEngineLimits
        switch self {
        case .prewarm, .visible, .press, .collectGarbage: return true
        case let .start(html, _): return html.utf8.count <= Limits.page
        case let .event(json), let .activationEvent(json, _), let .resize(json): return json.utf8.count <= Limits.message
        case let .frame(time): return time.isFinite
        case let .viewport(width, height, dpr):
            return width.isFinite && height.isFinite && dpr.isFinite && width > 0 && width <= 4096 && height > 0 && height <= 16384 && dpr >= 1 && dpr <= 4
        case let .theme(theme, params): return theme.utf8.count <= Limits.name && WidgetEngineXPCInterface.admits(params: params)
        case let .contentSafeArea(values): return values.count == 6 && values.allSatisfy { $0.isFinite }
        case let .data(chat, shared): return (chat?.utf8.count ?? 0) <= Limits.message && (shared?.utf8.count ?? 0) <= Limits.message
        case let .stop(reason): return reason.utf8.count <= Limits.field
        case let .answer(_, answered, result, failure):
            return (answered ? failure == nil : result == nil) && (result?.utf8.count ?? 0) <= Limits.message && (failure?.utf8.count ?? 0) <= Limits.name
        }
    }
}

package enum WidgetEngineCall {
    case morph(String)
    case evaluate(String)

    package var isAdmitted: Bool {
        switch self {
        case let .morph(html): return html.utf8.count <= WidgetEngineLimits.page
        case let .evaluate(code): return code.utf8.count <= WidgetEngineLimits.message
        }
    }
}
