import AppKit

struct PeerId: Hashable {
    let value: Int64
    func toInt64() -> Int64 { value }
}

struct Peer {
    let id: PeerId
    let displayTitle: String
    let compactDisplayTitle: String
    func _asPeer() -> Self { self }
}

struct ReactionEntry {
    let peerId: PeerId?
    let isMine: Bool
    let amount: Int64
    let isAnonymous: Bool
}

struct ReactionInput {
    let peerId = PeerId(value: 1)
    var mainPeer: Peer?
    var isAnonymousInStarReaction = false
    var leaders: [ReactionEntry] = []
    var results: [PeerId: Peer?] = [:]
    var ready = true
}

enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "peer:" + String(id.value) }
}

enum ReactionLocale {
    static var current = Locale.current
}

let clown = "🤡"

extension NSColor {
    convenience init(_ value: UInt32) { self.init(rgb: value) }
}

extension NSFont {
    static func avatar(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }
}

extension NSAttributedString {
    static func initialize(string: String, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}

extension String {
    func prefix(_ length: Int) -> String { String(self[startIndex..<index(startIndex, offsetBy: length)]) }
}
