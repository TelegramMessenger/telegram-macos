import Foundation
import TelegramRust

package final class HTMLBubbleHeights {
    package enum Change: UInt8 {
        case none
        case first
        case changed
    }

    private enum Operation: UInt8 {
        case known = 1, live, height, expected, prepare, show, forget
    }

    private let object = telegram_html_rules(.max, [2], 1).object

    package init() {}

    deinit {
        if let object { _ = loom_bridge_free(object) }
    }

    package func isKnown(_ key: String) -> Bool {
        return ask(.known, Array(key.utf8)).first == 1
    }

    package func setLive(_ key: String) {
        _ = ask(.live, Array(key.utf8))
    }

    package func height(width: Double) -> Double? {
        var reader = TelegramRustReader(ask(.height, bytes(width)))
        return reader.f64()
    }

    package func expected(width: Double, hint: Double, webKit: Bool) -> Double {
        var reader = TelegramRustReader(ask(.expected, bytes(width) + bytes(hint) + [webKit ? 1 : 0]))
        return reader.f64() ?? max(hint, HTMLBubbleLayoutPolicy.documentMinimumHeight)
    }

    @discardableResult
    package func prepare(_ height: Double, key: String) -> Change {
        return ask(.prepare, bytes(height) + Array(key.utf8)).first.flatMap(Change.init) ?? .none
    }

    package func show(_ height: Double) -> Bool {
        return ask(.show, bytes(height)).first == 1
    }

    package func forget() {
        _ = ask(.forget)
    }

    private func bytes(_ number: Double) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.append(littleEndian: number.bitPattern)
        return bytes
    }

    private func ask(_ operation: Operation, _ payload: [UInt8] = []) -> [UInt8] {
        let input = [operation.rawValue] + payload
        return object.flatMap { telegram_html_rules($0, input, input.count).bytes } ?? []
    }
}
