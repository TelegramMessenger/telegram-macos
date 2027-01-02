import Foundation
import TelegramCore
import TelegramRust

enum AnalyticsValidation {
    static let maximumInteger = 9_007_199_254_740_991
    static let maximumPayloadBytes = 15 * 1024

    static func validate(type: String, params: [String: JSON]) -> [String] {
        var message: [UInt8] = [112, 0]
        message.append(counted: type.utf8)
        message.append(littleEndian: UInt32(params.count))
        for (key, value) in params.sorted(by: { $0.key < $1.key }) {
            message.append(counted: key.utf8)
            append(value, to: &message)
        }
        let unchecked = ["\(type) is not checked"]
        guard var reader = ask(message).map({ TelegramRustReader($0) }), let count = reader.count() else { return unchecked }
        var problems: [String] = []
        for _ in 0 ..< count {
            guard let problem = reader.string() else { return unchecked }
            problems.append(problem)
        }
        if problems.isEmpty {
            guard let bytes = try? JSONEncoder().encode(JSON.dictionary(params)), bytes.count <= maximumPayloadBytes else {
                return ["\(type) exceeds payload limit"]
            }
        }
        return problems
    }

    static func acceptsFlowValue(flow: String, key: String, value: JSON?) -> Bool {
        var message: [UInt8] = [112, 1]
        message.append(counted: flow.utf8)
        message.append(counted: key.utf8)
        message.append(value == nil ? 0 : 1)
        if let value = value {
            append(value, to: &message)
        }
        return ask(message) == [1]
    }

    static func flow(_ id: String, step: String = "") -> (resolution: Int, allowsStep: Bool)? {
        var message: [UInt8] = [112, 2]
        message.append(counted: id.utf8)
        message.append(counted: step.utf8)
        guard var reader = ask(message).map({ TelegramRustReader($0) }), let resolution = reader.u32(), let allows = reader.u8() else { return nil }
        return (Int(resolution), allows == 1)
    }

    static func elapsedMilliseconds(since start: TimeInterval, now: TimeInterval) -> Int? {
        guard start.isFinite, now.isFinite else { return nil }
        let elapsed = (now - start) * 1000
        guard elapsed.isFinite else { return nil }
        return Int(min(Double(maximumInteger), max(0, elapsed.rounded())))
    }

    private static func ask(_ message: [UInt8]) -> [UInt8]? {
        return telegram_helper_rules(0, message, message.count).bytes
    }

    private static func append(_ value: JSON, to message: inout [UInt8]) {
        switch value {
        case let .bool(value):
            message += [1, value ? 1 : 0]
        case let .number(value):
            message.append(2)
            message.append(littleEndian: value.bitPattern)
        case let .string(value):
            let metadata = value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || ".+-_".unicodeScalars.contains($0) }
            message += [3, (metadata ? 1 : 0) | (UUID(uuidString: value) == nil ? 0 : 2)]
            message.append(counted: value.utf8)
        case let .array(values):
            message.append(4)
            message.append(littleEndian: UInt32(values.count))
            for value in values {
                append(value, to: &message)
            }
        default:
            message.append(0)
        }
    }
}
