import Cocoa
import TGUIKit
import LoomUI
import Postbox

final class ChatCompactListHeaderCache {
    struct Key: Hashable {
        let peerId: PeerId?
        let text: String
        let color: NSColor
        let font: NSFont
        let openChat: Bool
    }

    struct Line {
        let host: LoomHostTextLayout
        let string: NSAttributedString
    }

    private static let limit = 512
    private let lock = NSLock()
    private var lines: [Key: Line] = [:]

    func line(_ key: Key, make: () -> NSAttributedString) -> Line? {
        lock.lock()
        let cached = lines[key]
        lock.unlock()
        if let cached { return cached }
        let string = make()
        guard let host = ChatCompactTextLayout.singleLine(string) else { return nil }
        let line = Line(host: host, string: string)
        lock.lock()
        if lines.count >= Self.limit { lines.removeAll(keepingCapacity: true) }
        lines[key] = line
        lock.unlock()
        return line
    }
}
